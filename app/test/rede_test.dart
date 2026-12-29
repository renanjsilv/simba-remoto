import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simba_remoto/rede.dart';

void main() {
  test('nome recebido nunca sai da pasta', () {
    expect(nomeSeguro('../../x.sh'), 'x.sh');
    expect(nomeSeguro('..'), 'arquivo');
    expect(nomeSeguro(r'a\b:c.txt'), 'b_c.txt');
  });

  // com o serviço de verdade do PC: SIMBA_REDE_ARQUIVOS="ip porta id" flutter test test/rede_test.dart
  final alvo = Platform.environment['SIMBA_REDE_ARQUIVOS']?.split(' ');
  test('pedir, listar, baixar e enviar', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('simba/atualizar'), (_) async => 'Aparelho de teste');
    final r = Rede()..meuId = 'f' * 64;
    void anuncio(String id) => r.recebido(
        Uint8List.fromList(utf8.encode('SRF1${jsonEncode({'id': id, 'n': 'PC', 's': 'simba', 'p': int.parse(alvo![1])})}')), alvo[0]);
    anuncio('a' * 64);
    await expectLater(r.pedir(r.aparelhos.single), throwsA(isA<FalhaRede>().having((e) => e.codigo, 'código', 502)));
    anuncio(alvo![2]);
    final a = r.aparelhos.firstWhere((x) => x.id == alvo[2]);
    await expectLater(r.listar(a, '/'), throwsA(isA<FalhaRede>()));
    await r.pedir(a);
    expect(r.liberado(a.id) && r.podeGravar(a.id), true);
    expect((await r.listar(a, '/')).map((i) => i.nome), contains('Documentos'));
    final tmp = await Directory.systemTemp.createTemp('sr');
    final f = File('${tmp.path}/Açaí & #1.txt')..writeAsStringSync('olá' * 100000);
    var visto = 0;
    await r.enviar(a, f, 'Açaí & #1.txt', '/Documentos', 0, (n, _) => visto = n, () => false);
    expect(visto, f.lengthSync());
    expect((await r.listar(a, '/Documentos')).map((i) => i.nome), contains('Açaí & #1.txt'));
    final b = await r.baixar(a, '/Documentos/Açaí & #1.txt', Directory('${tmp.path}/b'), (_, _) {}, () => false);
    expect(b.readAsStringSync(), f.readAsStringSync());
    r.dispose();
  }, skip: alvo == null ? 'precisa do serviço' : false);
}
