import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:simba_remoto/protocolo/dht.dart';
import 'package:simba_remoto/protocolo/sinal.dart';

Future<void> main(List<String> a) async {
  final t = Stopwatch()..start();
  final ch = await Chaves.derivar(a[0]);
  print('chaves ${t.elapsedMilliseconds}ms pub=${hex(ch.publica).substring(0, 16)} ident=${hex(ch.identLan)}');
  if (a[1] == 'selar') {
    final s = await ch.selar({'v': 1, 't': 'oferta', 'sid': 'abc', 'ts': 1, 'nome': 'Dart ç'}, 'v=0\r\nm=video 9 X\r\n');
    print('SELADO ${base64.encode(s)}');
  } else if (a[1] == 'abrir') {
    final (c, s) = await ch.abrir(base64.decode(a[2]));
    print('ABERTO $c ${jsonEncode(s)}');
  } else if (a[1] == 'dht') {
    final d = DHT(); await d.iniciar();
    final canal = CanalDHT(d, ch);
    final s = await ch.selar({'v': 1, 't': 'oferta', 'sid': 'dartdht', 'ts': DateTime.now().millisecondsSinceEpoch ~/ 1000, 'nome': 'Dart'}, 'v=0\r\n');
    print('gravou: ${await canal.enviar(s)} em ${t.elapsedMilliseconds}ms');
    for (var i = 0; i < 30; i++) {
      final r = await canal.receber();
      if (r != null) { final (c, _) = await ch.abrir(r); print('resposta lida ${t.elapsedMilliseconds}ms: $c'); break; }
      await Future.delayed(const Duration(seconds: 1));
    }
    d.fechar();
  }
  exit(0);
}
