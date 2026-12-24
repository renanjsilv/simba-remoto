// Sinalização sem servidor — espelho de pc/simba_remoto/sinal.py (ver PROTOCOLO.md).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';

import 'dht.dart';
import 'dicionario.dart';

const portaLan = 21118;
final magico = ascii.encode('SRM1');
final anuncio = ascii.encode('SRA1');
final consulta = ascii.encode('SRQ1');
final aad = ascii.encode('simba-remoto/1');
const pedaco = 900;
const maxPedacos = 4;
final salCliente = List.generate(maxPedacos, (i) => Uint8List.fromList(ascii.encode('c$i')));
final salHost = List.generate(maxPedacos, (i) => Uint8List.fromList(ascii.encode('h$i')));
/// Item onde o PC publica seus endereços diretos e os nós da DHT que ele sonda.
final salEnderecos = Uint8List.fromList(ascii.encode('e0'));

Uint8List _aleatorio(int n) {
  final r = Random.secure();
  return Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
}

String hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

class Chaves {
  final String codigo;
  final SimpleKeyPair par;
  final Uint8List publica;
  final SecretKey chave;
  final Uint8List identLan;
  Chaves._(this.codigo, this.par, this.publica, this.chave, this.identLan);

  static final _prontas = <String, Future<Chaves>>{};

  /// A conta é pesada de propósito (20 mil voltas): feita uma vez por código, e já adiantada na tela
  /// inicial. Reconectar não paga de novo.
  static Future<Chaves> derivar(String codigo) {
    final d = codigo.replaceAll(RegExp(r'\D'), '');
    return _prontas[d] ??= _derivar(d).onError((Object e, s) {
      _prontas.remove(d);
      return Future<Chaves>.error(e, s);
    });
  }

  static Future<Chaves> _derivar(String d) async {
    if (d.length != 9) throw ArgumentError('o código tem 9 dígitos');
    final pb = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: 20000, bits: 512);
    final mestre = await (await pb.deriveKey(secretKey: SecretKey(ascii.encode(d)), nonce: ascii.encode('simba-remoto/v1')))
        .extractBytes();
    final par = await Ed25519().newKeyPairFromSeed(mestre.sublist(0, 32));
    final pub = Uint8List.fromList((await par.extractPublicKey()).bytes);
    final k = mestre.sublist(32, 64);
    final ident = Uint8List.fromList(hash.sha256.convert([...k, ...ascii.encode('lan')]).bytes.sublist(0, 8));
    return Chaves._(d, par, pub, SecretKey(k), ident);
  }

  Future<Uint8List> selar(Map<String, Object?> cab, String sdp) async {
    final texto = [...utf8.encode(jsonEncode(cab)), 10, ...utf8.encode(sdp)];
    final comp = ZLibEncoder(level: 9, dictionary: dicionario).convert(texto);
    final nonce = _aleatorio(12);
    final caixa = await Chacha20.poly1305Aead().encrypt(comp, secretKey: chave, nonce: nonce, aad: aad);
    return Uint8List.fromList([...nonce, ...caixa.cipherText, ...caixa.mac.bytes]);
  }

  /// Devolve (cabeçalho, sdp) ou lança se não for nosso/estiver corrompido.
  Future<(Map<String, dynamic>, String)> abrir(List<int> dados) async {
    final nonce = dados.sublist(0, 12);
    final cifra = dados.sublist(12, dados.length - 16);
    final mac = Mac(dados.sublist(dados.length - 16));
    final comp = await Chacha20.poly1305Aead()
        .decrypt(SecretBox(cifra, nonce: nonce, mac: mac), secretKey: chave, aad: aad);
    final texto = ZLibDecoder(dictionary: dicionario).convert(comp);
    final nl = texto.indexOf(10);
    final cab = jsonDecode(utf8.decode(texto.sublist(0, nl))) as Map<String, dynamic>;
    return (cab, utf8.decode(texto.sublist(nl + 1)));
  }
}

String formatarCodigo(String c) {
  final d = c.replaceAll(RegExp(r'\D'), '');
  final b = StringBuffer();
  for (var i = 0; i < d.length; i++) {
    if (i == 3 || i == 6) b.write(' ');
    b.write(d[i]);
  }
  return b.toString();
}

/// Código curto que aparece igual no PC e no celular (impressões digitais DTLS).
String codigoVerificacao(String sdpA, String sdpB) {
  String fp(String s) {
    for (final l in s.split(RegExp(r'\r?\n'))) {
      if (l.startsWith('a=fingerprint:')) return l.split(' ').sublist(1).join(' ').trim().toUpperCase();
    }
    return '';
  }

  final l = [fp(sdpA), fp(sdpB)]..sort();
  final h = hash.sha256.convert(utf8.encode(l.join('|'))).bytes;
  final n = ((h[0] << 24) | (h[1] << 16) | (h[2] << 8) | h[3]) % 1000000;
  return '${(n ~/ 1000).toString().padLeft(3, '0')} ${(n % 1000).toString().padLeft(3, '0')}';
}

/// Só o que o PC usa, por seção: vídeo = H264/VP8; áudio (se o Android incluir) = Opus;
/// sem rtx/red/fec, sem extmaps (exceto mid), sem candidatos TCP.
/// Só a cópia enviada é enxugada; a descrição local continua inteira.
String enxugarSdp(String sdp) {
  final linhas = sdp.split('\r\n');
  // divide em sessão + seções de mídia
  final secoes = <List<String>>[[]];
  for (final l in linhas) {
    if (l.startsWith('m=')) secoes.add([]);
    secoes.last.add(l);
  }
  final saida = <String>[...secoes.first];
  final agrupado = secoes.first.any((l) => l.startsWith('a=group:BUNDLE'));
  for (final sec in secoes.skip(1)) {
    final m = sec.first;
    final ehVideo = m.startsWith('m=video');
    final ehAudio = m.startsWith('m=audio');
    if (!ehVideo && !ehAudio) {
      saida.addAll(sec.where((l) => !(l.startsWith('a=candidate:') && l.contains(' tcp '))));
      continue;
    }
    final aceitos = ehVideo ? {'H264', 'VP8'} : {'OPUS'};
    final manter = <String>{};
    for (final l in sec) {
      if (l.startsWith('a=rtpmap:')) {
        final p = l.substring(9).split(' ');
        if (aceitos.contains(p[1].split('/')[0].toUpperCase())) manter.add(p[0]);
      }
    }
    if (ehVideo) {
      // H264 só packetization-mode=1 e perfil baseline/constrained (o que o aiortc envia)
      for (final l in sec) {
        if (l.startsWith('a=fmtp:')) {
          final pt = l.substring(7).split(' ')[0];
          if (manter.contains(pt) && l.contains('profile-level-id') &&
              (!l.contains('packetization-mode=1') ||
                  !(l.contains('profile-level-id=42e0') || l.contains('profile-level-id=42001')))) {
            manter.remove(pt);
          }
        }
      }
    }
    for (var l in sec) {
      if (l.startsWith('m=')) {
        final p = l.split(' ');
        final pts = p.sublist(3).where(manter.contains).toList();
        // H264 primeiro (decodificação por hardware no celular)
        final h264 = pts.where((pt) => sec.any((x) => x.startsWith('a=rtpmap:$pt H264'))).toList();
        l = [...p.sublist(0, 3), ...h264, ...pts.where((x) => !h264.contains(x))].join(' ');
      } else if (l.startsWith('a=rtpmap:') || l.startsWith('a=fmtp:') || l.startsWith('a=rtcp-fb:')) {
        final pt = l.split(':')[1].split(' ')[0];
        if (!manter.contains(pt) || (ehAudio && l.startsWith('a=rtcp-fb:'))) continue;
      } else if (l.startsWith('a=extmap:') && !l.contains('sdes:mid')) {
        continue;
      } else if (l.startsWith('a=candidate:') && (l.contains(' tcp ') || (ehAudio && agrupado && !identical(sec, secoes[1])))) {
        continue; // áudio no mesmo transporte (BUNDLE) do vídeo: os candidatos dele já bastam
      } else if (ehAudio && l.startsWith('a=end-of-candidates')) {
        continue;
      } else if (l.startsWith('a=ssrc') || l.startsWith('a=msid:')) {
        continue;
      }
      saida.add(l);
    }
  }
  return saida.join('\r\n');
}

List<Uint8List> emPedacos(Uint8List selado) {
  final mid = _aleatorio(8);
  final partes = <Uint8List>[];
  for (var i = 0; i < selado.length; i += pedaco) {
    partes.add(Uint8List.sublistView(selado, i, min(i + pedaco, selado.length)));
  }
  if (partes.length > maxPedacos) throw StateError('mensagem grande demais');
  return [
    for (var i = 0; i < partes.length; i++) Uint8List.fromList([i, partes.length, ...mid, ...partes[i]])
  ];
}

/// Canal pela DHT (lado do celular: grava c*, lê h*).
class CanalDHT {
  final DHT dht;
  final Chaves ch;
  final nos = <String, List<No>>{};
  final _buscaCompleta = <String, DateTime>{};
  int ultimoSeq = 0;
  CanalDHT(this.dht, this.ch);

  /// Endereços onde o PC atende direto (IPv6 global, rede local), publicados no item e0.
  var diretos = <(InternetAddress, int)>[];
  /// Nós que o PC sonda a cada ~0,5 s, já com token de escrita: gravando neles o PC acha o pedido na hora.
  var _extra = <(No, Uint8List)>[];
  int get nosDoPc => _extra.length;
  int _seqEnviado = 0;
  List<Uint8List> _pedacosEnviados = [];

  Future<void> aquecer() async {
    final (_, _, n) = await dht.obter(ch.publica, salHost[0]);
    if (n.isNotEmpty) nos['h0'] = n;
  }

  /// Item e0 bruto (selado) da última leitura: o app guarda para a próxima conexão sair na hora.
  Uint8List? e0;

  /// Lê o item e0 do PC na DHT. Devolve true se achou algo útil.
  Future<bool> lerEnderecos() async {
    final (_, v, _) = await dht.obter(ch.publica, salEnderecos);
    if (v == null) return false;
    return usarEnderecos(v);
  }

  /// Aplica um item e0 (lido agora ou guardado de outra conexão).
  Future<bool> usarEnderecos(Uint8List v) async {
    final (cab, _) = await ch.abrir(v);
    e0 = v;
    if (cab['t'] != 'end') return false;
    final ts = (cab['ts'] as num?)?.toInt() ?? 0;
    if (DateTime.now().millisecondsSinceEpoch ~/ 1000 - ts > 3 * 3600) return false;
    final ends = <(InternetAddress, int)>[];
    for (final a in (cab['a'] as List? ?? const []).take(8)) {
      if (a is List && a.length >= 2) {
        final ip = InternetAddress.tryParse('${a[0]}');
        if (ip != null && a[1] is num) ends.add((ip, (a[1] as num).toInt()));
      }
    }
    diretos = ends;
    final nosPc = <No>[];
    for (final n in (cab['n'] as List? ?? const []).take(12)) {
      if (n is List && n.length >= 2 && n[1] is num) {
        final ip = InternetAddress.tryParse('${n[0]}');
        if (ip != null && ip.type == InternetAddressType.IPv4) nosPc.add(No(ip, (n[1] as num).toInt()));
      }
    }
    if (nosPc.isNotEmpty) {
      final a = alvo(ch.publica, salCliente[0]);
      final rs = await Future.wait(nosPc.map((no) async {
        try {
          final r = await dht.consultar(no, 'get', {'target': a}, espera: const Duration(milliseconds: 1500));
          final t = r['token'];
          return t is Uint8List ? (no, t) : null;
        } catch (_) {
          return null;
        }
      }));
      _extra = rs.whereType<(No, Uint8List)>().toList();
    }
    return diretos.isNotEmpty || _extra.isNotEmpty;
  }

  /// Grava o último pedido também nos nós que o PC sonda (mesmo seq: é o mesmo item).
  Future<int> enviarAoPc() async {
    if (_extra.isEmpty || _pedacosEnviados.isEmpty) return 0;
    final rs = await Future.wait([
      for (var i = 0; i < _pedacosEnviados.length; i++)
        dht.gravar(ch.par, salCliente[i], _pedacosEnviados[i], _seqEnviado, comToken: _extra)
    ]);
    return rs.fold<int>(0, (a, b) => a + b);
  }

  /// Nós que sondamos para ler a resposta (6 bytes cada), para o PC gravar a resposta neles.
  Uint8List nosCompactos({int n = 8}) {
    final out = <int>[];
    for (final no in (nos['h0'] ?? const <No>[]).where((x) => x.ip.type == InternetAddressType.IPv4).take(n)) {
      out.addAll(no.ip.rawAddress);
      out.addAll([no.porta >> 8, no.porta & 0xff]);
    }
    return Uint8List.fromList(out);
  }

  Future<bool> enviar(Uint8List selado) async {
    final seq = DateTime.now().millisecondsSinceEpoch;
    ultimoSeq = 0;
    final ps = emPedacos(selado);
    _seqEnviado = seq;
    _pedacosEnviados = ps;
    if (_extra.isNotEmpty) enviarAoPc();
    Future<int> um(int i) async {
      var n = await dht.gravar(ch.par, salCliente[i], ps[i], seq);
      if (n == 0) n = await dht.gravar(ch.par, salCliente[i], ps[i], seq); // nova busca
      return n;
    }

    final rs = await Future.wait([for (var i = 0; i < ps.length; i++) um(i)]);
    return rs.every((n) => n > 0);
  }

  Future<(int?, Uint8List?)> _ler(Uint8List sal) async {
    final chave = ascii.decode(sal);
    final cache = nos[chave];
    var (seq, v, usados) = await dht.obter(ch.publica, sal, nos: cache);
    final ultima = _buscaCompleta[chave];
    if (seq == null && (cache == null || ultima == null || DateTime.now().difference(ultima).inSeconds > 10)) {
      _buscaCompleta[chave] = DateTime.now();
      (seq, v, usados) = await dht.obter(ch.publica, sal);
    }
    if (usados.isNotEmpty) nos[chave] = usados;
    return (seq, v);
  }

  /// Uma sondagem: bytes selados de uma mensagem nova, ou null.
  Future<Uint8List?> receber({int seqDepoisDe = 0}) async {
    final (seq, v) = await _ler(salHost[0]);
    if (seq == null || v == null || v.length < 10 || seq <= max(ultimoSeq, seqDepoisDe)) return null;
    final total = v[1];
    final mid = v.sublist(2, 10);
    final partes = <int, List<int>>{0: v.sublist(10)};
    if (total > 1) {
      final rs = await Future.wait([for (var i = 1; i < total; i++) _ler(salHost[i])]);
      for (var i = 1; i < total; i++) {
        final pv = rs[i - 1].$2;
        if (pv != null && pv.length > 10 && pv[0] == i && hex(pv.sublist(2, 10)) == hex(mid)) {
          partes[i] = pv.sublist(10);
        }
      }
    }
    if (partes.length != total) return null;
    ultimoSeq = seq;
    return Uint8List.fromList([for (var i = 0; i < total; i++) ...partes[i]!]);
  }
}

class Vizinho {
  final String codigo;
  final String nome;
  final String so;
  final String ip;
  final DateTime visto;
  Vizinho({
    required this.codigo,
    required this.nome,
    required this.so,
    required this.ip,
    required this.visto,
  });
}

/// Descoberta automática de computadores na mesma rede local.
class DescobertaLAN {
  RawDatagramSocket? _s;
  final _vizinhos = <String, Vizinho>{};
  final _streamCtrl = StreamController<List<Vizinho>>.broadcast();
  Timer? _timerConsulta;
  Timer? _timerLimpeza;

  Stream<List<Vizinho>> get vizinhos => _streamCtrl.stream;
  List<Vizinho> get lista => _vizinhos.values.toList();

  Future<void> iniciar() async {
    try {
      _s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _s!.broadcastEnabled = true;
      _s!.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final d = _s?.receive();
        if (d == null || d.data.length < 5) return;
        final p = d.data;
        if (p.length >= 4 && ascii.decode(p.sublist(0, 4), allowInvalid: true) == 'SRA1') {
          try {
            final jsonStr = utf8.decode(p.sublist(4));
            final m = jsonDecode(jsonStr) as Map<String, dynamic>;
            final cod = m['c']?.toString() ?? '';
            if (cod.length == 9) {
              _vizinhos[cod] = Vizinho(
                codigo: cod,
                nome: (m['n']?.toString() ?? cod).trim(),
                so: m['s']?.toString() ?? 'linux',
                ip: d.address.address,
                visto: DateTime.now(),
              );
              _streamCtrl.add(lista);
            }
          } catch (_) {}
        }
      });
      consultar();
      _timerConsulta = Timer.periodic(const Duration(seconds: 15), (_) => consultar());
      _timerLimpeza = Timer.periodic(const Duration(seconds: 10), (_) => _limparAntigos());
    } catch (_) {}
  }

  Future<void> consultar() async {
    if (_s == null) return;
    final destinos = <String>{'255.255.255.255'};
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          final p = a.address.split('.');
          if (p.length == 4 && !a.isLoopback) destinos.add('${p[0]}.${p[1]}.${p[2]}.255');
        }
      }
    } catch (_) {}
    for (final d in destinos) {
      try {
        _s?.send(consulta, InternetAddress(d), portaLan);
      } catch (_) {}
    }
  }

  void _limparAntigos() {
    final agora = DateTime.now();
    final antes = _vizinhos.length;
    _vizinhos.removeWhere((_, v) => agora.difference(v.visto).inSeconds > 75);
    if (_vizinhos.length != antes) {
      _streamCtrl.add(lista);
    }
  }

  void fechar() {
    _timerConsulta?.cancel();
    _timerLimpeza?.cancel();
    _s?.close();
    _streamCtrl.close();
  }
}

/// Canal na rede local (broadcast UDP e envio direto).
class CanalLAN {
  final Chaves ch;
  RawDatagramSocket? _s;
  RawDatagramSocket? _s6;
  final _fila = StreamController<Uint8List>.broadcast();
  CanalLAN(this.ch);

  Stream<Uint8List> get mensagens => _fila.stream;
  int? get portaLocal => _s?.port;
  int? get portaLocal6 => _s6?.port;

  Future<void> iniciar() async {
    _s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    _s!.broadcastEnabled = true;
    _ouvir(_s!);
    try {
      _s6 = await RawDatagramSocket.bind(InternetAddress.anyIPv6, 0);
      _ouvir(_s6!);
    } catch (_) {
      _s6 = null; // sem IPv6 no aparelho
    }
  }

  void _ouvir(RawDatagramSocket s) {
    s.listen((ev) {
      if (ev != RawSocketEvent.read) return;
      final d = s.receive();
      if (d == null || d.data.length < 13) return;
      final p = d.data;
      if (hex(p.sublist(0, 4)) == hex(magico) && hex(p.sublist(4, 12)) == hex(ch.identLan)) {
        if (!_fila.isClosed) _fila.add(Uint8List.sublistView(p, 12));
      }
    });
  }

  Future<void> enviar(Uint8List selado, {InternetAddress? destino, int porta = portaLan}) async {
    final pacote = Uint8List.fromList([...magico, ...ch.identLan, ...selado]);
    if (destino != null) {
      try {
        (destino.type == InternetAddressType.IPv6 ? _s6 : _s)?.send(pacote, destino, porta);
      } catch (_) {}
      return;
    }
    final destinos = <String>{'255.255.255.255'};
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          final p = a.address.split('.');
          if (p.length == 4 && !a.isLoopback) destinos.add('${p[0]}.${p[1]}.${p[2]}.255');
        }
      }
    } catch (_) {}
    for (final d in destinos) {
      try {
        _s?.send(pacote, InternetAddress(d), portaLan);
      } catch (_) {}
    }
  }

  void fechar() {
    _s?.close();
    _s6?.close();
    _fila.close();
  }
}

// ---------------- senha do acesso não supervisionado ----------------
/// Chave derivada da senha (igual à do PC). É isso que o app salva, nunca a senha.
Future<Uint8List> chaveSenha(String senha, String codigo) async {
  final d = codigo.replaceAll(RegExp(r'\D'), '');
  final pb = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: 50000, bits: 256);
  final k = await pb.deriveKey(secretKey: SecretKey(utf8.encode(senha)), nonce: ascii.encode('simba-remoto/senha/$d'));
  return Uint8List.fromList(await k.extractBytes());
}

/// Prova HMAC amarrada à sessão e à chave DTLS deste celular (não dá para reaproveitar).
String provaSenha(List<int> chave, String sid, String sdpOferta) {
  var fp = '';
  for (final l in sdpOferta.split(RegExp(r'\r?\n'))) {
    if (l.startsWith('a=fingerprint:sha-256 ')) {
      fp = l.substring('a=fingerprint:sha-256 '.length).trim().toUpperCase();
      break;
    }
  }
  return hex(hash.Hmac(hash.sha256, chave).convert(utf8.encode('$sid|$fp')).bytes);
}
