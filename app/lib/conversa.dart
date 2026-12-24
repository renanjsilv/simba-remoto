// Conversa com o computador: mensagens e arquivos. Os arquivos só passam depois do aceite, e quem
// recebe escolhe onde salvar. Os bytes vão pelo canal de dados "arquivos", aberto pelo PC e usado
// nos dois sentidos (protocolo em PROTOCOLO.md, igual ao simba_remoto/arquivos.py).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Uma mensagem da conversa (texto ou arquivo). `de`: 'eu' ou 'outro'.
class Mensagem {
  final String id;
  final String de;
  final String tipo; // 'texto' | 'arquivo'
  final String texto;
  final String nome;
  final int tam;
  final DateTime hora;
  /// arquivo: oferta, aguardando, aceito, enviando, recebendo, salvo, entregue, recusado, cancelado, erro
  String estado;
  int feito = 0;
  String? motivo;
  String? uri; // onde foi salvo (recebidos)
  String? caminho; // cópia temporária (enviados)
  Mensagem({
    required this.id,
    required this.de,
    required this.tipo,
    this.texto = '',
    this.nome = '',
    this.tam = 0,
    this.estado = '',
    DateTime? hora,
  }) : hora = hora ?? DateTime.now();

  bool get eu => de == 'eu';
  bool get emAndamento => const {'oferta', 'aguardando', 'aceito', 'enviando', 'recebendo'}.contains(estado);
}

/// Conversa com um computador (por código): continua a mesma quando a conexão cai e volta.
class Conversa extends ChangeNotifier {
  static final _todas = <String, Conversa>{};
  static Conversa de(String codigo) => _todas.putIfAbsent(codigo, Conversa._);
  Conversa._();

  final mensagens = <Mensagem>[];
  int naoLidas = 0;
  bool aberta = false; // a tela da conversa está à vista
  DateTime _ultimaNotificacao = DateTime(0);

  Mensagem? porId(String id) {
    for (final m in mensagens) {
      if (m.id == id) return m;
    }
    return null;
  }

  void adicionar(Mensagem m) {
    mensagens.add(m);
    if (mensagens.length > 300) mensagens.removeAt(0);
    if (!m.eu && !aberta) naoLidas++;
    notifyListeners();
  }

  void atualizar(String id, {String? estado, int? feito, String? motivo, String? uri}) {
    final m = porId(id);
    if (m == null) return;
    if (estado != null) m.estado = estado;
    if (feito != null) m.feito = feito;
    if (motivo != null) m.motivo = motivo;
    if (uri != null) m.uri = uri;
    // progresso: no máximo ~5 redesenhos por segundo
    final agora = DateTime.now();
    if (estado != null || agora.difference(_ultimaNotificacao).inMilliseconds > 200) {
      _ultimaNotificacao = agora;
      notifyListeners();
    }
  }

  void lida() {
    if (naoLidas == 0) return;
    naoLidas = 0;
    notifyListeners();
  }

  /// A conexão caiu: o que estava pela metade não continua.
  void conexaoEncerrada() {
    var mudou = false;
    for (final m in mensagens) {
      if (m.tipo == 'arquivo' && m.emAndamento) {
        m.estado = 'erro';
        m.motivo = 'A conexão foi encerrada.';
        mudou = true;
      }
    }
    if (mudou) notifyListeners();
  }

  /// Arquivo indo ou vindo agora (para a barrinha de progresso sobre a tela do PC).
  Mensagem? get transferindo {
    for (final m in mensagens.reversed) {
      if (m.estado == 'enviando' || m.estado == 'recebendo') return m;
    }
    return null;
  }
}

/// O canal "arquivos" (aberto pelo PC). Os binários que chegam são sempre do arquivo que o PC está
/// mandando; as respostas (salvo/erro) levam o id.
class CanalArquivos {
  final RTCDataChannel ch;
  final void Function(String id, {String? estado, int? feito, String? motivo}) avisar;
  /// Grava o arquivo recebido (caminho temporário) no destino escolhido; true se deu certo.
  final Future<bool> Function(String id, String temporario) finalizar;
  final String pastaTemp;
  CanalArquivos(this.ch, this.pastaTemp, {required this.avisar, required this.finalizar}) {
    ch.onMessage = (m) => _fila = _fila.then((_) => _mensagem(m)).catchError((_) {});
    ch.onDataChannelState = (st) {
      if (st == RTCDataChannelState.RTCDataChannelClosed) _fila = _fila.then((_) => _fechou());
    };
  }

  static const pedaco = 16 * 1024;
  static const filaMax = 1 << 20;
  Future<void> _fila = Future.value();
  Future<void> _envios = Future.value();
  final _aceitos = <String, int>{}; // id -> tamanho esperado
  final _respostas = <String, Completer<Map<String, dynamic>>>{};
  final _cancelados = <String>{};
  String? _idAtual;
  IOSink? _f;
  String? _temp;
  int _recebido = 0, _tam = 0;

  bool get aberto => ch.state == RTCDataChannelState.RTCDataChannelOpen;

  void _mandar(Map<String, Object?> m) {
    if (aberto) ch.send(RTCDataChannelMessage(jsonEncode(m)));
  }

  void aceitar(String id, int tam) => _aceitos[id] = tam;

  Future<void> _mensagem(RTCDataChannelMessage m) async {
    if (m.isBinary) {
      final f = _f;
      if (f == null) return;
      _recebido += m.binary.length;
      if (_recebido > _tam) {
        await _descartar('tamanho errado');
        return;
      }
      f.add(m.binary);
      avisar(_idAtual!, feito: _recebido);
      return;
    }
    final Map<String, dynamic> d;
    try {
      d = jsonDecode(m.text) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final id = '${d['id'] ?? ''}';
    switch (d['t']) {
      case 'ini':
        await _descartar(null);
        final tam = _aceitos.remove(id);
        if (tam == null) {
          _mandar({'t': 'erro', 'id': id, 'motivo': 'não aceito'});
          return;
        }
        _idAtual = id;
        _tam = tam;
        _recebido = 0;
        _temp = '$pastaTemp/recebendo-$id';
        _f = File(_temp!).openWrite();
        avisar(id, estado: 'recebendo', feito: 0);
      case 'fim':
        if (_f == null || _idAtual != id) return;
        await _f!.close();
        _f = null;
        final temp = _temp!;
        _temp = null;
        _idAtual = null;
        if (_recebido != _tam) {
          try {
            await File(temp).delete();
          } catch (_) {}
          _mandar({'t': 'erro', 'id': id, 'motivo': 'arquivo incompleto'});
          avisar(id, estado: 'erro', motivo: 'O arquivo chegou incompleto.');
          return;
        }
        if (await finalizar(id, temp)) {
          _mandar({'t': 'salvo', 'id': id});
          avisar(id, estado: 'salvo', feito: _tam);
        } else {
          _mandar({'t': 'erro', 'id': id, 'motivo': 'não deu para gravar no celular'});
          avisar(id, estado: 'erro', motivo: 'Não deu para gravar no lugar escolhido.');
        }
      case 'cancelar':
        if (_idAtual == id) await _descartar(null);
        _aceitos.remove(id);
        _cancelados.add(id);
        final r = _respostas[id];
        if (r != null && !r.isCompleted) r.complete({'t': 'cancelar'});
        avisar(id, estado: 'cancelado');
      case 'salvo' || 'erro':
        final r = _respostas[id];
        if (r != null && !r.isCompleted) r.complete(d);
    }
  }

  Future<void> _descartar(String? motivo) async {
    final id = _idAtual;
    if (_f == null || id == null) return;
    try {
      await _f!.close();
      await File(_temp!).delete();
    } catch (_) {}
    _f = null;
    _temp = null;
    _idAtual = null;
    if (motivo != null) {
      _mandar({'t': 'erro', 'id': id, 'motivo': motivo});
      avisar(id, estado: 'erro', motivo: 'Não foi possível receber ($motivo).');
    }
  }

  Future<void> _fechou() async {
    final id = _idAtual;
    await _descartar(null);
    if (id != null) avisar(id, estado: 'erro', motivo: 'A conexão caiu.');
    for (final r in _respostas.values) {
      if (!r.isCompleted) r.complete({'t': 'erro', 'motivo': 'a conexão caiu'});
    }
  }

  void cancelar(String id) {
    _cancelados.add(id);
    _aceitos.remove(id);
    if (_idAtual == id) _fila = _fila.then((_) => _descartar(null));
    final r = _respostas[id];
    if (r != null && !r.isCompleted) r.complete({'t': 'cancelar'});
    _mandar({'t': 'cancelar', 'id': id});
  }

  /// Envia (um de cada vez); o estado vai para a conversa pelo `avisar`.
  Future<void> enviar(String id, String caminho) {
    final f = _envios.then((_) => _enviar(id, caminho));
    _envios = f.catchError((_) {});
    return f;
  }

  Future<int> _naFila() async {
    try {
      return await ch.getBufferedAmount();
    } catch (_) {
      return ch.bufferedAmount ?? 0;
    }
  }

  Future<void> _enviar(String id, String caminho) async {
    if (_cancelados.contains(id)) return;
    final resp = _respostas[id] = Completer<Map<String, dynamic>>();
    RandomAccessFile? raf;
    try {
      raf = await File(caminho).open();
      final tam = await raf.length();
      _mandar({'t': 'ini', 'id': id, 'tam': tam});
      avisar(id, estado: 'enviando', feito: 0);
      var feito = 0;
      var n = 0;
      while (!resp.isCompleted) {
        final Uint8List b = await raf.read(pedaco);
        if (b.isEmpty) break;
        // não deixa acumular mais que ~1 MB na fila: o mouse e o teclado continuam respondendo
        if (++n % 8 == 0) {
          while (!resp.isCompleted && aberto && await _naFila() > filaMax) {
            await Future.delayed(const Duration(milliseconds: 25));
          }
        }
        if (!aberto) throw 'a conexão caiu';
        if (resp.isCompleted) break;
        await ch.send(RTCDataChannelMessage.fromBinary(b));
        feito += b.length;
        avisar(id, feito: feito);
      }
      if (!resp.isCompleted) _mandar({'t': 'fim', 'id': id});
      final r = await resp.future.timeout(const Duration(minutes: 3));
      if (r['t'] == 'salvo') {
        avisar(id, estado: 'entregue', feito: tam);
      } else if (r['t'] == 'cancelar') {
        avisar(id, estado: 'cancelado');
      } else {
        avisar(id, estado: 'erro', motivo: 'Não chegou: ${r['motivo'] ?? 'erro no computador'}.');
      }
    } catch (e) {
      debugPrint('envio de arquivo: $e');
      avisar(id, estado: 'erro', motivo: e == 'a conexão caiu' ? 'A conexão caiu durante o envio.' : 'Não foi possível enviar.');
    } finally {
      await raf?.close();
      _respostas.remove(id);
      try {
        await File(caminho).delete();
      } catch (_) {}
    }
  }
}
