// Arquivos dos aparelhos da mesma rede: achar, pedir permissão, ver, baixar e enviar.
// Espelho do lado cliente de pc/simba_remoto/rede.py (ver PROTOCOLO.md). O lado que recebe pedidos
// neste celular é nativo (RedeArquivos.kt), porque funciona com o app fechado.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as hash;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'perfil.dart';

const portaArquivos = 21120;
const canalRede = MethodChannel('simba/rede');

class FalhaRede implements Exception {
  final int codigo;
  final String motivo;
  const FalhaRede(this.codigo, this.motivo);
  @override
  String toString() => motivo;
}

class Aparelho {
  final String id;
  String nome, so, ip;
  int porta;
  DateTime? visto;
  Aparelho(this.id, this.nome, this.so, this.ip, this.porta, this.visto);
  bool get perto => visto != null && DateTime.now().difference(visto!).inSeconds < 50;
}

class Item {
  final String nome;
  final bool pasta;
  final int tam;
  final DateTime quando;
  const Item(this.nome, this.pasta, this.tam, this.quando);
}

/// Nome vindo do outro aparelho que vai virar arquivo aqui: nunca sai da pasta.
String nomeSeguro(String n) {
  final s = n.replaceAll('\\', '/').split('/').last.replaceAll(RegExp(r'[\x00-\x1f<>:"/\\|?*]'), '_').trim();
  final t = s.replaceAll(RegExp(r'^\.+|\.+$'), '');
  return t.isEmpty ? 'arquivo' : t;
}

class Rede extends ChangeNotifier {
  String meuId = '';
  final _aps = <String, Aparelho>{};
  final _fichas = <String, Map<String, dynamic>>{}; // id -> {ficha, gravar, nome, so, ip, sempre}
  RawDatagramSocket? _udp;
  Timer? _relogio;

  List<Aparelho> get aparelhos {
    final l = _aps.values.toList();
    int peso(Aparelho a) => (a.perto ? 0 : 2) + (liberado(a.id) ? 0 : 1);
    l.sort((a, b) => peso(a) != peso(b) ? peso(a) - peso(b) : a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
    return l;
  }

  bool liberado(String id) => _fichas.containsKey(id);
  bool podeGravar(String id) => _fichas[id]?['gravar'] == true;

  Future<void> iniciar({String? id}) async {
    if (id != null) meuId = id;
    final p = await SharedPreferences.getInstance();
    try {
      (jsonDecode(p.getString('arquivos_fichas') ?? '{}') as Map<String, dynamic>).forEach((k, v) {
        _fichas[k] = Map<String, dynamic>.from(v as Map);
        _aps[k] ??= Aparelho(k, v['nome'] ?? 'Aparelho', v['so'] ?? '', v['ip'] ?? '', portaArquivos, null);
      });
    } catch (_) {}
    await procurar();
    _relogio ??= Timer.periodic(const Duration(seconds: 8), (_) => procurar());
    notifyListeners();
  }

  /// Em segundo plano não gasta bateria procurando.
  void pausar() {
    _relogio?.cancel();
    _relogio = null;
    _udp?.close();
    _udp = null;
  }

  Future<void> procurar() async {
    try {
      if (_udp == null) {
        final s = _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
        s.broadcastEnabled = true;
        s.listen((ev) {
          if (ev != RawSocketEvent.read) return;
          final d = s.receive();
          if (d != null) recebido(d.data, d.address.address);
        }, onError: (_) {}, onDone: () => _udp = null);
      }
      final destinos = <String>{'255.255.255.255', for (final a in _aps.values) if (a.ip.isNotEmpty) a.ip};
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          final p = a.address.split('.');
          if (!a.isLoopback) destinos.add('${p[0]}.${p[1]}.${p[2]}.255');
        }
      }
      for (final d in destinos) {
        try {
          _udp?.send(ascii.encode('SRFQ'), InternetAddress(d), portaArquivos);
        } catch (_) {}
      }
    } catch (_) {
      _udp?.close();
      _udp = null; // sem rede agora: tenta na próxima
    }
    notifyListeners(); // quem saiu da rede fica apagado
  }

  @visibleForTesting
  void recebido(Uint8List d, String ip) {
    if (d.length < 5 || ascii.decode(d.sublist(0, 4), allowInvalid: true) != 'SRF1') return;
    try {
      final m = jsonDecode(utf8.decode(d.sublist(4))) as Map<String, dynamic>;
      final id = m['id'].toString();
      if (id.length != 64 || id == meuId || m['tchau'] != null) return;
      final nome = m['n'].toString();
      _aps[id] = Aparelho(id, nome.length > 40 ? nome.substring(0, 40) : nome, m['s'].toString(), ip,
          (m['p'] as num?)?.toInt() ?? portaArquivos, DateTime.now());
      final f = _fichas[id];
      if (f != null && (f['ip'] != ip || f['nome'] != _aps[id]!.nome)) {
        f['ip'] = ip;
        f['nome'] = _aps[id]!.nome;
        _guardar();
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _guardar() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('arquivos_fichas', jsonEncode({for (final e in _fichas.entries) if (e.value['sempre'] == true) e.key: e.value}));
  }

  Future<void> esquecer(String id) async {
    _fichas.remove(id);
    await _guardar();
    notifyListeners();
  }

  // ── HTTPS: só fala com quem tem o certificado cujo resumo é o id do aparelho
  HttpClient _cliente(String id) => HttpClient(context: SecurityContext(withTrustedRoots: false))
    ..connectionTimeout = const Duration(seconds: 6)
    ..badCertificateCallback = ((c, _, _) => hash.sha256.convert(c.der).toString() == id);

  Uri _uri(Aparelho a, String caminho, [Map<String, String>? q]) => Uri(
      scheme: 'https',
      host: a.ip,
      port: a.porta,
      path: caminho,
      query: q == null ? null : [for (final e in q.entries) '${e.key}=${Uri.encodeComponent(e.value)}'].join('&'));

  Future<T> _com<T>(Aparelho a, Future<T> Function(HttpClient) fn) async {
    final c = _cliente(a.id);
    try {
      return await fn(c);
    } on FalhaRede catch (e) {
      if (e.codigo == 401) await esquecer(a.id);
      rethrow;
    } on HandshakeException {
      throw const FalhaRede(502, 'o aparelho não é quem diz ser');
    } on TimeoutException {
      throw const FalhaRede(503, 'o aparelho não respondeu');
    } on IOException {
      throw const FalhaRede(503, 'o aparelho não respondeu');
    } finally {
      c.close(force: true);
    }
  }

  void _assinar(HttpClientRequest r, String id) {
    final f = _fichas[id]?['ficha'];
    if (f == null) throw const FalhaRede(401, 'precisa de permissão');
    r.headers.set('Authorization', 'Bearer $f');
  }

  Future<HttpClientResponse> _conferir(HttpClientResponse r) async {
    if (r.statusCode < 400) return r;
    var motivo = 'não deu certo';
    try {
      motivo = (jsonDecode(await utf8.decodeStream(r)) as Map)['motivo'].toString();
    } catch (_) {}
    throw FalhaRede(r.statusCode, motivo);
  }

  /// Pede acesso e espera a pessoa do outro lado.
  Future<void> pedir(Aparelho a) => _com(a, (c) async {
        final eu = await Perfil.carregar();
        final r = await c.postUrl(_uri(a, '/pedir'));
        final b = utf8.encode(jsonEncode({
          'id': meuId,
          ...eu.paraEnvio(),
          if (eu.nome == 'Celular') 'nome': eu.aparelho,
        }));
        r.contentLength = b.length;
        r.add(b);
        final resp = await _conferir(await r.close().timeout(const Duration(seconds: 75)));
        final m = jsonDecode(await utf8.decodeStream(resp)) as Map<String, dynamic>;
        if (m['ok'] != true) throw FalhaRede(403, (m['motivo'] ?? 'recusado').toString());
        _fichas[a.id] = {
          'ficha': m['ficha'], 'gravar': m['gravar'] == true, 'sempre': m['sempre'] == true, //
          'nome': a.nome, 'so': a.so, 'ip': a.ip,
        };
        await _guardar();
        notifyListeners();
      });

  Future<List<Item>> listar(Aparelho a, String caminho) => _com(a, (c) async {
        final r = await c.getUrl(_uri(a, '/lista', {'c': caminho}));
        _assinar(r, a.id);
        final resp = await _conferir(await r.close().timeout(const Duration(seconds: 20)));
        final m = jsonDecode(await utf8.decodeStream(resp)) as Map<String, dynamic>;
        if (_fichas[a.id] != null) _fichas[a.id]!['gravar'] = m['gravar'] == true;
        return [
          for (final i in m['itens'] as List)
            Item(i['n'].toString(), i['d'] == true, (i['t'] as num).toInt(),
                DateTime.fromMillisecondsSinceEpoch((i['m'] as num).toInt() * 1000)),
        ];
      });

  Future<File> baixar(Aparelho a, String caminho, Directory pasta, void Function(int, int) andamento, bool Function() parou) =>
      _com(a, (c) async {
        final r = await c.getUrl(_uri(a, '/arq', {'c': caminho}));
        _assinar(r, a.id);
        final resp = await _conferir(await r.close().timeout(const Duration(seconds: 20)));
        await pasta.create(recursive: true);
        final f = File('${pasta.path}/${nomeSeguro(caminho.split('/').last)}');
        final s = f.openWrite();
        var n = 0;
        try {
          await s.addStream(resp.timeout(const Duration(seconds: 30)).map((b) {
            if (parou()) throw const FalhaRede(0, 'cancelado');
            andamento(n += b.length, resp.contentLength);
            return b;
          }));
          await s.close();
          if (n != resp.contentLength) throw const FalhaRede(503, 'a conexão caiu no meio');
        } catch (_) {
          await s.close().catchError((_) {});
          if (await f.exists()) await f.delete();
          rethrow;
        }
        return f;
      });

  /// Envia para `destino` ("~" é Downloads/Simba Remoto do outro aparelho).
  Future<void> enviar(Aparelho a, File f, String nome, String destino, int restam, void Function(int, int) andamento,
          bool Function() parou) =>
      _com(a, (c) async {
        final tam = await f.length();
        final r = await c.putUrl(_uri(a, '/arq', {'c': destino, 'n': nome, 'resta': '$restam'}));
        _assinar(r, a.id);
        r.contentLength = tam;
        var n = 0;
        await r.addStream(f.openRead().map((b) {
          if (parou()) throw const FalhaRede(0, 'cancelado');
          andamento(n += b.length, tam);
          return b;
        }));
        final resp = await _conferir(await r.close().timeout(const Duration(seconds: 60)));
        await resp.drain<void>();
      });

  @override
  void dispose() {
    pausar();
    super.dispose();
  }
}
