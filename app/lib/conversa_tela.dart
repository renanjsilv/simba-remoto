// Tela da conversa com o computador: mensagens e arquivos (aceitar escolhendo onde salvar).
import 'dart:async';

import 'package:flutter/material.dart';

import 'conexao.dart';
import 'conversa.dart';

String tamanhoLegivel(int n) {
  if (n < 1024) return '$n B';
  const u = ['KB', 'MB', 'GB'];
  var v = n / 1024;
  var i = 0;
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(1).replaceAll('.', ',')} ${u[i]}';
}

String _hora(DateTime h) => '${h.hour.toString().padLeft(2, '0')}:${h.minute.toString().padLeft(2, '0')}';

class ConversaTela extends StatefulWidget {
  /// A conexão muda quando cai e volta; a conversa continua a mesma.
  final Conexao Function() conexao;
  final String nomePc;
  const ConversaTela({super.key, required this.conexao, required this.nomePc});

  @override
  State<ConversaTela> createState() => _ConversaTelaState();
}

class _ConversaTelaState extends State<ConversaTela> {
  final _texto = TextEditingController();
  final _rolagem = ScrollController();
  late Conversa conversa;
  int _quantas = 0;
  Timer? _estado; // a conexão pode cair e voltar com a tela aberta

  @override
  void initState() {
    super.initState();
    conversa = widget.conexao().conversa;
    conversa.aberta = true;
    conversa.lida();
    conversa.addListener(_mudou);
    _estado = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _quantas = conversa.mensagens.length;
    WidgetsBinding.instance.addPostFrameCallback((_) => _irAoFim(animar: false));
  }

  @override
  void dispose() {
    conversa.removeListener(_mudou);
    conversa.aberta = false;
    _estado?.cancel();
    _texto.dispose();
    _rolagem.dispose();
    super.dispose();
  }

  void _mudou() {
    if (!mounted) return;
    conversa.lida();
    final novas = conversa.mensagens.length != _quantas;
    _quantas = conversa.mensagens.length;
    setState(() {});
    if (novas) WidgetsBinding.instance.addPostFrameCallback((_) => _irAoFim());
  }

  void _irAoFim({bool animar = true}) {
    if (!_rolagem.hasClients) return;
    final fim = _rolagem.position.maxScrollExtent;
    if (animar) {
      _rolagem.animateTo(fim, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    } else {
      _rolagem.jumpTo(fim);
    }
  }

  bool get _conectada {
    final c = widget.conexao();
    return c.fase == Fase.conectado && c.temConversa;
  }

  void _enviar() {
    final t = _texto.text.trim();
    if (t.isEmpty || !_conectada) return;
    widget.conexao().enviarTexto(t);
    _texto.clear();
  }

  @override
  Widget build(BuildContext context) {
    final conectada = _conectada;
    final ms = conversa.mensagens;
    return Scaffold(
      backgroundColor: const Color(0xFF16171A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF222428),
        titleSpacing: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.nomePc, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          Text(conectada ? 'conectado' : 'desconectado',
              style: TextStyle(fontSize: 12, color: conectada ? const Color(0xFF6FCF8F) : const Color(0xFFE0A84F))),
        ]),
      ),
      body: SafeArea(
        top: false,
        child: Column(children: [
          Expanded(
            child: ms.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(
                        'Mande mensagens e arquivos para o computador.\nCada arquivo só é salvo depois que a outra pessoa aceitar.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white54, fontSize: 14),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _rolagem,
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                    itemCount: ms.length,
                    itemBuilder: (_, i) => _bolha(ms[i], conectada),
                  ),
          ),
          Container(
            color: const Color(0xFF1E1F23),
            padding: const EdgeInsets.fromLTRB(4, 6, 8, 6),
            child: Row(children: [
              IconButton(
                tooltip: 'Enviar arquivo',
                onPressed: conectada ? () => widget.conexao().oferecerArquivos() : null,
                icon: const Icon(Icons.attach_file),
                color: Colors.white70,
              ),
              Expanded(
                child: TextField(
                  controller: _texto,
                  enabled: conectada,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _enviar(),
                  decoration: InputDecoration(
                    hintText: conectada ? 'Mensagem' : 'Desconectado',
                    filled: true,
                    fillColor: const Color(0xFF2A2C31),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                tooltip: 'Enviar',
                onPressed: conectada ? _enviar : null,
                icon: const Icon(Icons.send, size: 20),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _bolha(Mensagem m, bool conectada) {
    final cor = m.eu ? const Color(0xFF2E5E9E) : const Color(0xFF2A2C31);
    final larg = MediaQuery.of(context).size.width * 0.78;
    return Align(
      alignment: m.eu ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: larg),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        decoration: BoxDecoration(
          color: cor,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(14),
            topRight: const Radius.circular(14),
            bottomLeft: Radius.circular(m.eu ? 14 : 4),
            bottomRight: Radius.circular(m.eu ? 4 : 14),
          ),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          if (m.tipo == 'texto')
            SelectableText(m.texto, style: const TextStyle(color: Colors.white, fontSize: 15))
          else
            ..._arquivo(m, conectada),
          const SizedBox(height: 2),
          Text(_hora(m.hora), textAlign: TextAlign.right, style: const TextStyle(color: Colors.white54, fontSize: 10.5)),
        ]),
      ),
    );
  }

  List<Widget> _arquivo(Mensagem m, bool conectada) {
    final c = widget.conexao();
    final nomePc = widget.nomePc;
    String? estado;
    var erro = false;
    switch (m.estado) {
      case 'oferta':
        estado = m.eu ? null : 'Quer enviar este arquivo. Aceita?';
      case 'aguardando':
        estado = 'Aguardando aceitarem no computador…';
      case 'aceito':
        estado = 'Aceito, começando…';
      case 'enviando' || 'recebendo':
        estado = '${m.estado == 'enviando' ? 'Enviando' : 'Recebendo'} · ${tamanhoLegivel(m.feito)} de ${tamanhoLegivel(m.tam)}';
      case 'salvo':
        estado = 'Salvo no celular';
      case 'entregue':
        estado = 'Entregue em $nomePc';
      case 'recusado':
        estado = m.eu ? 'Recusado no computador' : 'Você recusou';
      case 'cancelado':
        estado = 'Cancelado';
      case 'erro':
        estado = m.motivo ?? 'Não foi possível transferir.';
        erro = true;
    }
    final botoes = <Widget>[];
    if (m.estado == 'oferta' && !m.eu && conectada) {
      botoes.addAll([
        TextButton(onPressed: () => c.responderArquivo(m.id, false), child: const Text('Recusar')),
        FilledButton(onPressed: () => c.responderArquivo(m.id, true), child: const Text('Salvar como…')),
      ]);
    } else if (const {'aguardando', 'aceito', 'enviando', 'recebendo'}.contains(m.estado) && conectada) {
      botoes.add(TextButton(onPressed: () => c.cancelarArquivo(m.id), child: const Text('Cancelar')));
    } else if (m.estado == 'salvo' && m.uri != null) {
      botoes.add(FilledButton.tonal(onPressed: () => c.abrirArquivo(m.uri!), child: const Text('Abrir')));
    }
    return [
      Row(children: [
        const Icon(Icons.insert_drive_file_outlined, color: Colors.white, size: 30),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.nome,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14.5)),
            Text(tamanhoLegivel(m.tam), style: const TextStyle(color: Colors.white60, fontSize: 12)),
          ]),
        ),
      ]),
      if (m.estado == 'enviando' || m.estado == 'recebendo')
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
                value: m.tam > 0 ? (m.feito / m.tam).clamp(0.0, 1.0) : null, minHeight: 4, backgroundColor: Colors.white12),
          ),
        ),
      if (estado != null)
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Text(estado,
              style: TextStyle(color: erro ? const Color(0xFFFF8A80) : Colors.white70, fontSize: 12.5)),
        ),
      if (botoes.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Wrap(alignment: WrapAlignment.end, spacing: 6, children: botoes),
        ),
    ];
  }
}
