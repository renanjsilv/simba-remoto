import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simba_remoto/atualizacao.dart';

void main() {
  test('compara versões número a número', () {
    expect(compararVersoes('1.11.0', '1.10.0'), 1);
    expect(compararVersoes('1.10.1', '1.10.0'), 1);
    expect(compararVersoes('1.9.0', '1.10.0'), -1);
    expect(compararVersoes('1.11.0', '1.11.0+9'), 0);
    expect(compararVersoes('2', '1.99.99'), 1);
  });

  test('resumo do lançamento', () {
    const r = '{"versao":"1.18.0","novidades":["Um","Dois"],"android":{"caminho":"v1.18.0/Simba-Remoto.apk","tamanho":9}}';
    final a = lerResumo(r, '1.17.0')!;
    expect(a.apk, 'https://github.com/renanjsilv/simba-remoto/releases/download/v1.18.0/Simba-Remoto.apk');
    expect([a.versao, a.tamanho, a.notas], ['1.18.0', 9, '• Um\n\n• Dois']);
    expect(lerResumo(r, '1.18.0'), isNull);
    expect(lerResumo('{"versao":"9.0.0","novidades":[]}', '1.17.0'), isNull);
  });

  // Rede de verdade (GitHub): SIMBA_REDE=1 flutter test test/atualizacao_test.dart
  test('acha o APK mais novo nos lançamentos', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    String instalada = '1.10.0';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('simba/atualizar'), (c) async => c.method == 'versao' ? instalada : null);
    final a = await procurarAtualizacao();
    expect(a, isNotNull);
    // ignore: avoid_print
    print('nova: ${a!.versao} · ${a.apk} · ${a.tamanho} bytes\n${a.notas}');
    expect(a.apk, endsWith('.apk'));
    expect(compararVersoes(a.versao, '1.11.0'), greaterThanOrEqualTo(0));
    instalada = '99.0.0';
    expect(await procurarAtualizacao(), isNull);
  }, skip: Platform.environment['SIMBA_REDE'] == null);
}
