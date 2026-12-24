// Decide, pelos quadros decodificados, se a imagem está viva.

enum AcaoVideo { nada, pedirQuadro, reconectar }

/// O PC manda pelo menos 12 quadros por segundo mesmo com a tela parada (versões antigas, 30): contador
/// parado é sempre problema, nunca "nada mudou na tela".
class SaudeVideo {
  static const pedirDepois = Duration(milliseconds: 1200);
  static const repetirPedido = Duration(milliseconds: 1200);
  static const reconectarDepois = Duration(seconds: 6);

  int _quadros = -1;
  DateTime _desde;
  DateTime? _pedido;
  bool temImagem = false;
  SaudeVideo(this._desde);

  /// Volta do segundo plano: o tempo parado não conta contra a conexão.
  void recomecar(DateTime agora) {
    _desde = agora;
    _pedido = null;
  }

  AcaoVideo ler(int quadros, DateTime agora) {
    if (_quadros >= 0 && quadros != _quadros || _quadros < 0 && quadros > 0) {
      _quadros = quadros;
      temImagem = true;
      recomecar(agora);
      return AcaoVideo.nada;
    }
    _quadros = quadros;
    final parado = agora.difference(_desde);
    if (parado >= reconectarDepois) return AcaoVideo.reconectar;
    if (parado >= pedirDepois && (_pedido == null || agora.difference(_pedido!) >= repetirPedido)) {
      _pedido = agora;
      return AcaoVideo.pedirQuadro;
    }
    return AcaoVideo.nada;
  }
}
