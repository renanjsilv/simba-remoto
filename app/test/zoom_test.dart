import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:simba_remoto/main.dart';

void main() {
  const deitado = Size(900, 405); // celular 20:9 deitado (lógico)
  const emPe = Size(405, 900);

  test('zoom com o celular deitado não lança erro (antes: tela cinza)', () {
    for (final z in [1.0, 1.1, 1.2, 1.5, 2.0, 3.0, 4.0]) {
      for (final c in [0.0, 0.3, 0.5, 1.0]) {
        final r = retanguloVideo(deitado, 1366, 768, z, c, c);
        expect(r.width, closeTo(1366 * 405 / 768 * z, 0.01));
        // nunca deixa borda quando o vídeo passa da tela; centrado quando cabe
        if (r.width <= deitado.width) {
          expect(r.left, closeTo((deitado.width - r.width) / 2, 0.01));
        } else {
          expect(r.left, lessThanOrEqualTo(0));
          expect(r.right, greaterThanOrEqualTo(deitado.width - 0.01));
        }
        if (r.height > deitado.height) {
          expect(r.top, lessThanOrEqualTo(0));
          expect(r.bottom, greaterThanOrEqualTo(deitado.height - 0.01));
        }
      }
    }
  });

  test('em pé continua igual: zoom segue o cursor', () {
    final r = retanguloVideo(emPe, 1280, 720, 2, 0, 0.5);
    expect(r.left, 0);
    final r2 = retanguloVideo(emPe, 1280, 720, 2, 1, 0.5);
    expect(r2.right, closeTo(emPe.width, 0.01));
    final r1 = retanguloVideo(emPe, 1280, 720, 1, 0.9, 0.9);
    expect(r1.center.dx, closeTo(emPe.width / 2, 0.01));
    expect(r1.center.dy, closeTo(emPe.height / 2, 0.01));
  });

  test('área vazia (teclado ocupando tudo) não quebra', () {
    expect(retanguloVideo(const Size(900, 0), 1280, 720, 2, 0.5, 0.5), Rect.zero);
  });

  test('deitado com teclado: vídeo ocupa a largura e segue o cursor', () {
    const area = Size(900, 200);
    final r = retanguloVideo(area, 1280, 720, 1, 0.5, 0.9, preencherLargura: true);
    expect(r.width, closeTo(900, 0.01));
    expect(r.height, greaterThan(area.height));
    // o cursor (90% da altura) fica dentro da faixa visível
    final yCursor = r.top + 0.9 * r.height;
    expect(yCursor, inInclusiveRange(0, area.height));
  });
}
