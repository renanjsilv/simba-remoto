import 'dart:io';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:simba_remoto/protocolo/dht.dart';
Future<void> main() async {
  final d = DHT(); await d.iniciar();
  final par = await Ed25519().newKeyPairFromSeed(List.filled(32, 7));
  final pub = Uint8List.fromList((await par.extractPublicKey()).bytes);
  final salt = Uint8List.fromList('c0'.codeUnits);
  final alvos = await d.preparar(pub, salt);
  print('alvos ${alvos.length}');
  final v = Uint8List.fromList('ola'.codeUnits); final seq = DateTime.now().millisecondsSinceEpoch;
  final sig = await Ed25519().sign(bufferAssinatura(salt, seq, v), keyPair: par);
  for (final (no, tok) in alvos.take(3)) {
    try { print(await d.consultar(no, 'put', {'k': pub, 'salt': salt, 'seq': seq, 'sig': Uint8List.fromList(sig.bytes), 'v': v, 'token': tok}, espera: const Duration(seconds: 2))); }
    catch (e) { print('put $no: $e'); }
  }
  exit(0);
}
