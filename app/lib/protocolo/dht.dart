// Cliente mínimo da DHT Mainline (BEP 5) com itens mutáveis (BEP 44) — espelho de pc/simba_remoto/dht.py.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';

import 'bencode.dart';

const _iniciais = [
  ['router.bittorrent.com', 6881],
  ['dht.transmissionbt.com', 6881],
  ['router.utorrent.com', 6881],
  ['dht.libtorrent.org', 25401],
  ['dht.aelitis.com', 6881],
];
const k = 8;
const alfa = 8;

class No {
  final InternetAddress ip;
  final int porta;
  No(this.ip, this.porta);
  @override
  bool operator ==(Object o) => o is No && o.ip == ip && o.porta == porta;
  @override
  int get hashCode => Object.hash(ip.address, porta);
  @override
  String toString() => '${ip.address}:$porta';
}

class Resposta {
  final No no;
  final Uint8List id;
  final Map<String, Object> r;
  Resposta(this.no, this.id, this.r);
}

BigInt _int(List<int> b) {
  var r = BigInt.zero;
  for (final x in b) {
    r = (r << 8) | BigInt.from(x);
  }
  return r;
}

BigInt distancia(List<int> a, List<int> b) => _int(a) ^ _int(b);

Uint8List alvo(List<int> pub, List<int> salt) =>
    Uint8List.fromList(hash.sha1.convert([...pub, ...salt]).bytes);

Uint8List bufferAssinatura(List<int> salt, int seq, List<int> v) {
  final b = BytesBuilder();
  if (salt.isNotEmpty) {
    b.add('4:salt'.codeUnits);
    b.add(bcodificar(salt));
  }
  b.add('3:seqi${seq}e1:v'.codeUnits);
  b.add(bcodificar(v));
  return b.takeBytes();
}

class DHT {
  final Uint8List id = Uint8List.fromList(List.generate(20, (_) => Random.secure().nextInt(256)));
  RawDatagramSocket? _sock;
  final _pendentes = <String, Completer<Map<String, Object>>>{};
  final bons = <No, Uint8List>{};
  final _rnd = Random.secure();

  /// Para guardar/restaurar nós conhecidos entre execuções (resiliência sem os nós iniciais).
  List<String> exportarNos() => bons.entries
      .where((e) => e.value.length == 20)
      .map((e) => '${e.key.ip.address}|${e.key.porta}|${e.value.map((x) => x.toRadixString(16).padLeft(2, '0')).join()}')
      .toList()
      .reversed
      .take(300)
      .toList();

  void importarNos(List<String> l) {
    for (final s in l) {
      final p = s.split('|');
      if (p.length != 3) continue;
      final id = Uint8List.fromList(List.generate(20, (i) => int.parse(p[2].substring(i * 2, i * 2 + 2), radix: 16)));
      bons[No(InternetAddress(p[0]), int.parse(p[1]))] = id;
    }
  }

  Future<void> iniciar() async {
    _sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    _sock!.listen((ev) {
      if (ev != RawSocketEvent.read) return;
      final d = _sock!.receive();
      if (d != null) _recebido(d.data, No(d.address, d.port));
    });
  }

  void fechar() => _sock?.close();

  void _recebido(Uint8List data, No de) {
    Map<String, Object> msg;
    try {
      msg = bdecodificar(data) as Map<String, Object>;
    } catch (_) {
      return;
    }
    final t = msg['t'];
    if (t is! Uint8List) return;
    final c = _pendentes.remove(String.fromCharCodes(t));
    if (c == null || c.isCompleted) return;
    final y = msg['y'];
    if (y is Uint8List && y.length == 1 && y[0] == 0x72) {
      final r = msg['r'] as Map<String, Object>? ?? {};
      final nid = r['id'];
      if (nid is Uint8List && nid.length == 20) bons[de] = nid;
      c.complete(r);
    } else {
      c.completeError(Exception('erro KRPC ${msg['e']}'));
    }
  }

  Future<Map<String, Object>> consultar(No no, String metodo, Map<String, Object> args,
      {Duration espera = const Duration(milliseconds: 1200)}) async {
    String tid;
    do {
      tid = String.fromCharCodes(List.generate(4, (_) => _rnd.nextInt(256)));
    } while (_pendentes.containsKey(tid));
    final c = Completer<Map<String, Object>>();
    _pendentes[tid] = c;
    final pacote = bcodificar({
      't': Uint8List.fromList(tid.codeUnits),
      'y': 'q',
      'q': metodo,
      'a': {...args, 'id': id},
      'ro': 1,
    });
    try {
      _sock!.send(pacote, no.ip, no.porta);
      return await c.future.timeout(espera);
    } catch (e) {
      bons.remove(no);
      rethrow;
    } finally {
      _pendentes.remove(tid);
    }
  }

  Future<List<No>> _iniciaisNos() async {
    final l = <No>[...bons.keys];
    await Future.wait(_iniciais.map((h) async {
      try {
        final ips = await InternetAddress.lookup(h[0] as String, type: InternetAddressType.IPv4)
            .timeout(const Duration(seconds: 4));
        for (final ip in ips) {
          l.add(No(ip, h[1] as int));
        }
      } catch (_) {}
    }));
    return l.toSet().toList();
  }

  static Iterable<MapEntry<Uint8List, No>> _compactos(Uint8List b) sync* {
    for (var i = 0; i + 26 <= b.length; i += 26) {
      final porta = (b[i + 24] << 8) | b[i + 25];
      if (porta == 0) continue;
      yield MapEntry(Uint8List.fromList(b.sublist(i, i + 20)),
          No(InternetAddress.fromRawAddress(Uint8List.fromList(b.sublist(i + 20, i + 24))), porta));
    }
  }

  /// Busca iterativa: devolve as respostas dos nós mais próximos do alvo.
  Future<List<Resposta>> busca(Uint8List alvo_, {int? seqMin}) async {
    final candidatos = <No, Uint8List?>{};
    for (final n in await _iniciaisNos()) {
      candidatos[n] = bons[n];
    }
    final consultados = <No>{};
    final respostas = <No, Resposta>{};
    final args = <String, Object>{'target': alvo_};
    if (seqMin != null) args['seq'] = seqMin;
    final grande = BigInt.one << 161;
    BigInt ordem(Uint8List? nid) => nid == null || nid.length != 20 ? grande : distancia(nid, alvo_);

    Future<void> um(No no) async {
      try {
        final r = await consultar(no, 'get', args);
        final nid = r['id'];
        if (nid is! Uint8List || nid.length != 20) return;
        respostas[no] = Resposta(no, nid, r);
        final nodes = r['nodes'];
        if (nodes is Uint8List) {
          for (final e in _compactos(nodes)) {
            candidatos.putIfAbsent(e.value, () => e.key);
          }
        }
      } catch (_) {}
    }

    final inicio = DateTime.now();
    final voando = <Future<void>>{};
    while (DateTime.now().difference(inicio).inSeconds < 12) {
      final melhores = respostas.values.toList()
        ..sort((a, b) => distancia(a.id, alvo_).compareTo(distancia(b.id, alvo_)));
      final limite = melhores.length >= k ? distancia(melhores[k - 1].id, alvo_) : null;
      final fila = candidatos.entries
          .where((e) =>
              !consultados.contains(e.key) &&
              (limite == null || (e.value != null && e.value!.length == 20 && distancia(e.value!, alvo_) < limite)))
          .toList()
        ..sort((a, b) => ordem(a.value).compareTo(ordem(b.value)));
      var i = 0;
      while (i < fila.length && voando.length < alfa) {
        final no = fila[i++].key;
        consultados.add(no);
        late Future<void> f;
        f = um(no).whenComplete(() => voando.remove(f));
        voando.add(f);
      }
      if (voando.isEmpty) break;
      await Future.any(voando);
    }
    final l = respostas.values.toList()
      ..sort((a, b) => distancia(a.id, alvo_).compareTo(distancia(b.id, alvo_)));
    return l.take(k * 2).toList();
  }

  static Future<(int, Uint8List)?> _valorValido(Map<String, Object> r, Uint8List pub, Uint8List salt) async {
    final v = r['v'], seq = r['seq'], sig = r['sig'], kk = r['k'];
    if (v is! Uint8List || seq is! int || sig is! Uint8List || kk is! Uint8List) return null;
    if (kk.length != 32 || !_iguais(kk, pub)) return null;
    final ok = await Ed25519().verify(bufferAssinatura(salt, seq, v),
        signature: Signature(sig, publicKey: SimplePublicKey(pub, type: KeyPairType.ed25519)));
    return ok ? (seq, v) : null;
  }

  static bool _iguais(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Lê (pub, salt). Devolve (seq, v, nós usados).
  Future<(int?, Uint8List?, List<No>)> obter(Uint8List pub, Uint8List salt, {List<No>? nos, int? seqMin}) async {
    final a = alvo(pub, salt);
    final args = <String, Object>{'target': a};
    if (seqMin != null) args['seq'] = seqMin;
    final achados = <(No, Map<String, Object>)>[];
    if (nos != null && nos.isNotEmpty) {
      await Future.wait(nos.map((n) async {
        try {
          achados.add((n, await consultar(n, 'get', args, espera: const Duration(milliseconds: 1500))));
        } catch (_) {}
      }));
    } else {
      for (final r in await busca(a, seqMin: seqMin)) {
        achados.add((r.no, r.r));
      }
    }
    int? melhorSeq;
    Uint8List? melhorV;
    for (final (_, r) in achados) {
      final val = await _valorValido(r, pub, salt);
      if (val != null && (melhorSeq == null || val.$1 > melhorSeq)) {
        melhorSeq = val.$1;
        melhorV = val.$2;
      }
    }
    final usados = achados.isNotEmpty ? achados.map((e) => e.$1).take(k * 2).toList() : (nos ?? <No>[]);
    return (melhorSeq, melhorV, usados);
  }

  Future<List<(No, Uint8List)>> preparar(Uint8List pub, Uint8List salt) async {
    final res = await busca(alvo(pub, salt));
    return res.where((r) => r.r['token'] is Uint8List).map((r) => (r.no, r.r['token'] as Uint8List)).take(k).toList();
  }

  /// Grava o item assinado. Devolve quantos nós aceitaram.
  Future<int> gravar(SimpleKeyPair par, Uint8List salt, Uint8List v, int seq, {List<(No, Uint8List)>? comToken}) async {
    final pub = Uint8List.fromList((await par.extractPublicKey()).bytes);
    if (bcodificar(v).length > 1000) throw ArgumentError('valor > 1000 bytes');
    comToken ??= await preparar(pub, salt);
    final sig = await Ed25519().sign(bufferAssinatura(salt, seq, v), keyPair: par);
    final args = <String, Object>{'k': pub, 'salt': salt, 'seq': seq, 'sig': Uint8List.fromList(sig.bytes), 'v': v};
    var n = 0;
    await Future.wait(comToken.map((e) async {
      try {
        await consultar(e.$1, 'put', {...args, 'token': e.$2}, espera: const Duration(milliseconds: 1500));
        n++;
      } catch (err) {
        if (Platform.environment['SR_DEBUG'] != null) print('put ${e.$1}: $err');
      }
    }));
    return n;
  }
}
