// Lê o item e0 (endereços diretos + nós sondados) de um PC e mede o tempo.
import 'dart:io';
import 'package:simba_remoto/protocolo/dht.dart';
import 'package:simba_remoto/protocolo/sinal.dart';

Future<void> main(List<String> a) async {
  final t = Stopwatch()..start();
  final ch = await Chaves.derivar(a[0]);
  final d = DHT();
  await d.iniciar();
  final canal = CanalDHT(d, ch);
  final ok = await canal.lerEnderecos();
  stdout.writeln('e0 ok=$ok em ${t.elapsedMilliseconds}ms diretos=${canal.diretos} nos-do-pc-com-token=${canal.nosDoPc}');
  d.fechar();
  exit(0);
}
