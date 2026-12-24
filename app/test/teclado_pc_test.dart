import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simba_remoto/teclado_pc.dart';

void main() {
  testWidgets('teclado de PC: modificadores, texto e atalhos', (t) async {
    final enviados = <String>[];
    final chave = GlobalKey();
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    await t.pumpWidget(MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Align(
          alignment: Alignment.bottomCenter,
          child: RepaintBoundary(
            key: chave,
            child: TecladoPC(
              altura: 340,
              tecla: (k, m) => enviados.add('tecla $k ${m.join("+")}'),
              texto: (s) => enviados.add('texto $s'),
              clique: (b) => enviados.add('clique $b'),
              fechar: () {},
            ),
          ),
        ),
      ),
    ));

    Future<void> toque(String rotulo, {int i = 0}) async {
      await t.tap(find.text(rotulo).at(i));
      await t.pump();
    }

    await toque('a'); // texto simples
    await toque('Ctrl');
    await toque('c'); // Ctrl+C, e o Ctrl solta
    await toque('v'); // já sem Ctrl
    await toque('Shift');
    await toque('!'); // a tecla 1 com Shift mostra e envia "!"
    await toque('Ctrl');
    await toque('Ctrl'); // travado
    await toque('Shift');
    await toque('Esc'); // Ctrl+Shift+Esc
    await toque('z'); // Ctrl ainda travado
    await toque('Ctrl (fixo)'); // solta
    await toque('Alt');
    await toque('F4');
    await t.ensureVisible(find.text('Super+V'));
    await t.pump();
    await toque('Super+V'); // colar, sempre à mão no cabeçalho
    await t.ensureVisible(find.text('Atalhos'));
    await t.pump();
    await toque('Atalhos');
    await t.ensureVisible(find.text('Ctrl+Alt+Del').first);
    await t.pump();
    await toque('Ctrl+Alt+Del');

    expect(enviados, [
      'texto a',
      'tecla c ctrl',
      'texto v',
      'texto !',
      'tecla Escape ctrl+shift',
      'tecla z ctrl',
      'tecla F4 alt',
      'tecla v super',
      'tecla Delete ctrl+alt',
    ]);

    // imagem para conferir o layout (fontes de teste do Flutter: retângulos no lugar das letras)
    await t.ensureVisible(find.text('Teclado'));
    await t.pump();
    await toque('Teclado');
    final img = await (chave.currentContext!.findRenderObject() as RenderRepaintBoundary).toImage(pixelRatio: 2);
    final png = await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png));
    File('/tmp/teclado_pc.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}
