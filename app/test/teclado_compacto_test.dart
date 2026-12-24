import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simba_remoto/teclado_pc.dart';

void main() {
  for (final (alt, compacto) in [(150.0, true), (200.0, true), (170.0, false), (210.0, false), (250.0, false), (380.0, false)]) {
    testWidgets('teclado de PC cabe em $alt px (compacto: $compacto)', (t) async {
      t.view.physicalSize = const Size(2340, 1080);
      t.view.devicePixelRatio = 2.75;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: TecladoPC(altura: alt, tecla: (_, _) {}, texto: (_) {}, clique: (_) {}, fechar: () {}, compacto: compacto,
                alternarTamanho: () {}),
          ),
        ),
      ));
      expect(t.takeException(), isNull);
    });
  }
}
