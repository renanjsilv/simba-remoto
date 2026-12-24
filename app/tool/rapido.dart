// Mede quanto o PC demora a ver um pedido: só pelos nós que ele sonda (e0) ou pela gravação comum.
import 'dart:io';
import 'package:simba_remoto/protocolo/dht.dart';
import 'package:simba_remoto/protocolo/sinal.dart';

Future<void> main(List<String> a) async {
  final ch = await Chaves.derivar(a[0]);
  final d = DHT();
  await d.iniciar();
  final canal = CanalDHT(d, ch);
  final ok = a[2] == 'sem' ? false : await canal.lerEnderecos();
  stdout.writeln('e0 ok=$ok nós do PC=${canal.nosDoPc}');
  final s = await ch.selar({'v': 1, 't': 'oferta', 'sid': a[1], 'ts': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    'nome': 'teste-velocidade'}, 'v=0\r\n');
  if (a[2] == 'pc') {
    // só os nós do PC: grava direto (sem busca), como o app faz assim que lê o e0
    canal.enviar(s); // registra seq/pedaços; a gravação comum corre junto, mas medimos a hora da extra
    stdout.writeln('ENVIADO ${DateTime.now().toIso8601String()}');
  } else {
    final t = DateTime.now();
    await canal.enviar(s);
    stdout.writeln('ENVIADO ${t.toIso8601String()} (gravação comum terminou ${DateTime.now().difference(t).inMilliseconds}ms)');
  }
  await Future.delayed(const Duration(seconds: 8));
  d.fechar();
  exit(0);
}
