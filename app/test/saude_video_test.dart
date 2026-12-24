import 'package:flutter_test/flutter_test.dart';
import 'package:simba_remoto/saude_video.dart';

void main() {
  final t0 = DateTime(2026);
  DateTime t(int ms) => t0.add(Duration(milliseconds: ms));

  test('imagem que nunca chega: pede quadro e depois reconecta', () {
    final s = SaudeVideo(t0);
    final acoes = [for (var ms = 700; ms <= 6300; ms += 700) s.ler(0, t(ms))];
    expect(acoes.first, AcaoVideo.nada);
    expect(acoes[1], AcaoVideo.pedirQuadro);
    expect(acoes.last, AcaoVideo.reconectar);
    expect(acoes.where((a) => a == AcaoVideo.pedirQuadro).length, inInclusiveRange(3, 4));
    expect(s.temImagem, false);
  });

  test('quadros chegando: nunca age', () {
    final s = SaudeVideo(t0);
    for (var i = 1; i < 100; i++) {
      expect(s.ler(i * 8, t(i * 700)), AcaoVideo.nada);
    }
    expect(s.temImagem, true);
  });

  test('para no meio, volta do segundo plano sem reconectar à toa', () {
    final s = SaudeVideo(t0);
    s.ler(10, t(700));
    expect(s.ler(10, t(2100)), AcaoVideo.pedirQuadro);
    s.recomecar(t(60000));
    expect(s.ler(10, t(60700)), AcaoVideo.nada);
    expect(s.ler(20, t(61400)), AcaoVideo.nada);
  });
}
