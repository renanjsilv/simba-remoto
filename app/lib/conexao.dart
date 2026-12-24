// Liga tudo: chaves do código → oferta WebRTC → LAN + DHT em paralelo → resposta → P2P.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'conversa.dart';
import 'perfil.dart';
import 'saude_video.dart';
import 'protocolo/dht.dart';
import 'protocolo/sinal.dart';

/// Recado curto para a tela (snackbar); `uri`: arquivo salvo, dá para abrir.
class Aviso {
  final String texto;
  final String? uri;
  /// true: veio da conversa (o aviso ganha "Ver", que abre a conversa)
  final bool conversa;
  const Aviso(this.texto, {this.uri, this.conversa = false});
}

enum Fase {
  preparando, procurando, aguardandoPc, pedindoSenha, aguardandoAceite, conectando, conectado, falhou, recusado,
  encerrado
}

class Conexao extends ChangeNotifier {
  final String codigo;
  final String meuNome;
  final String? ipVizinho;
  /// Ficha de reconexão da sessão anterior (dada pelo PC pelo canal cifrado).
  final (String, Uint8List)? ficha;
  /// Chave da senha digitada enquanto esperava o aceite (refaz o pedido já com ela).
  final Uint8List? chaveInicial;
  Conexao(this.codigo, this.meuNome, {this.ipVizinho, this.ficha, this.chaveInicial});

  /// Ficha nova que o PC mandou nesta sessão (para reconectar se cair).
  (String, Uint8List)? fichaRecebida;
  bool foiConectado = false;
  Timer? _timerQueda;

  Fase fase = Fase.preparando;
  final etapas = <String>[];
  String? erro;
  String? nomePc;
  /// Dono do computador (nome e foto da conta), mandado pelo PC assim que o canal abre.
  String? nomeDono;
  Uint8List? fotoDono;
  /// O PC pediu para esperar o aceite (protocolo v2); `senhaPossivel`: dá para entrar com senha.
  bool aceitePendente = false;
  bool senhaPossivel = false;
  bool pausado = false;     // o dono está mexendo no mouse
  bool controle = true;     // false: o dono deixou só ver a tela
  bool _pcConectado = false;
  bool encerradoPeloPc = false;
  Perfil? _perfil;
  String caminho = '';
  int larguraTela = 0, alturaTela = 0;

  // acesso não supervisionado
  Uint8List? _chaveSenha;
  bool _fichaUsada = false;
  bool usouSenhaSalva = false;
  String? erroSenha;
  Future<void> Function(String senha, bool salvar)? _enviarSenha;
  Future<void> entrarComSenha(String senha, bool salvar) async => _enviarSenha?.call(senha, salvar);

  RTCPeerConnection? pc;
  RTCDataChannel? canal;

  // ---- área de transferência, arquivos e som
  static const _nativo = MethodChannel('simba/arquivos');
  /// O que o PC sabe fazer além da tela (versões antigas não mandam nada).
  Set<String> recursosPc = {};
  final avisos = StreamController<Aviso>.broadcast();
  /// Conversa com este PC (continua a mesma entre reconexões).
  late final Conversa conversa = Conversa.de(codigo);
  CanalArquivos? _arq;
  final _destinos = <String, String>{}; // id -> uri escolhida para salvar
  String? _ultimoTexto;
  int _ultimoCarimbo = 0;
  MediaStreamTrack? _trilhaSom;
  static bool somPreferido = true; // vale para as próximas conexões (reconexão inclusive)
  bool somLigado = somPreferido;
  bool get temSom => _trilhaSom != null && recursosPc.contains('som');
  bool get temConversa => recursosPc.contains('chat');
  static bool _audioConfigurado = false;
  /// Trocado por um novo quando o app volta do segundo plano (ver [renovarImagem]).
  RTCVideoRenderer renderer = RTCVideoRenderer();
  MediaStream? _streamVideo;
  String? _faixaVideo;
  bool _renovando = false;
  SaudeVideo? _saude;
  Timer? _timerSaude;
  bool _lendoSaude = false;
  Timer? _timerPing;
  /// true: a primeira imagem já chegou nesta conexão.
  bool get temImagem => !kIsWeb && Platform.isAndroid ? _naTela : (_saude?.temImagem ?? false);
  int _semTela = 0;

  /// O vídeo chegou de fato à tela (o Android só informa o tamanho ao desenhar o primeiro quadro).
  bool get _naTela => renderer.value.width > 0;

  /// Liga pela faixa, não pelo stream: o Android anuncia a faixa um instante antes de registrar o
  /// stream, e ligar por ele nesse intervalo falhava calado (tela preta com o controle funcionando).
  Future<void> _ligarNaTela(RTCVideoRenderer r) async {
    r.onResize = () {
      if (!_fechada) notifyListeners();
    };
    try {
      await r.setSrcObject(stream: _streamVideo, trackId: _faixaVideo);
    } catch (e) {
      debugPrint('ligar vídeo: $e');
    }
  }
  DHT? _dht;
  CanalLAN? _lan;
  bool _fechada = false;
  Timer? _timerStats;

  void _etapa(String s) {
    etapas.add(s);
    notifyListeners();
  }

  void _fase(Fase f) {
    if (f == Fase.conectado && fase != Fase.conectado) _vigiarImagem();
    fase = f;
    notifyListeners();
  }

  Future<void> iniciar() async {
    try {
      await _iniciar();
    } catch (e) {
      if (_fechada) return;
      erro = 'Não foi possível conectar. Tente novamente.';
      debugPrint('conexão: $e');
      _fase(Fase.falhou);
      await _limparSinal();
    }
  }

  Future<void> _iniciar() async {
    await renderer.initialize();
    if (!_audioConfigurado && !kIsWeb && Platform.isAndroid) {
      // som do PC como mídia (alto-falante, volume de mídia), sem pausar a música de quem usa
      _audioConfigurado = true;
      try {
        await Helper.setAndroidAudioConfiguration(AndroidAudioConfiguration(
          manageAudioFocus: false,
          androidAudioMode: AndroidAudioMode.normal,
          androidAudioStreamType: AndroidAudioStreamType.music,
          androidAudioAttributesUsageType: AndroidAudioAttributesUsageType.media,
          androidAudioAttributesContentType: AndroidAudioAttributesContentType.music,
        ));
      } catch (_) {}
    }
    _etapa('Gerando chaves a partir do código…');
    final ch = await Chaves.derivar(codigo);

    // DHT começa já (aquecendo) enquanto o WebRTC coleta candidatos
    final prefs = await SharedPreferences.getInstance();
    _dht = DHT()..importarNos(prefs.getStringList('nos_dht') ?? []);
    await _dht!.iniciar();
    final canalDht = CanalDHT(_dht!, ch);
    final aquecendo = canalDht.aquecer().catchError((_) {});

    _etapa('Coletando caminhos de rede (IPv4, IPv6, STUN)…');
    pc = await createPeerConnection({
      'iceServers': [
        {'urls': 'stun:stun.l.google.com:19302'},
        {'urls': 'stun:stun.cloudflare.com:3478'},
        {'urls': 'stun:stun1.l.google.com:19302'},
      ],
      'sdpSemantics': 'unified-plan',
      'iceCandidatePoolSize': 2,
    });
    canal = await pc!.createDataChannel('controle', RTCDataChannelInit()..ordered = true);
    canal!.onDataChannelState = (st) {
      if (st == RTCDataChannelState.RTCDataChannelOpen && _perfil != null) {
        enviar({'t': 'ola', 'perfil': _perfil!.paraEnvio(), 'rec': ['clip', 'chat', 'som']});
      }
    };
    canal!.onMessage = (m) {
      try {
        _mensagem(jsonDecode(m.text) as Map<String, dynamic>);
      } catch (_) {}
    };
    await pc!.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly));
    await pc!.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly));
    pc!.onDataChannel = (ch) {
      if (ch.label == 'arquivos') _abrirCanalArquivos(ch);
    };
    pc!.onTrack = (ev) async {
      if (ev.track.kind == 'audio') {
        _trilhaSom = ev.track;
        ev.track.enabled = somLigado;
        notifyListeners();
        return;
      }
      if (ev.streams.isNotEmpty) {
        _streamVideo = ev.streams.first;
      } else {
        final s = await createLocalMediaStream('remoto');
        await s.addTrack(ev.track);
        _streamVideo = s;
      }
      if (_fechada) return;
      _faixaVideo = ev.track.id;
      await _ligarNaTela(renderer);
      if (!_fechada) notifyListeners();
    };
    pc!.onConnectionState = (st) {
      if (_fechada) return;
      if (st == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _timerQueda?.cancel();
        _pcConectado = true;
        _limparSinal();
        _descobrirCaminho();
        if (aceitePendente) return; // conexão pronta; a tela só vem depois do aceite
        foiConectado = true;
        _fase(Fase.conectado);
      } else if (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _timerQueda?.cancel();
        erro = foiConectado ? 'A conexão caiu.' : 'Não foi possível conectar a este computador agora. Verifique a internet e tente novamente.';
        _fase(foiConectado ? Fase.encerrado : Fase.falhou);
      } else if (st == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        // queda momentânea (troca de rede, tela apagando): o ICE às vezes se recupera sozinho. Como
        // reconectar leva menos de 1 s, não vale esperar muito.
        _timerQueda?.cancel();
        _timerQueda = Timer(const Duration(milliseconds: 2500), _caiu);
      } else if (st == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        if (fase == Fase.conectado) _fase(Fase.encerrado);
      }
    };

    final coletado = Completer<void>();
    var temHost = false;
    pc!.onIceCandidate = (cand) {
      if (cand.candidate != null && cand.candidate!.contains(' typ host ') && !temHost) {
        temHost = true;
        Future.delayed(const Duration(milliseconds: 80), () {
          if (!coletado.isCompleted) coletado.complete();
        });
      }
    };
    pc!.onIceGatheringState = (s) {
      if (s == RTCIceGatheringState.RTCIceGatheringStateComplete && !coletado.isCompleted) {
        coletado.complete();
      }
    };
    // áudio só de ida (o som do PC); o transceptor acima já pede, sem microfone
    await pc!.setLocalDescription(await pc!.createOffer({
      'mandatory': {'OfferToReceiveAudio': true, 'OfferToReceiveVideo': true},
      'optional': [],
    }));
    await coletado.future.timeout(const Duration(milliseconds: 500), onTimeout: () {});
    final local = (await pc!.getLocalDescription())!;
    final sdp = enxugarSdp(local.sdp!);
    // Senha salva deste PC (acesso não supervisionado): entra direto, sem ninguém aceitar no PC
    final salva = prefs.getString('senha_$codigo');
    _chaveSenha = chaveInicial ?? (salva != null ? _deHex(salva) : null);
    usouSenhaSalva = chaveInicial == null && _chaveSenha != null;
    _perfil = await Perfil.carregar();
    // "sempre aceitar deste aparelho": chave que o PC deu numa conexão anterior
    (String, Uint8List)? aparelho;
    try {
      final a = jsonDecode(prefs.getString('aparelho_$codigo') ?? 'null');
      if (a is Map && a['id'] is String && a['k'] is String) aparelho = (a['id'] as String, _deHex(a['k'] as String));
    } catch (_) {}

    // Inicializa canal LAN antes da oferta para incluir porta local
    _lan = CanalLAN(ch);
    try {
      await _lan!.iniciar();
    } catch (_) {
      _lan = null;
    }

    var sid = '';
    late Uint8List selado;
    Future<void> novaOferta({bool mesmoSid = false}) async {
      if (!mesmoSid || sid.isEmpty) sid = hex(List.generate(8, (_) => Random.secure().nextInt(256)));
      final cab = <String, Object?>{
        'v': 1,
        't': 'oferta',
        'sid': sid,
        'ts': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'nome': _perfil?.nome ?? meuNome,
        'v2': 1, // aceite dentro da conexão, com nome e foto
        'so': 'android',
        'ap': _perfil?.aparelho ?? 'Android',
      };
      if (_lan?.portaLocal != null) {
        cab['pl'] = [_lan!.portaLocal, _lan!.portaLocal6 ?? 0];
      }
      final nh = canalDht.nosCompactos();
      if (nh.isNotEmpty) cab['nh'] = base64.encode(nh); // o PC grava a resposta onde já estamos lendo
      if (aparelho != null) { // também ao reconectar: se o PC reiniciou, a ficha não vale mais
        cab['aparelho_id'] = aparelho.$1;
        cab['prova_aparelho'] = provaSenha(aparelho.$2, sid, sdp);
      }
      if (_chaveSenha != null) cab['prova'] = provaSenha(_chaveSenha!, sid, sdp);
      // o pedido refeito com o mesmo sid (só para levar os nós da DHT) é o mesmo pedido: sem a ficha
      // o PC tratava como gente nova e esperava alguém aceitar
      if (ficha != null && (mesmoSid || !_fichaUsada)) {
        // reconexão: o PC reconhece a ficha e aceita sem aceite/senha
        _fichaUsada = true;
        cab['ficha_id'] = ficha!.$1;
        cab['prova_ficha'] = provaSenha(ficha!.$2, sid, sdp);
      }
      selado = await ch.selar(cab, sdp);
    }

    await novaOferta();
    _fase(Fase.procurando);
    _etapa(ipVizinho != null ? 'Conectando diretamente ao PC na rede local…' : 'Procurando o PC na rede local…');
    _etapa('Publicando o pedido na rede P2P mundial (DHT, sem servidor)…');

    var resposta = Completer<(Map<String, dynamic>, String, String)>();
    var prazo = DateTime.now().add(const Duration(seconds: 90));
    Future<void> tentar(List<int> dados, String via) async {
      try {
        final (c, s) = await ch.abrir(dados);
        if (c['sid'] != sid) return;
        nomePc = c['nome'] as String? ?? nomePc;
        if (c['t'] == 'senha' && _chaveSenha == null && fase != Fase.pedindoSenha) {
          // ninguém precisa estar no PC: dá para entrar com a senha
          _etapa('O PC aceita acesso com senha.');
          _fase(Fase.pedindoSenha);
          prazo = DateTime.now().add(const Duration(minutes: 5));
        } else if ((c['t'] == 'resposta' || c['t'] == 'recusa') && !resposta.isCompleted) {
          if (c['t'] == 'resposta' && c['aguardar'] == 1) {
            aceitePendente = true;
            senhaPossivel = c['senha'] == 1;
          }
          resposta.complete((c, s, via));
        }
      } catch (_) {}
    }

    if (_lan != null) {
      _lan!.mensagens.listen((d) => tentar(d, 'rede local'));
    }

    // envio pelos dois caminhos; reenviado quando muda a oferta (senha digitada)
    var geracao = 0;
    void enviarPerto(int minha) {
      () async {
        for (var i = 0; i < 90 && !resposta.isCompleted && !_fechada && minha == geracao; i++) {
          await _lan?.enviar(selado);
          if (ipVizinho != null) {
            try {
              await _lan?.enviar(selado, destino: InternetAddress(ipVizinho!));
            } catch (_) {}
          }
          for (final (ip, porta) in canalDht.diretos) {
            await _lan?.enviar(selado, destino: ip, porta: porta);
          }
          await Future.delayed(Duration(milliseconds: i < 12 ? 150 : 700));
        }
      }();
    }

    Future<void> enviarTudo({bool perto = true}) async {
      final minha = perto ? ++geracao : geracao;
      if (perto) enviarPerto(minha);
      final ok = await canalDht.enviar(selado);
      if (_fechada || minha != geracao) return;
      if (!ok && !await canalDht.enviar(selado)) {
        _etapa('Não consegui gravar na DHT (sem internet?). Seguindo só pela rede local.');
      } else {
        _etapa(_chaveSenha != null ? 'Pedido com senha gravado na DHT…' : 'Pedido gravado na DHT. Aguardando o PC aceitar…');
      }
      if (fase == Fase.procurando) _fase(Fase.aguardandoPc);
    }

    // rede local e endereços diretos (IPv6) saem já, sem esperar a DHT aquecer
    enviarPerto(++geracao);

    // Atalho: o PC publica (item e0) onde atende direto e quais nós da DHT ele sonda a cada ~0,5 s.
    // Mandando o pedido para lá, ele chega em ~1 s mesmo de outra rede, sem esperar a DHT espalhar.
    Future<void> atalho(Future<bool> leitura) async {
      try {
        if (!await leitura || _fechada || resposta.isCompleted) return;
        for (final (ip, porta) in canalDht.diretos) {
          await _lan?.enviar(selado, destino: ip, porta: porta);
        }
        await canalDht.enviarAoPc();
      } catch (_) {}
    }
    // o e0 guardado da última conexão vale na hora (o PC renova a cada 4 min, os nós mudam pouco);
    // a leitura fresca corre junto e substitui
    final guardado = prefs.getString('e0_$codigo');
    if (guardado != null) {
      try {
        atalho(canalDht.usarEnderecos(base64.decode(guardado)));
      } catch (_) {}
    }
    atalho(canalDht.lerEnderecos().then((ok) {
      if (ok && canalDht.e0 != null) prefs.setString('e0_$codigo', base64.encode(canalDht.e0!));
      return ok;
    }));

    // com os nós de leitura já localizados (aquecer), o pedido leva "nh" junto: o PC grava a
    // resposta exatamente onde estamos lendo. Espera pouco: a rede local já está tentando.
    await aquecendo.timeout(const Duration(milliseconds: 1200), onTimeout: () {});
    if (_fechada) return;
    if (!resposta.isCompleted && fase != Fase.pedindoSenha) {
      if (canalDht.nosCompactos().isNotEmpty) await novaOferta(mesmoSid: true);
      enviarTudo(perto: false);
    }
    () async {
      await aquecendo;
      var volta = 0;
      while (!_fechada) {
        if (!resposta.isCompleted) {
          try {
            final d = await canalDht.receber();
            if (d != null) await tentar(d, 'DHT');
          } catch (_) {}
        }
        // a resposta costuma chegar nos primeiros segundos: sonda rápido no começo
        await Future.delayed(Duration(milliseconds: volta++ < 30 ? 250 : 700));
        if (fase == Fase.conectando || fase == Fase.conectado || fase == Fase.falhou || fase == Fase.recusado) break;
      }
    }();

    _enviarSenha = (String senha, bool salvar) async {
      _etapa('Derivando a chave da senha…');
      _chaveSenha = await chaveSenha(senha, codigo);
      if (salvar) {
        await prefs.setString('senha_$codigo', hex(_chaveSenha!));
      }
      usouSenhaSalva = false;
      erroSenha = null;
      await novaOferta();
      _fase(Fase.aguardandoPc);
      prazo = DateTime.now().add(const Duration(seconds: 60));
      enviarTudo();
    };

    while (true) {
      final (Map<String, dynamic>, String, String) r;
      try {
        r = await resposta.future.timeout(const Duration(seconds: 1));
      } on TimeoutException {
        if (_fechada) return;
        if (DateTime.now().isAfter(prazo)) {
          throw 'O computador não respondeu. Confira se o código está correto e se o Simba Remoto está aberto nele.';
        }
        continue;
      }
      final (cab, sdpPc, via) = r;
      if (cab['t'] == 'recusa' && _chaveSenha != null &&
          (cab['motivo'] == 'senha incorreta' || '${cab['motivo']}'.contains('senha'))) {
        // senha salva antiga ou digitada errada: pede de novo
        if (usouSenhaSalva) await prefs.remove('senha_$codigo');
        erroSenha = cab['motivo'] == 'senha incorreta'
            ? (usouSenhaSalva ? 'A senha salva não vale mais. Digite a nova.' : 'Senha incorreta.')
            : '${cab['motivo']}';
        _chaveSenha = null;
        if ('${cab['motivo']}'.contains('desativado') || '${cab['motivo']}'.contains('minutos')) {
          erro = erroSenha;
          _fase(Fase.recusado);
          await _limparSinal();
          return;
        }
        resposta = Completer();
        prazo = DateTime.now().add(const Duration(minutes: 5));
        _fase(Fase.pedindoSenha);
        continue;
      }
      await prefs.setStringList('nos_dht', _dht!.exportarNos());
      if (cab['t'] == 'recusa') {
        erro = cab['motivo'] == 'ocupado'
            ? 'O computador remoto já está em outra conexão.'
            : (cab['motivo'] != null ? 'Recusado: ${cab['motivo']}' : 'A conexão foi recusada no computador remoto.');
        _fase(Fase.recusado);
        await _limparSinal();
        return;
      }
      if (_chaveSenha != null) _etapa('Senha aceita (acesso não supervisionado).');
      await _conectarCom(sdpPc, via, local.sdp!);
      return;
    }
  }

  Future<void> _conectarCom(String sdpPc, String via, String sdpLocal) async {
    _etapa('Resposta recebida via $via. Abrindo conexão direta (ICE + DTLS)…');
    _fase(aceitePendente ? Fase.aguardandoAceite : Fase.conectando);
    await pc!.setRemoteDescription(RTCSessionDescription(sdpPc, 'answer'));
    Future.delayed(Duration(seconds: ficha != null ? 12 : 30), () {
      if (fase == Fase.conectando && !_fechada) {
        erro = 'O computador demorou para responder. Tente novamente.';
        _fase(Fase.falhou);
      }
    });
    Future.delayed(const Duration(seconds: 80), () {
      if (fase == Fase.aguardandoAceite && !_fechada) {
        erro = 'Ninguém aceitou o pedido no computador.';
        _fase(Fase.recusado);
      }
    });
  }

  static Uint8List _deHex(String h) =>
      Uint8List.fromList(List.generate(h.length ~/ 2, (i) => int.parse(h.substring(i * 2, i * 2 + 2), radix: 16)));

  void _caiu() {
    if (_fechada || fase != Fase.conectado) return;
    erro = 'A conexão caiu.';
    _fase(Fase.encerrado);
  }

  // ------------------------------------------------ imagem: sempre conferida
  /// Confere a cada segundo se os quadros continuam chegando; se não, pede um quadro completo ao PC
  /// e, se nem assim, refaz a conexão. (Antes a tela ficava preta com o mouse funcionando.)
  void _vigiarImagem() {
    _timerSaude?.cancel();
    final saude = _saude = SaudeVideo(DateTime.now());
    _timerSaude = Timer.periodic(const Duration(milliseconds: 700), (_) async {
      if (_fechada || fase != Fase.conectado || _lendoSaude) return;
      _lendoSaude = true;
      try {
        final n = await _quadrosDecodificados();
        if (_fechada || n == null || fase != Fase.conectado || !identical(saude, _saude)) return;
        final antes = temImagem;
        if (n > 0 && !_naTela && !_renovando && _streamVideo != null) {
          // decodifica mas não aparece: religa e, se não bastar, troca a superfície
          debugPrint('vídeo sem tela: religando');
          if (++_semTela % 4 == 0) {
            await renovarImagem();
          } else {
            await _ligarNaTela(renderer);
          }
        }
        switch (saude.ler(n, DateTime.now())) {
          case AcaoVideo.nada:
            break;
          case AcaoVideo.pedirQuadro:
            debugPrint('vídeo parado: pedindo um quadro completo');
            enviar({'t': 'chave'});
            // internet só lenta responde a tempo; PC sumido, não
            _provarConexao(const Duration(milliseconds: 2500));
          case AcaoVideo.reconectar:
            debugPrint('vídeo parado: refazendo a conexão');
            _caiu();
            return;
        }
        if (temImagem != antes) notifyListeners();
      } catch (_) {
      } finally {
        _lendoSaude = false;
      }
    });
  }

  Future<int?> _quadrosDecodificados() async {
    for (final r in await pc!.getStats()) {
      if (r.type == 'inbound-rtp' && (r.values['kind'] ?? r.values['mediaType']) == 'video') {
        return (r.values['framesDecoded'] as num?)?.toInt() ?? 0;
      }
    }
    return null;
  }

  /// Com o app em segundo plano o Android joga fora a superfície onde o vídeo é desenhado; os quadros
  /// continuavam chegando numa superfície morta e a tela ficava preta. Uma nova resolve sempre.
  Future<void> renovarImagem() async {
    final s = _streamVideo;
    if (_fechada || s == null || _renovando) return;
    _renovando = true;
    try {
      final nova = RTCVideoRenderer();
      await nova.initialize();
      if (_fechada) {
        await nova.dispose();
        return;
      }
      await _ligarNaTela(nova);
      final velha = renderer;
      renderer = nova;
      notifyListeners();
      // só depois de a tela parar de usar a antiga
      Future.delayed(const Duration(milliseconds: 500), () async {
        try {
          velha.srcObject = null;
          await velha.dispose();
        } catch (_) {}
      });
      enviar({'t': 'chave'});
    } catch (e) {
      debugPrint('renovar imagem: $e');
    } finally {
      _renovando = false;
    }
  }

  /// O app voltou do segundo plano: imagem nova e prova de que a conexão ainda vale. Sem resposta em
  /// 1,2 s reconecta já, em vez de esperar o WebRTC perceber (5 a 30 s).
  void voltou() {
    if (_fechada || fase != Fase.conectado) return;
    _saude?.recomecar(DateTime.now());
    renovarImagem();
    _provarConexao(const Duration(milliseconds: 1200));
  }

  /// Pergunta se o PC ainda está lá; sem resposta no prazo, reconecta.
  void _provarConexao(Duration prazo) {
    if (!recursosPc.contains('ping') || (_timerPing?.isActive ?? false)) return;
    _timerPing = Timer(prazo, _caiu);
    enviar({'t': 'ping'});
  }

  void _mensagem(Map<String, dynamic> j) {
    switch (j['t']) {
      case 'pong':
        _timerPing?.cancel();
      case 'ficha':
        fichaRecebida = (j['id'] as String, _deHex(j['k'] as String));
      case 'tela':
        larguraTela = j['w'] ?? 0;
        alturaTela = j['h'] ?? 0;
        nomePc = j['nome'] ?? nomePc;
        controle = j['controle'] != false;
        if (j['rec'] is List) recursosPc = {for (final x in j['rec'] as List) '$x'};
        Future.delayed(const Duration(milliseconds: 600), () => sincronizarArea(inicial: true));
        if (aceitePendente) {
          aceitePendente = false;
          if (_pcConectado) {
            foiConectado = true;
            _fase(Fase.conectado);
            return;
          }
          _fase(Fase.conectando);
          return;
        }
        notifyListeners();
      case 'dono':
        nomeDono = '${j['nome'] ?? ''}'.trim();
        if (nomeDono!.isEmpty) nomeDono = null;
        if ('${j['pc'] ?? ''}'.isNotEmpty) nomePc = '${j['pc']}';
        try {
          final f = base64.decode('${j['foto'] ?? ''}');
          fotoDono = f.length > 8 && f.length < 200000 ? f : null;
        } catch (_) {}
        notifyListeners();
      case 'recusa':
        erro = '${j['motivo'] ?? 'A conexão foi recusada no computador remoto.'}';
        _fase(Fase.recusado);
        fechar();
      case 'fim':
        erro = '${j['motivo'] ?? 'O computador remoto encerrou a conexão.'}';
        encerradoPeloPc = true; // de propósito: não tenta reconectar
        _fase(Fase.encerrado);
        fechar();
      case 'pausado':
        pausado = j['v'] == true;
        notifyListeners();
      case 'clip':
        _textoDoPc('${j['s'] ?? ''}');
      case 'chat':
        final t = '${j['s'] ?? ''}';
        if (t.trim().isEmpty) return;
        conversa.adicionar(Mensagem(id: '${j['id'] ?? _novoId()}', de: 'outro', tipo: 'texto', texto: t));
        if (!conversa.aberta) avisos.add(Aviso('${nomePc ?? 'Computador'}: $t', conversa: true));
      case 'arq':
        final id = '${j['id'] ?? ''}';
        if (id.isEmpty || conversa.porId(id) != null) return;
        final nome = '${j['nome'] ?? 'arquivo'}'.split(RegExp(r'[/\\]')).last;
        conversa.adicionar(Mensagem(
            id: id, de: 'outro', tipo: 'arquivo', nome: nome, tam: (j['tam'] as num?)?.toInt() ?? 0, estado: 'oferta'));
        if (!conversa.aberta) avisos.add(Aviso('${nomePc ?? 'O computador'} quer enviar $nome', conversa: true));
      case 'arq_resp':
        final id = '${j['id'] ?? ''}';
        final m = conversa.porId(id);
        if (m == null || !m.eu || m.estado != 'aguardando') return;
        if (j['ok'] == true && _arq != null && m.caminho != null) {
          conversa.atualizar(id, estado: 'aceito');
          _arq!.enviar(id, m.caminho!);
        } else {
          conversa.atualizar(id, estado: 'recusado');
          if (m.caminho != null) File(m.caminho!).delete().catchError((_) => File(''));
        }
      case 'aparelho':
        if (j['id'] is String && j['k'] is String) {
          SharedPreferences.getInstance()
              .then((p) => p.setString('aparelho_$codigo', jsonEncode({'id': j['id'], 'k': j['k']})));
        }
    }
  }

  Future<void> _descobrirCaminho() async {
    try {
      final stats = await pc!.getStats();
      String? parId;
      for (final r in stats) {
        if (r.type == 'transport' && r.values['selectedCandidatePairId'] != null) {
          parId = r.values['selectedCandidatePairId'];
        }
      }
      final par = stats.where((r) => r.id == parId || (r.type == 'candidate-pair' && r.values['nominated'] == true)).firstOrNull;
      if (par != null) {
        final remoto = stats.where((r) => r.id == par.values['remoteCandidateId']).firstOrNull;
        final tipo = remoto?.values['candidateType'];
        final ip = '${remoto?.values['address'] ?? remoto?.values['ip'] ?? ''}';
        caminho = switch (tipo) {
          'host' => ip.contains(':') ? 'Direto por IPv6' : 'Direto na rede local',
          'srflx' || 'prflx' => 'Direto pela internet (NAT atravessado)',
          'relay' => 'Por retransmissão',
          _ => 'Direto (P2P)',
        };
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _limparSinal() async {
    _lan?.fechar();
    _lan = null;
    final d = _dht;
    _dht = null;
    if (d != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList('nos_dht', d.exportarNos());
      } catch (_) {}
      d.fechar();
    }
  }

  // ------------------------------------------------ área de transferência
  /// Manda ao PC o texto copiado no celular, se mudou. `inicial`: logo ao conectar, só se foi
  /// copiado há pouco (não espalha algo copiado ontem). `forcar`: pedido pela pessoa no menu.
  Future<bool> sincronizarArea({bool inicial = false, bool forcar = false}) async {
    if (!recursosPc.contains('clip') || !controle || fase != Fase.conectado) return false;
    try {
      final carimbo = (await _nativo.invokeMethod<int>('carimboArea')) ?? -1;
      if (carimbo == 0) return false; // nada de texto copiado
      if (!forcar && carimbo > 0) {
        if (carimbo == _ultimoCarimbo) return false;
        _ultimoCarimbo = carimbo;
        if (inicial && DateTime.now().millisecondsSinceEpoch - carimbo > 5 * 60 * 1000) return false;
      }
      final d = await Clipboard.getData(Clipboard.kTextPlain);
      final t = d?.text;
      if (t == null || t.isEmpty || t.length > 1000000 || (t == _ultimoTexto && !forcar)) return false;
      _ultimoTexto = t;
      enviar({'t': 'clip', 's': t});
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _textoDoPc(String t) async {
    if (t.isEmpty || t == _ultimoTexto) return;
    _ultimoTexto = t;
    try {
      await Clipboard.setData(ClipboardData(text: t));
      _ultimoCarimbo = (await _nativo.invokeMethod<int>('carimboArea')) ?? 0;
    } catch (_) {}
    avisos.add(const Aviso('Texto copiado no computador'));
  }

  // ------------------------------------------------ som
  void alternarSom() {
    somLigado = somPreferido = !somLigado;
    _trilhaSom?.enabled = somLigado;
    enviar({'t': 'som', 'v': somLigado}); // o PC para de mandar (economiza dados)
    notifyListeners();
  }

  // ------------------------------------------------ conversa e arquivos
  static String _novoId() => hex(List.generate(6, (_) => Random.secure().nextInt(256)));

  Future<void> _abrirCanalArquivos(RTCDataChannel ch) async {
    final pasta = await _nativo.invokeMethod<String>('pastaTemporaria') ?? Directory.systemTemp.path;
    _arq = CanalArquivos(ch, pasta,
        avisar: (id, {estado, feito, motivo}) => conversa.atualizar(id, estado: estado, feito: feito, motivo: motivo),
        finalizar: (id, temp) async {
          final uri = _destinos.remove(id);
          if (uri == null) return false;
          final ok = await _nativo.invokeMethod<bool>('copiarPara', {'caminho': temp, 'uri': uri}) ?? false;
          if (ok) {
            conversa.atualizar(id, uri: uri);
            final m = conversa.porId(id);
            if (!conversa.aberta) avisos.add(Aviso('${m?.nome ?? 'Arquivo'} salvo', uri: uri));
          }
          return ok;
        });
  }

  void enviarTexto(String t) {
    t = t.trim();
    if (t.isEmpty || !temConversa || canal?.state != RTCDataChannelState.RTCDataChannelOpen) return;
    final id = _novoId();
    canal!.send(RTCDataChannelMessage(jsonEncode({'t': 'chat', 'id': id, 's': t})));
    conversa.adicionar(Mensagem(id: id, de: 'eu', tipo: 'texto', texto: t));
  }

  /// Escolhe arquivos no celular e oferece ao PC (cada um espera o aceite lá).
  Future<void> oferecerArquivos() async {
    if (!temConversa) return;
    final lista = await _nativo.invokeMethod<List<dynamic>>('escolher');
    if (lista == null) return;
    for (final a in lista) {
      final x = Map<String, dynamic>.from(a as Map);
      if (canal?.state != RTCDataChannelState.RTCDataChannelOpen) break;
      final id = _novoId();
      final m = Mensagem(
          id: id, de: 'eu', tipo: 'arquivo', nome: '${x['nome']}', tam: (x['tam'] as num).toInt(), estado: 'aguardando')
        ..caminho = '${x['caminho']}';
      conversa.adicionar(m);
      canal!.send(RTCDataChannelMessage(jsonEncode({'t': 'arq', 'id': id, 'nome': m.nome, 'tam': m.tam})));
    }
  }

  /// Aceita (escolhendo onde salvar) ou recusa um arquivo que o PC ofereceu.
  Future<void> responderArquivo(String id, bool aceitar) async {
    final m = conversa.porId(id);
    if (m == null || m.estado != 'oferta') return;
    void responder(bool ok) {
      if (canal?.state == RTCDataChannelState.RTCDataChannelOpen) {
        canal!.send(RTCDataChannelMessage(jsonEncode({'t': 'arq_resp', 'id': id, 'ok': ok})));
      }
    }
    if (!aceitar) {
      responder(false);
      conversa.atualizar(id, estado: 'recusado');
      return;
    }
    final r = await _nativo.invokeMethod<List<dynamic>>('criarDocumento', {'nome': m.nome});
    if (r == null) return; // desistiu de escolher: a oferta continua aberta
    if (m.estado != 'oferta' || _arq == null) {
      _nativo.invokeMethod('apagarDocumento', {'uri': '${r[0]}'});
      return;
    }
    _destinos[id] = '${r[0]}';
    _arq!.aceitar(id, m.tam);
    responder(true);
    conversa.atualizar(id, estado: 'aceito');
  }

  void cancelarArquivo(String id) {
    final m = conversa.porId(id);
    if (m == null) return;
    _arq?.cancelar(id);
    if (m.eu && canal?.state == RTCDataChannelState.RTCDataChannelOpen) {
      canal!.send(RTCDataChannelMessage(jsonEncode({'t': 'arq_resp', 'id': id, 'ok': false})));
    }
    final uri = _destinos.remove(id);
    if (uri != null) _nativo.invokeMethod('apagarDocumento', {'uri': uri});
    conversa.atualizar(id, estado: 'cancelado');
  }

  Future<void> abrirArquivo(String uri) async {
    try {
      final ok = await _nativo.invokeMethod<bool>('abrir', {'uri': uri});
      if (ok != true) avisos.add(const Aviso('Nenhum app deste celular abre esse tipo de arquivo'));
    } catch (_) {}
  }

  void enviar(Map<String, Object?> m) {
    if (!controle && !const {'ola', 'som', 'ping', 'chave'}.contains(m['t'])) return; // só visualização
    if (m['t'] == 'mover') return _mover(m);
    // o clique leva a posição junto: um movimento ainda guardado não pode sair depois dele
    if (m['t'] == 'botao') _movPendente = null;
    _mandar(m);
  }

  void _mandar(Map<String, Object?> m) {
    if (canal?.state == RTCDataChannelState.RTCDataChannelOpen) {
      canal!.send(RTCDataChannelMessage(jsonEncode(m)));
    }
  }

  // Telas de 120 Hz geram mais movimentos do que o PC mostra; em rede ruim eles enfileiram e o cursor
  // atrasa. No máximo um a cada 16 ms, e o último nunca se perde.
  Map<String, Object?>? _movPendente;
  Timer? _timerMover;
  void _mover(Map<String, Object?> m) {
    if (_timerMover != null) {
      _movPendente = m;
      return;
    }
    _mandar(m);
    _timerMover = Timer(const Duration(milliseconds: 16), () {
      _timerMover = null;
      final p = _movPendente;
      _movPendente = null;
      if (p != null && !_fechada) _mover(p);
    });
  }

  Future<void> fechar() async {
    if (_fechada) return;
    _fechada = true;
    conversa.conexaoEncerrada();
    for (final uri in _destinos.values) {
      _nativo.invokeMethod('apagarDocumento', {'uri': uri});
    }
    _destinos.clear();
    _timerStats?.cancel();
    _timerQueda?.cancel();
    _timerSaude?.cancel();
    _timerPing?.cancel();
    _timerMover?.cancel();
    await _limparSinal();
    try {
      await canal?.close();
      await pc?.close();
    } catch (_) {}
    _streamVideo = null;
    try {
      renderer.srcObject = null;
      await renderer.dispose();
    } catch (_) {} // fechada antes de a imagem ser criada
  }
}
