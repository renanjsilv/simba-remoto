import 'dart:io';
import 'package:simba_remoto/protocolo/sinal.dart';
Future<void> main() async {
  final k = await chaveSenha('segredo ç123', '123456789');
  print('${hex(k)} ${provaSenha(k, 'abcd', 'v=0\r\na=fingerprint:sha-256 aa:BB:cc\r\n')}');
  exit(0);
}
