import 'dart:convert';
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'arquivos_tela.dart';
import 'atualizacao.dart';
import 'conexao.dart';
import 'conversa.dart';
import 'conversa_tela.dart';
import 'perfil.dart';
import 'rede.dart';
import 'teclado_pc.dart';
import 'protocolo/sinal.dart';

const cinzaFundo = Color(0xFF16171A);
const cinzaCartao = Color(0xFF222428);
const cinzaClaro = Color(0xFFE8E8E6);
const destaque = Color(0xFFB8BCC4);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SimbaRemoto());
}

class SimbaRemoto extends StatelessWidget {
  const SimbaRemoto({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Simba Remoto',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: cinzaFundo,
        colorScheme: const ColorScheme.dark(
          primary: cinzaClaro,
          onPrimary: Colors.black,
          secondary: destaque,
          surface: cinzaCartao,
        ),
        cardTheme: const CardThemeData(color: cinzaCartao, elevation: 0, margin: EdgeInsets.zero),
        useMaterial3: true,
      ),
      home: const Casa(),
    );
  }
}

// ---------------------------------------------------------------- as duas abas
class Casa extends StatefulWidget {
  const Casa({super.key});
  @override
  State<Casa> createState() => _CasaState();
}

class _CasaState extends State<Casa> {
  int _aba = 0;
  final _rede = Rede();
  final _arquivos = GlobalKey<TelaArquivosState>();

  @override
  void initState() {
    super.initState();
    canalRede.setMethodCallHandler((c) async {
      if (c.method == 'chegou') await _chegou();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _chegou());
  }

  @override
  void dispose() {
    _rede.dispose();
    super.dispose();
  }

  /// Aberto pela notificação ou por "Compartilhar" em outro app.
  Future<void> _chegou() async {
    try {
      if (await canalRede.invokeMethod<String>('abaInicial') == 'arquivos' && mounted) setState(() => _aba = 1);
      final l = await canalRede.invokeListMethod<Map>('compartilhados');
      if (l == null || l.isEmpty || !mounted) return;
      setState(() => _aba = 1);
      await _arquivos.currentState?.compartilhar(l);
    } on MissingPluginException catch (_) {}
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: IndexedStack(index: _aba, children: [const Inicio(), TelaArquivos(key: _arquivos, rede: _rede)]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _aba,
          onDestinationSelected: (i) => setState(() => _aba = i),
          backgroundColor: const Color(0xFF1C1D21),
          indicatorColor: const Color(0xFF3A3D44),
          destinations: const [
            NavigationDestination(
                icon: Icon(Icons.desktop_windows_outlined),
                selectedIcon: Icon(Icons.desktop_windows_outlined, color: Colors.white),
                label: 'Acessar'),
            NavigationDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder, color: Colors.white), label: 'Arquivos'),
          ],
        ),
      );
}

// ---------------------------------------------------------------- início
class Inicio extends StatefulWidget {
  const Inicio({super.key});
  @override
  State<Inicio> createState() => _InicioState();
}

class _InicioState extends State<Inicio> {
  final _codigo = TextEditingController();
  final _descoberta = DescobertaLAN();
  List<Vizinho> _vizinhos = [];
  List<String> _recentes = [];
  String _nome = 'Celular';
  Uint8List? _foto;
  Set<String> _comSenha = {};
  Atualizacao? _atualizacao;

  @override
  void initState() {
    super.initState();
    _carregar();
    Future.delayed(const Duration(seconds: 2), _verificarAtualizacao);
    _descoberta.iniciar();
    _descoberta.vizinhos.listen((lista) {
      if (mounted) setState(() => _vizinhos = lista);
    });
  }

  @override
  void dispose() {
    _descoberta.fechar();
    _codigo.dispose();
    super.dispose();
  }

  Future<void> _carregar() async {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    setState(() {
      _recentes = p.getStringList('recentes') ?? [];
      _nome = p.getString('nome') ?? 'Celular';
      final f = p.getString('perfil_foto');
      _foto = f != null ? base64Decode(f) : null;
      for (final r in _recentes.take(3)) {
        Chaves.derivar(r.split('|').first).then((_) {}, onError: (_) {}); // adianta a conta pesada
      }
      _comSenha = p.getKeys().where((k) => k.startsWith('senha_')).map((k) => k.substring(6)).toSet();
    });
  }

  Future<void> _verificarAtualizacao() async {
    final a = await procurarAtualizacao();
    if (a == null || !mounted) return;
    setState(() => _atualizacao = a);
    // não interrompe quem já está conectando
    if (ModalRoute.of(context)?.isCurrent != true || !await deveAvisar(a) || !mounted) return;
    await oferecerAtualizacao(context, a);
  }

  Future<void> _opcoesRecente(String codigo) async {
    final escolha = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_comSenha.contains(codigo))
            ListTile(
              leading: const Icon(Icons.key_off_outlined),
              title: const Text('Esquecer senha salva'),
              onTap: () => Navigator.pop(ctx, 'senha'),
            ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Remover dos recentes'),
            onTap: () => Navigator.pop(ctx, 'remover'),
          ),
        ]),
      ),
    );
    final p = await SharedPreferences.getInstance();
    if (escolha == 'senha' || escolha == 'remover') await p.remove('senha_$codigo');
    if (escolha == 'remover') {
      await p.setStringList('recentes', _recentes.where((x) => x.split('|').first != codigo).toList());
    }
    await _carregar();
  }

  Future<void> _conectar(String codigo, {String? ipVizinho}) async {
    final d = codigo.replaceAll(RegExp(r'\D'), '');
    if (d.length != 9) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('O endereço tem 9 dígitos.')));
      return;
    }
    final ip = ipVizinho ?? _vizinhos.where((v) => v.codigo == d).firstOrNull?.ip;
    FocusScope.of(context).unfocus();
    final p = await SharedPreferences.getInstance();
    final r = [d, ..._recentes.where((x) => x.split('|').first != d)].take(8).toList();
    await p.setStringList('recentes', r);
    setState(() => _recentes = r);
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TelaRemota(codigo: d, nome: _nome, ipVizinho: ip)));
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([]);
    await _carregar();
  }

  Future<void> _editarPerfil() async {
    final c = TextEditingController(text: _nome == 'Celular' ? '' : _nome);
    var foto = _foto;
    final salvar = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Seu perfil'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('É assim que você aparece no pedido de acesso do computador.',
                style: TextStyle(color: Colors.white60, fontSize: 13)),
            const SizedBox(height: 18),
            InkWell(
              customBorder: const CircleBorder(),
              onTap: () async {
                final f = await Perfil.escolherFoto();
                if (f != null) set(() => foto = f);
              },
              child: Avatar(nome: c.text.isEmpty ? '?' : c.text, foto: foto, tamanho: 88),
            ),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              TextButton(
                onPressed: () async {
                  final f = await Perfil.escolherFoto();
                  if (f != null) set(() => foto = f);
                },
                child: Text(foto == null ? 'Escolher foto' : 'Trocar foto'),
              ),
              if (foto != null) TextButton(onPressed: () => set(() => foto = null), child: const Text('Remover')),
            ]),
            TextField(
              controller: c,
              autofocus: _nome == 'Celular',
              textCapitalization: TextCapitalization.words,
              onChanged: (_) => set(() {}),
              decoration: const InputDecoration(labelText: 'Seu nome', hintText: 'Ex.: Renan Souza'),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Salvar')),
          ],
        ),
      ),
    );
    if (salvar != true) return;
    final novo = c.text.trim();
    final p = await SharedPreferences.getInstance();
    if (novo.isNotEmpty) await p.setString('nome', novo);
    await Perfil.salvarFoto(foto);
    setState(() {
      if (novo.isNotEmpty) _nome = novo;
      _foto = foto;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          children: [
            Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.asset('assets/simba.png', width: 52, height: 52, filterQuality: FilterQuality.none),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Simba Remoto', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                  Text('Acesse seus computadores de qualquer lugar', style: TextStyle(color: Colors.white60)),
                ]),
              ),
              Tooltip(
                message: 'Seu perfil',
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _editarPerfil,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Avatar(nome: _nome, foto: _foto, tamanho: 40),
                  ),
                ),
              ),
            ]),
            if (_atualizacao != null) ...[
              const SizedBox(height: 20),
              Card(
                child: ListTile(
                  contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
                  leading: const Icon(Icons.system_update_outlined),
                  title: const Text('Atualização disponível', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('Versão ${_atualizacao!.versao}'),
                  trailing: FilledButton(
                    onPressed: () => instalarAtualizacao(context, _atualizacao!),
                    child: const Text('Atualizar'),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 28),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Text('Endereço do computador', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                  const SizedBox(height: 4),
                  const Text('Os 9 dígitos que aparecem no Simba Remoto do outro computador.',
                      style: TextStyle(color: Colors.white60, fontSize: 13)),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _codigo,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 30, letterSpacing: 3, fontFeatures: [FontFeature.tabularFigures()]),
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(9), _FormatoCodigo()],
                    decoration: InputDecoration(
                      hintText: '000 000 000',
                      hintStyle: const TextStyle(color: Colors.white24),
                      filled: true,
                      fillColor: Colors.black26,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                    onSubmitted: _conectar,
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                    onPressed: () => _conectar(_codigo.text),
                    icon: const Icon(Icons.desktop_windows_outlined),
                    label: const Text('Conectar', style: TextStyle(fontSize: 16)),
                  ),
                ]),
              ),
            ),
            if (_vizinhos.isNotEmpty) ...[
              const SizedBox(height: 26),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Row(children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(color: Color(0xFF2EC27E), shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  const Text('Nesta rede', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                ]),
              ),
              Card(
                child: Column(children: [
                  for (final v in _vizinhos)
                    ListTile(
                      leading: const Icon(Icons.network_ping, color: Color(0xFF2EC27E)),
                      title: Text(v.nome),
                      subtitle: Text('${formatarCodigo(v.codigo)} · ${v.so == 'windows' ? 'Windows' : 'Linux'}'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _conectar(v.codigo, ipVizinho: v.ip),
                    ),
                ]),
              ),
            ],
            () {
              final naRede = _vizinhos.map((v) => v.codigo).toSet();
              final filtrados = _recentes.where((r) => !naRede.contains(r.split('|').first)).toList();
              if (filtrados.isEmpty) return const SizedBox.shrink();
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const SizedBox(height: 26),
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 8),
                  child: Text('Recentes', style: TextStyle(color: Colors.white60, fontWeight: FontWeight.w600)),
                ),
                Card(
                  child: Column(children: [
                    for (final r in filtrados)
                      ListTile(
                        leading: const Icon(Icons.computer),
                        title: Text(r.split('|').length > 1 ? r.split('|')[1] : formatarCodigo(r)),
                        subtitle: r.split('|').length > 1 ? Text(formatarCodigo(r.split('|')[0])) : null,
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          if (_comSenha.contains(r.split('|')[0]))
                            const Padding(
                              padding: EdgeInsets.only(right: 4),
                              child: Icon(Icons.key, size: 18, color: Colors.white54),
                            ),
                          const Icon(Icons.chevron_right),
                        ]),
                        onTap: () => _conectar(r.split('|')[0]),
                        onLongPress: () => _opcoesRecente(r.split('|')[0]),
                      ),
                  ]),
                ),
              ]);
            }(),
            const SizedBox(height: 26),
            const _ComoFunciona(),
          ],
        ),
      ),
    );
  }
}

class _FormatoCodigo extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue a, TextEditingValue b) {
    final t = formatarCodigo(b.text);
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}

class _ComoFunciona extends StatelessWidget {
  const _ComoFunciona();
  @override
  Widget build(BuildContext context) {
    Widget item(IconData i, String t, String s) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 20, color: destaque),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(s, style: const TextStyle(color: Colors.white54, fontSize: 12.5)),
              ]),
            ),
          ]),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(children: [
          item(Icons.bolt_outlined, 'Conexão Instantânea',
              'Acesse e controle outros computadores com alta velocidade e baixa latência.'),
          item(Icons.devices_outlined, 'Multiplataforma',
              'Conecte com computadores Linux e Windows, e também pelo celular.'),
          item(Icons.lock_outline, 'Criptografia de ponta a ponta',
              'Sua transmissão de tela e comandos de mouse e teclado são totalmente protegidos.'),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- tela remota
/// Retângulo do vídeo (`w`x`h`) dentro de `area`, ajustado ao tamanho e com `zoom` centrado no
/// cursor (cx, cy em 0..1). Em cada eixo: se o vídeo ampliado ainda cabe, fica centrado; se passa,
/// segue o cursor sem mostrar borda. (Antes: clamp(area - vw, 0) com vw < area lançava erro — no
/// celular deitado o vídeo 16:9 é mais estreito que a tela e o zoom deixava tudo cinza.)
///
/// `preencherLargura`: com teclado aberto e o celular deitado sobra uma faixa larga e baixa; caber
/// inteiro deixaria o vídeo minúsculo. Ocupa a largura toda e mostra a faixa em volta do cursor.
Rect retanguloVideo(Size area, double w, double h, double zoom, double cx, double cy, {bool preencherLargura = false}) {
  if (area.width <= 0 || area.height <= 0 || w <= 0 || h <= 0) return Rect.zero;
  final s = (preencherLargura ? area.width / w : min(area.width / w, area.height / h)) * zoom;
  final vw = w * s, vh = h * s;
  double eixo(double tela, double video, double cursor) {
    if (video <= tela) return (tela - video) / 2;
    return (tela / 2 - cursor.clamp(0.0, 1.0) * video).clamp(tela - video, 0.0);
  }
  return Rect.fromLTWH(eixo(area.width, vw, cx), eixo(area.height, vh, cy), vw, vh);
}

class TelaRemota extends StatefulWidget {
  final String codigo;
  final String nome;
  final String? ipVizinho;
  const TelaRemota({super.key, required this.codigo, required this.nome, this.ipVizinho});
  @override
  State<TelaRemota> createState() => _TelaRemotaState();
}

class _TelaRemotaState extends State<TelaRemota> with WidgetsBindingObserver {
  late Conexao c;
  static const _segundoPlano = MethodChannel('simba/segundo_plano');
  bool _servico = false;
  bool _saindo = false;
  bool _jaConectou = false;
  bool _reconectando = false;
  bool _escondido = false;         // o app saiu da tela (não só perdeu o foco)
  bool _pendente = false;          // caiu com o app minimizado: reconecta ao voltar
  int _tentativas = 0;
  Timer? _timerReconexao;
  (String, Uint8List)? _ultimaFicha;
  AppLifecycleState _ciclo = AppLifecycleState.resumed;
  bool touchpad = true;
  bool barra = true;
  bool teclas = false;
  bool _tecladoGrande = false;
  double cx = 0.5, cy = 0.5;      // cursor (0..1)
  double zoom = 1, _zoomInicio = 1;
  Offset _foco = Offset.zero;
  int _dedos = 0;
  bool _arrastando = false;
  // 2 dedos: no começo do gesto decide se é rolagem ou zoom e fica nisso até soltar
  int _modo2 = 0;                  // 0 indefinido, 1 rolagem, 2 zoom
  Offset _desloc2 = Offset.zero;   // quanto o centro dos 2 dedos andou antes de decidir
  double _restoY = 0, _restoX = 0, _denteY = 0;
  Timer? _inercia;
  int _orientacao = 0;             // 0 automática, 1 deitada, 2 em pé
  final _teclado = FocusNode();
  final _texto = TextEditingController(text: _sentinela);
  static const _sentinela = '​​​​';
  final _mods = <String>{};
  final _senha = TextEditingController();
  bool _salvarSenha = true;
  bool _verSenha = false;
  bool _enviandoSenha = false;
  bool _verSenhaAceite = false;     // "Entrar com a senha" aberto enquanto espera o aceite

  Future<void> _entrarSenha() async {
    if (_senha.text.isEmpty || _enviandoSenha) return;
    setState(() => _enviandoSenha = true);
    FocusScope.of(context).unfocus();
    if (c.fase == Fase.aguardandoAceite) {
      // a conexão já está aberta esperando o aceite: refaz o pedido com a senha
      final chave = await chaveSenha(_senha.text, widget.codigo);
      if (_salvarSenha) {
        (await SharedPreferences.getInstance()).setString('senha_${widget.codigo}', hex(chave));
      }
      _senha.clear();
      _verSenhaAceite = false;
      final antiga = c;
      antiga.removeListener(_mudou);
      antiga.fechar();
      c = Conexao(widget.codigo, widget.nome, ipVizinho: widget.ipVizinho, chaveInicial: chave)..addListener(_mudou);
    _ouvirAvisos();
      c.iniciar();
      if (mounted) setState(() => _enviandoSenha = false);
      return;
    }
    await c.entrarComSenha(_senha.text, _salvarSenha);
    _senha.clear();
    if (mounted) setState(() => _enviandoSenha = false);
  }

  Widget _cartaoSenha() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Row(children: [
            Icon(Icons.key_outlined, size: 20),
            SizedBox(width: 8),
            Text('Acesso sem supervisão', style: TextStyle(fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 4),
          const Text('Digite a senha do computador para entrar sem ninguém precisar aceitar. '
              'Ou espere alguém aceitar lá.',
              style: TextStyle(color: Colors.white60, fontSize: 12.5)),
          const SizedBox(height: 12),
          TextField(
            controller: _senha,
            obscureText: !_verSenha,
            autofocus: true,
            enableSuggestions: false,
            autocorrect: false,
            onSubmitted: (_) => _entrarSenha(),
            decoration: InputDecoration(
              labelText: 'Senha',
              errorText: c.erroSenha,
              filled: true,
              fillColor: Colors.black26,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
              suffixIcon: IconButton(
                icon: Icon(_verSenha ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _verSenha = !_verSenha),
              ),
            ),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _salvarSenha,
            onChanged: (v) => setState(() => _salvarSenha = v ?? true),
            title: const Text('Salvar senha neste celular'),
            subtitle: const Text('Na próxima vez, você entra direto.', style: TextStyle(fontSize: 12)),
            controlAffinity: ListTileControlAffinity.leading,
          ),
          FilledButton.icon(
            onPressed: _enviandoSenha ? null : _entrarSenha,
            icon: _enviandoSenha
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.login),
            label: const Text('Entrar'),
          ),
        ]),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    c = Conexao(widget.codigo, widget.nome, ipVizinho: widget.ipVizinho)..addListener(_mudou);
    Conversa.de(widget.codigo).addListener(_mudouConversa);
    _ouvirAvisos();
    c.iniciar();
    _teclado.addListener(() {       // teclado do Android abriu/fechou: refaz o enquadramento do vídeo
      if (mounted) setState(() {});
    });
  }

  StreamSubscription<Aviso>? _avisos;
  void _ouvirAvisos() {
    _avisos?.cancel();
    _avisos = c.avisos.stream.listen((a) {
      if (!mounted) return;
      final conexao = c;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(a.texto, maxLines: 2, overflow: TextOverflow.ellipsis),
          duration: Duration(milliseconds: a.uri != null || a.conversa ? 5000 : 1800),
          action: a.conversa
              ? SnackBarAction(label: 'Ver', onPressed: _abrirConversa)
              : a.uri == null
                  ? null
                  : SnackBarAction(label: 'Abrir', onPressed: () => conexao.abrirArquivo(a.uri!)),
        ));
    });
  }

  void _abrirConversa() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ConversaTela(conexao: () => c, nomePc: c.nomePc ?? formatarCodigo(widget.codigo))));
  }

  void _mudouConversa() {
    if (mounted) setState(() {});
  }

  void _mudou() {
    if (c.fichaRecebida != null) _ultimaFicha = c.fichaRecebida;
    if (c.fase == Fase.conectado) {
      _jaConectou = true;
      _reconectando = false;
      if (c.temImagem) _tentativas = 0; // conectou mas sem imagem não conta como resolvido
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      if (c.nomePc != null) _salvarNomeRecente();
      _ligarServico();
    } else if ((c.fase == Fase.encerrado || c.fase == Fase.falhou) && _jaConectou && !_saindo && !c.encerradoPeloPc) {
      _agendarReconexao();
    }
    if (mounted) setState(() {});
  }

  // ------- segundo plano e reconexão
  Future<void> _ligarServico() async {
    if (_servico) return;
    _servico = true;
    try {
      await _segundoPlano.invokeMethod('iniciar', {'pc': c.nomePc ?? formatarCodigo(widget.codigo)});
    } catch (_) {}
  }

  Future<void> _desligarServico() async {
    if (!_servico) return;
    _servico = false;
    try {
      await _segundoPlano.invokeMethod('parar');
    } catch (_) {}
  }

  void _agendarReconexao() {
    if (_timerReconexao?.isActive ?? false) return;
    // "inactive" ainda está na tela (aviso do sistema por cima, cortina de notificações): reconecta já
    if (_ciclo != AppLifecycleState.resumed && _ciclo != AppLifecycleState.inactive) {
      _pendente = true;              // reconecta quando o app voltar para a frente
      return;
    }
    if (_tentativas >= 20) {
      _reconectando = false;
      return;
    }
    _reconectando = true;
    const esperas = [0, 300, 700, 1500, 3000, 5000];
    final espera = Duration(milliseconds: esperas[min(_tentativas, esperas.length - 1)]);
    _timerReconexao = Timer(espera, _reconectar);
  }

  void _reconectar() {
    if (_saindo || !mounted) return;
    _pendente = false;
    _tentativas++;
    final antiga = c;
    antiga.removeListener(_mudou);
    antiga.fechar();
    c = Conexao(widget.codigo, widget.nome, ipVizinho: widget.ipVizinho, ficha: _ultimaFicha)..addListener(_mudou);
    _ouvirAvisos();
    c.iniciar();
    setState(() => _reconectando = true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _ciclo = state;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) _escondido = true;
    if (state == AppLifecycleState.resumed && _escondido) {
      _escondido = false;
      c.voltou();
    }
    if (state == AppLifecycleState.resumed && c.fase == Fase.conectado) {
      // voltou de outro app: o texto copiado lá vai para o computador (o Android só deixa
      // ler a área de transferência com o app em primeiro plano e já focado)
      Future.delayed(const Duration(milliseconds: 500), () {
        if (mounted && _ciclo == AppLifecycleState.resumed) c.sincronizarArea();
      });
    }
    if (state == AppLifecycleState.resumed && _jaConectou && !_saindo) {
      if (_pendente || c.fase == Fase.encerrado || c.fase == Fase.falhou) {
        _tentativas = 0;
        _timerReconexao?.cancel();
        _reconectar();
      }
    }
  }

  bool _nomeSalvo = false;
  Future<void> _salvarNomeRecente() async {
    if (_nomeSalvo) return;
    _nomeSalvo = true;
    final p = await SharedPreferences.getInstance();
    final r = (p.getStringList('recentes') ?? [])
        .map((x) => x.split('|').first == widget.codigo ? '${widget.codigo}|${c.nomePc}' : x)
        .toList();
    await p.setStringList('recentes', r);
  }

  @override
  void dispose() {
    _saindo = true;
    _avisos?.cancel();
    Conversa.de(widget.codigo).removeListener(_mudouConversa);
    WidgetsBinding.instance.removeObserver(this);
    _timerReconexao?.cancel();
    _desligarServico();
    c.removeListener(_mudou);
    c.fechar();
    _teclado.dispose();
    super.dispose();
  }

  // ------- geometria: retângulo onde o vídeo aparece (com zoom centrado no cursor)
  Rect _retVideo(Size area) {
    final w = c.larguraTela > 0 ? c.larguraTela.toDouble() : (c.renderer.videoWidth > 0 ? c.renderer.videoWidth.toDouble() : 16);
    final h = c.alturaTela > 0 ? c.alturaTela.toDouble() : (c.renderer.videoHeight > 0 ? c.renderer.videoHeight.toDouble() : 9);
    final tecladoAberto = teclas || _teclado.hasFocus;
    final deitado = area.width > area.height * 1.6;
    return retanguloVideo(area, w.toDouble(), h.toDouble(), zoom, cx, cy,
        preencherLargura: tecladoAberto && deitado);
  }

  Offset _norm(Offset p, Rect r) =>
      Offset(((p.dx - r.left) / r.width).clamp(0, 1), ((p.dy - r.top) / r.height).clamp(0, 1));

  void _mover() => c.enviar({'t': 'mover', 'x': cx, 'y': cy});

  void _clique(String b) => c.enviar({'t': 'botao', 'b': b, 'acao': 'clique', 'x': cx, 'y': cy});

  // ------- gestos
  // rolagem: 1 "dente" da roda a cada 40 px de dedo, mas mandada em frações (alta resolução,
  // 120 por dente): a página anda junto com os dedos. PC antigo (sem "hy") usa só o "dy".
  static const _pxPorDente = 40.0;

  void _rolarPx(double dx, double dy) {
    _restoY += dy * 120 / _pxPorDente;
    _restoX -= dx * 120 / _pxPorDente;
    _denteY += dy / _pxPorDente;
    final hy = _restoY.truncate(), hx = _restoX.truncate();
    final dentes = _denteY.truncate();
    if (hy == 0 && hx == 0) return;
    _restoY -= hy;
    _restoX -= hx;
    _denteY -= dentes;
    c.enviar({'t': 'rolar', 'hy': hy, 'hx': hx, 'dy': dentes, 'dx': 0});
  }

  void _pararInercia() {
    _inercia?.cancel();
    _inercia = null;
  }

  void _inicioEscala(ScaleStartDetails d, Rect r) {
    _pararInercia();
    _dedos = d.pointerCount;
    _zoomInicio = zoom;
    _foco = d.localFocalPoint;
    _modo2 = 0;
    _desloc2 = Offset.zero;
    if (!touchpad && _dedos == 1) {
      final n = _norm(d.localFocalPoint, r);
      cx = n.dx;
      cy = n.dy;
      _mover();
    }
  }

  void _atualizarEscala(ScaleUpdateDetails d, Rect r) {
    if (d.pointerCount >= 2 && _dedos < 2) {
      // o 2º dedo chegou depois: recomeça a medir daqui
      _zoomInicio = zoom;
      _modo2 = 0;
      _desloc2 = Offset.zero;
    }
    _dedos = max(_dedos, d.pointerCount);
    if (d.pointerCount >= 2) {
      if (_modo2 == 0) {
        _desloc2 += d.focalPointDelta;
        if ((d.scale - 1).abs() > 0.15) {
          _modo2 = 2;
        } else if (_desloc2.distance > 12) {
          _modo2 = 1;
          _rolarPx(_desloc2.dx, _desloc2.dy);
        }
        return;
      }
      if (_modo2 == 2) {
        setState(() => zoom = (_zoomInicio * d.scale).clamp(1.0, 4.0));
      } else {
        _rolarPx(d.focalPointDelta.dx, d.focalPointDelta.dy);
      }
      return;
    }
    if (_dedos > 1) return;
    if (touchpad) {
      final sens = 1.6 / zoom;
      setState(() {
        cx = (cx + d.focalPointDelta.dx * sens / r.width * zoom).clamp(0, 1);
        cy = (cy + d.focalPointDelta.dy * sens / r.height * zoom).clamp(0, 1);
      });
      _mover();
    } else {
      if (!_arrastando && (d.localFocalPoint - _foco).distance > 12) {
        _arrastando = true;
        c.enviar({'t': 'botao', 'b': 'esq', 'acao': 'desce', 'x': cx, 'y': cy});
      }
      final n = _norm(d.localFocalPoint, r);
      setState(() {
        cx = n.dx;
        cy = n.dy;
      });
      _mover();
    }
  }

  void _fimEscala(ScaleEndDetails d) {
    if (_arrastando) {
      c.enviar({'t': 'botao', 'b': 'esq', 'acao': 'sobe', 'x': cx, 'y': cy});
      _arrastando = false;
    }
    // soltou rolando rápido: a página continua andando e vai freando (como no celular)
    var v = d.velocity.pixelsPerSecond;
    if (_modo2 == 1 && v.distance > 250) {
      _pararInercia();
      const passo = Duration(milliseconds: 16);
      _inercia = Timer.periodic(passo, (t) {
        v = v * 0.93;
        if (v.distance < 40 || c.fase != Fase.conectado) return _pararInercia();
        _rolarPx(v.dx * 0.016, v.dy * 0.016);
      });
    }
    _modo2 = 0;
    _dedos = 0;
  }

  // ------- girar a tela do celular: automática → deitada → em pé
  void _girar() {
    setState(() => _orientacao = (_orientacao + 1) % 3);
    SystemChrome.setPreferredOrientations(switch (_orientacao) {
      1 => [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
      2 => [DeviceOrientation.portraitUp],
      _ => <DeviceOrientation>[],
    });
    final nome = ['Rotação automática', 'Tela deitada', 'Tela em pé'][_orientacao];
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(nome), duration: const Duration(milliseconds: 1200)));
  }

  void _toque(TapUpDetails d, Rect r) {
    if (!touchpad) {
      final n = _norm(d.localPosition, r);
      setState(() {
        cx = n.dx;
        cy = n.dy;
      });
    }
    _clique('esq');
  }

  // ------- teclado
  void _textoMudou(String v) {
    if (v.length < _sentinela.length) {
      for (var i = 0; i < _sentinela.length - v.length; i++) {
        _tecla('Backspace');
      }
    } else {
      final novo = v.replaceAll('​', '');
      if (novo.isNotEmpty) {
        final partes = novo.split('\n');
        for (var i = 0; i < partes.length; i++) {
          if (partes[i].isNotEmpty) {
            if (_mods.isNotEmpty && partes[i].length == 1) {
              _tecla(partes[i].toLowerCase());
            } else {
              c.enviar({'t': 'texto', 's': partes[i]});
            }
          }
          if (i < partes.length - 1) _tecla('Enter');
        }
      }
    }
    _texto.value = const TextEditingValue(text: _sentinela, selection: TextSelection.collapsed(offset: 4));
  }

  void _tecla(String k) {
    c.enviar({'t': 'tecla', 'k': k, 'mods': _mods.toList()});
    if (_mods.isNotEmpty) setState(() => _mods.clear());
  }

  void _abrirTeclado() {
    // deitado, o teclado do Android ocupa quase a tela toda (o app não controla o tamanho dele):
    // abre o teclado compacto do próprio app; o do Android continua a um toque, no cabeçalho
    if (!_teclado.hasFocus && MediaQuery.of(context).orientation == Orientation.landscape) {
      setState(() {
        teclas = !teclas;
        _tecladoGrande = false;
      });
      return;
    }
    if (_teclado.hasFocus) {
      _teclado.unfocus();
      SystemChannels.textInput.invokeMethod('TextInput.hide');
    } else {
      if (teclas) setState(() => teclas = false);
      _teclado.requestFocus();
      SystemChannels.textInput.invokeMethod('TextInput.show');
    }
  }

  void _usarTecladoAndroid() {
    setState(() => teclas = false);
    _teclado.requestFocus();
    SystemChannels.textInput.invokeMethod('TextInput.show');
  }

  void _alternarTecladoPC() {
    if (!teclas && _teclado.hasFocus) {
      _teclado.unfocus();
      SystemChannels.textInput.invokeMethod('TextInput.hide');
    }
    setState(() => teclas = !teclas);
  }

  Future<void> _sair() async {
    _saindo = true;
    _pararInercia();
    if (_orientacao != 0) SystemChrome.setPreferredOrientations([]);
    _timerReconexao?.cancel();
    // sai da tela já; fechar som e vídeo pode levar segundos e segue sozinho
    c.removeListener(_mudou);
    if (mounted) Navigator.of(context).pop();
    _desligarServico();
    c.fechar();
  }

  @override
  Widget build(BuildContext context) {
    final conectado = c.fase == Fase.conectado;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (pop, _) {
        if (!pop) _sair();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: conectado ? _remoto() : _progresso(),
      ),
    );
  }

  Widget _progresso() {
    final falhou = !_reconectando && (c.fase == Fase.falhou || c.fase == Fase.recusado || c.fase == Fase.encerrado);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SizedBox(height: 20),
          Center(
            child: c.nomeDono != null || c.fotoDono != null
                ? Avatar(nome: c.nomeDono ?? c.nomePc ?? '?', foto: c.fotoDono, tamanho: 96)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Image.asset('assets/simba.png', width: 84, height: 84, filterQuality: FilterQuality.none),
                  ),
          ),
          const SizedBox(height: 18),
          Text(c.fase == Fase.aguardandoAceite && !_reconectando
                  ? 'Aguardando ${c.nomeDono ?? c.nomePc ?? 'o computador'} aceitar'
                  : (c.nomePc ?? formatarCodigo(widget.codigo)),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(
            _reconectando && c.fase != Fase.pedindoSenha && c.fase != Fase.recusado
                ? 'Reconectando…'
                : switch (c.fase) {
              Fase.preparando => 'Conectando…',
              Fase.procurando => 'Conectando…',
              Fase.aguardandoPc => c.usouSenhaSalva ? 'Acessando com senha…' : 'Aguardando aprovação no computador…',
              Fase.pedindoSenha => 'Aguardando aprovação — ou digite a senha',
              Fase.aguardandoAceite => c.nomeDono != null && c.nomePc != null
                  ? 'O pedido apareceu em ${c.nomePc}'
                  : 'O pedido apareceu na tela do computador',
              Fase.conectando => 'Iniciando transmissão segura…',
              Fase.conectado => 'Conectado',
              Fase.recusado => 'Conexão recusada',
              Fase.encerrado => c.encerradoPeloPc ? 'Desconectado pelo computador' : 'Conexão encerrada',
              Fase.falhou => 'Não foi possível conectar',
            },
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 15),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: const [
              Icon(Icons.lock_outline, size: 14, color: Colors.white38),
              SizedBox(width: 6),
              Text('Criptografia de ponta a ponta', style: TextStyle(color: Colors.white38, fontSize: 12)),
            ],
          ),
          if (c.fase == Fase.pedindoSenha) ...[
            const SizedBox(height: 18),
            _cartaoSenha(),
          ],
          if (c.fase == Fase.aguardandoAceite && c.senhaPossivel) ...[
            const SizedBox(height: 18),
            if (_verSenhaAceite)
              _cartaoSenha()
            else
              Center(
                child: TextButton.icon(
                  onPressed: () => setState(() => _verSenhaAceite = true),
                  icon: const Icon(Icons.key_outlined, size: 18),
                  label: const Text('Entrar com a senha'),
                ),
              ),
          ],
          const SizedBox(height: 24),
          if (!falhou) const LinearProgressIndicator(minHeight: 3),
          const SizedBox(height: 14),
          Expanded(
            child: Center(
              child: c.erro != null
                  ? Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0x33FF5252),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        c.erro!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFFFF8A80), fontSize: 14),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
          if (falhou && _jaConectou) ...[
            FilledButton.icon(
              onPressed: () {
                _tentativas = 0;
                _reconectar();
              },
              icon: const Icon(Icons.refresh),
              label: const Text('Reconectar'),
            ),
            const SizedBox(height: 8),
          ],
          FilledButton.tonal(onPressed: _sair, child: Text(falhou ? 'Voltar' : 'Cancelar')),
        ]),
      ),
    );
  }

  Widget _remoto() {
    return LayoutBuilder(builder: (context, cons) {
      final inferior = MediaQuery.of(context).padding.bottom;
      final deitado = cons.maxWidth > cons.maxHeight;
      // compacto por padrão: a tela do computador continua visível em cima (o botão no teclado aumenta)
      final altTeclado = !teclas
          ? 0.0
          : _tecladoGrande
              ? (cons.maxHeight * (deitado ? 0.6 : 0.42)).clamp(230.0, 380.0)
              : deitado
                  ? (cons.maxHeight * 0.44).clamp(150.0, 200.0) // 5 linhas: mais da metade fica para a tela
                  : (cons.maxHeight * 0.3).clamp(170.0, 250.0);
      final area = Size(cons.maxWidth, max(1.0, cons.maxHeight - (teclas ? altTeclado + inferior : 0)));
      final r = _retVideo(area);
      return Stack(children: [
        Positioned(
          left: 0,
          top: 0,
          width: area.width,
          height: area.height,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _toque(d, r),
            onLongPressStart: (d) {
              if (!touchpad) {
                final n = _norm(d.localPosition, r);
                cx = n.dx;
                cy = n.dy;
              }
              HapticFeedback.mediumImpact();
              _clique('dir');
            },
            onScaleStart: (d) => _inicioEscala(d, r),
            onScaleUpdate: (d) => _atualizarEscala(d, r),
            onScaleEnd: _fimEscala,
            child: Stack(children: [
              Positioned.fromRect(
                rect: r,
                child: RTCVideoView(c.renderer,
                    objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                    // medium: reduz com mipmaps (em pé) e amplia suave (deitada/zoom) — texto nítido
                    filterQuality: FilterQuality.medium),
              ),
              if (!c.temImagem)
                const Center(child: SizedBox(width: 34, height: 34, child: CircularProgressIndicator(strokeWidth: 3))),
              if (touchpad)
                Positioned(
                  left: r.left + cx * r.width - 9,
                  top: r.top + cy * r.height - 9,
                  child: IgnorePointer(
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white70, width: 2),
                        color: Colors.white10,
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        ),
        // campo invisível que recebe o teclado do Android
        Positioned(
          left: 0,
          top: 0,
          width: 1,
          height: 1,
          child: Opacity(
            opacity: 0,
            child: TextField(
              focusNode: _teclado,
              controller: _texto,
              // sem composição/autocorretor do teclado do Android (ele trocava e perdia letras)
              keyboardType: TextInputType.visiblePassword,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) {
                _tecla('Enter');
                _teclado.requestFocus();
              },
              maxLines: 1,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: _textoMudou,
            ),
          ),
        ),
        Positioned(
            top: 8,
            left: 4,
            right: 4,
            child: SafeArea(
                bottom: false, child: Center(child: FittedBox(fit: BoxFit.scaleDown, child: _barra())))),
        if (c.pausado || !c.controle)
          Positioned(
            top: barra ? 56 : 30,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  decoration: BoxDecoration(
                    color: c.pausado ? const Color(0xE65A4A1E) : const Color(0xCC202226),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    c.pausado
                        ? 'Controle pausado: o dono está usando o computador'
                        : 'Só visualização',
                    style: TextStyle(color: c.pausado ? const Color(0xFFF2E3B8) : Colors.white70, fontSize: 12.5),
                  ),
                ),
              ),
            ),
          ),
        if (c.conversa.transferindo != null)
          Positioned(
            top: barra ? ((c.pausado || !c.controle) ? 92 : 56) : 30,
            left: 0,
            right: 0,
            child: SafeArea(bottom: false, child: Center(child: _transferencia(c.conversa.transferindo!))),
          ),
        if (teclas)
          Positioned(
            bottom: inferior,
            left: 0,
            right: 0,
            child: TecladoPC(
              altura: altTeclado,
              tecla: (k, mods) => c.enviar({'t': 'tecla', 'k': k, 'mods': mods}),
              texto: (s) => c.enviar({'t': 'texto', 's': s}),
              clique: _clique,
              fechar: () => setState(() => teclas = false),
              grande: _tecladoGrande,
              compacto: deitado && !_tecladoGrande,
              tecladoAndroid: _usarTecladoAndroid,
              alternarTamanho: () => setState(() => _tecladoGrande = !_tecladoGrande),
            ),
          ),
      ]);
    });
  }

  Widget _botaoBarra(IconData i, String dica, VoidCallback f, {bool ativo = false}) => IconButton(
        tooltip: dica,
        onPressed: f,
        icon: Icon(i, size: 22),
        style: IconButton.styleFrom(
          backgroundColor: ativo ? Colors.white24 : Colors.transparent,
          foregroundColor: Colors.white,
        ),
      );

  Widget _barra() {
    if (!barra) {
      return GestureDetector(
        onTap: () => setState(() => barra = true),
        child: Container(
          width: 56,
          height: 18,
          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(9)),
          child: const Icon(Icons.expand_more, size: 16, color: Colors.white70),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: const Color(0xDD202226), borderRadius: BorderRadius.circular(16)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        _botaoBarra(Icons.close, 'Desconectar', _sair),
        _botaoBarra(Icons.keyboard_outlined, 'Teclado', _abrirTeclado),
        _botaoBarra(Icons.keyboard_command_key, 'Teclado de PC (Ctrl, Alt, F1…F12, atalhos)', _alternarTecladoPC, ativo: teclas),
        _botaoBarra(touchpad ? Icons.mouse_outlined : Icons.touch_app_outlined,
            touchpad ? 'Modo touchpad (toque para mudar)' : 'Modo toque direto (toque para mudar)',
            () => setState(() => touchpad = !touchpad)),
        if (c.temSom)
          _botaoBarra(c.somLigado ? Icons.volume_up_outlined : Icons.volume_off_outlined,
              c.somLigado ? 'Som do computador: ligado' : 'Som do computador: desligado', c.alternarSom),
        if (c.temConversa) _botaoConversa(),
        _menuMais(),
        _botaoBarra(Icons.expand_less, 'Esconder', () => setState(() => barra = false)),
      ]),
    );
  }

  Widget _botaoConversa() {
    final n = c.conversa.naoLidas;
    return Badge(
      isLabelVisible: n > 0,
      label: Text('$n'),
      offset: const Offset(-4, 4),
      child: _botaoBarra(Icons.chat_bubble_outline, 'Conversa: mensagens e arquivos', _abrirConversa),
    );
  }

  /// O que se usa menos fica no "⋮": a barra cabe em celular estreito, em pé.
  Widget _menuMais() {
    Widget item(IconData i, String t) => Row(children: [Icon(i, size: 20), const SizedBox(width: 12), Text(t)]);
    return PopupMenuButton<String>(
      tooltip: 'Mais opções',
      icon: const Icon(Icons.more_vert, size: 22, color: Colors.white),
      color: const Color(0xFF2A2C31),
      onSelected: (v) {
        switch (v) {
          case 'arquivo':
            c.oferecerArquivos().then((_) => _abrirConversa());
          case 'texto':
            c.sincronizarArea(forcar: true).then((ok) {
              if (!mounted) return;
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(
                    content: Text(ok ? 'Texto enviado: é só colar no computador (Ctrl+V)' : 'Nada de texto copiado no celular'),
                    duration: const Duration(milliseconds: 1800)));
            });
          case 'zoom':
            setState(() => zoom = 1);
          case 'girar':
            _girar();
          case 'info':
            _info();
        }
      },
      itemBuilder: (_) => [
        if (c.temConversa)
          PopupMenuItem(value: 'arquivo', child: item(Icons.upload_file, 'Enviar arquivo ao computador')),
        if (c.recursosPc.contains('clip') && c.controle)
          PopupMenuItem(value: 'texto', child: item(Icons.content_paste_go, 'Enviar texto copiado')),
        PopupMenuItem(value: 'zoom', child: item(Icons.zoom_out_map, 'Tamanho original')),
        PopupMenuItem(
            value: 'girar',
            child: item(
                switch (_orientacao) { 1 => Icons.stay_current_landscape, 2 => Icons.stay_current_portrait, _ => Icons.screen_rotation },
                ['Girar: automático', 'Girar: deitada', 'Girar: em pé'][_orientacao])),
        PopupMenuItem(value: 'info', child: item(Icons.info_outline, 'Informações')),
      ],
    );
  }

  Widget _transferencia(Mensagem t) {
    final frac = t.tam > 0 ? (t.feito / t.tam).clamp(0.0, 1.0) : null;
    return Container(
      width: 260,
      padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
      decoration: BoxDecoration(color: const Color(0xE6202226), borderRadius: BorderRadius.circular(14)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${t.estado == 'enviando' ? 'Enviando' : 'Recebendo'} ${t.nome}',
            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12.5)),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(value: frac, minHeight: 4, backgroundColor: Colors.white12),
        ),
      ]),
    );
  }

  void _info() {
    showModalBottomSheet(
      context: context,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(c.nomePc ?? 'Computador Remoto', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          Text('Código ${formatarCodigo(widget.codigo)}', style: const TextStyle(color: Colors.white60)),
          const SizedBox(height: 12),
          const Text('Segurança: Criptografia de ponta a ponta'),
          if (c.nomeDono != null) Text('Dono: ${c.nomeDono}'),
          if (!c.controle) const Text('Só visualização (o dono não liberou mouse e teclado)'),
          if (c.larguraTela > 0) Text('Tela: ${c.larguraTela}x${c.alturaTela}'),
          const SizedBox(height: 12),
          const Text(
              'Touchpad: arraste para mover, toque = clique, segure = botão direito.\n'
              '2 dedos: arraste para rolar (solte rápido e a página continua andando); afaste/aproxime = zoom.\n'
              'Teclado de PC: toque em Ctrl/Alt/Shift/Super uma vez = próxima tecla; duas vezes = travado.\n'
              'Toque direto: toque onde quer clicar, arraste para arrastar.',
              style: TextStyle(color: Colors.white54, fontSize: 12.5)),
        ]),
      ),
    );
  }

}


/// Foto redonda da pessoa, ou as iniciais num círculo colorido.
class Avatar extends StatelessWidget {
  final String nome;
  final Uint8List? foto;
  final double tamanho;
  const Avatar({super.key, required this.nome, this.foto, this.tamanho = 48});

  static const _cores = [
    Color(0xFFE2574C), Color(0xFF3D7BD9), Color(0xFF2F9E57), Color(0xFFA45CD6), Color(0xFFD98A2B), Color(0xFF2B9CA8),
  ];

  @override
  Widget build(BuildContext context) {
    if (foto != null) {
      return ClipOval(
        child: Image.memory(foto!, width: tamanho, height: tamanho, fit: BoxFit.cover, gaplessPlayback: true,
            errorBuilder: (_, _, _) => _iniciais()),
      );
    }
    return _iniciais();
  }

  Widget _iniciais() => Container(
        width: tamanho,
        height: tamanho,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: _cores[nome.codeUnits.fold(0, (a, b) => a + b) % _cores.length], shape: BoxShape.circle),
        child: Text(iniciais(nome),
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: tamanho * 0.36)),
      );
}
