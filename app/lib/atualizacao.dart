// Atualização do app direto pelo Simba Remoto: lê atualizacao.json do último lançamento em
// github.com/renanjsilv/simba-remoto, baixa o APK mostrando o progresso e abre o instalador do Android
// (que só aceita um APK assinado com a mesma chave do instalado).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _lancamentos = 'https://github.com/renanjsilv/simba-remoto/releases/';
const _canal = MethodChannel('simba/atualizar');

class Atualizacao {
  final String versao;
  final String atual;
  final String apk;
  final int tamanho;
  final String notas;
  const Atualizacao(this.versao, this.atual, this.apk, this.tamanho, this.notas);
}

/// -1, 0 ou 1, comparando "1.10.2" com "1.11.0" número a número.
int compararVersoes(String a, String b) {
  List<int> partes(String v) =>
      v.split(RegExp(r'[.+-]')).take(3).map((p) => int.tryParse(p) ?? 0).toList()..addAll([0, 0, 0]);
  final x = partes(a), y = partes(b);
  for (var i = 0; i < 3; i++) {
    if (x[i] != y[i]) return x[i] < y[i] ? -1 : 1;
  }
  return 0;
}

/// O resumo publicado em cada lançamento; null se não há nada mais novo que [atual] para o Android.
Atualizacao? lerResumo(String corpo, String atual) {
  final r = jsonDecode(corpo) as Map;
  final apk = r['android'] as Map?;
  final versao = '${r['versao']}';
  if (apk == null || compararVersoes(versao, atual) <= 0) return null;
  final itens = ((r['novidades'] ?? []) as List).map((n) => '• $n').take(8).join('\n\n');
  return Atualizacao(
      versao, atual, '${_lancamentos}download/${apk['caminho']}', (apk['tamanho'] ?? 0) as int, itens);
}

/// Lê o resumo do último lançamento e devolve a versão nova (ou null se já está em dia / sem rede).
Future<Atualizacao?> procurarAtualizacao() async {
  final atual = await _canal.invokeMethod<String>('versao') ?? '0';
  final cliente = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await cliente.getUrl(Uri.parse('${_lancamentos}latest/download/atualizacao.json'));
    req.headers.set('User-Agent', 'SimbaRemoto-Android');
    final resp = await req.close().timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) return null;
    return lerResumo(await resp.transform(utf8.decoder).join(), atual);
  } catch (_) {
    return null;
  } finally {
    cliente.close(force: true);
  }
}

/// Pergunta ao abrir o app, no máximo uma vez por dia para a mesma versão.
Future<bool> deveAvisar(Atualizacao a) async {
  final p = await SharedPreferences.getInstance();
  final adiada = p.getString('atualizacao_adiada') ?? '';
  final quando = p.getInt('atualizacao_adiada_em') ?? 0;
  final dia = DateTime.now().millisecondsSinceEpoch - quando < const Duration(hours: 20).inMilliseconds;
  return !(adiada == a.versao && dia);
}

Future<void> adiar(Atualizacao a) async {
  final p = await SharedPreferences.getInstance();
  await p.setString('atualizacao_adiada', a.versao);
  await p.setInt('atualizacao_adiada_em', DateTime.now().millisecondsSinceEpoch);
}

/// Diálogo "Nova versão": Atualizar baixa e abre o instalador; Depois adia por um dia.
Future<void> oferecerAtualizacao(BuildContext context, Atualizacao a) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.system_update_outlined),
      title: const Text('Nova versão do Simba Remoto'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('A versão ${a.versao} está disponível (você tem a ${a.atual}).'),
        if (a.notas.isNotEmpty) ...[
          const SizedBox(height: 12),
          // o histórico pode ser longo: área com altura limitada e barra de rolagem
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.4),
            child: _NotasRolaveis(a.notas),
          ),
        ],
        if (a.tamanho > 0) ...[
          const SizedBox(height: 12),
          Text('Download de ${(a.tamanho / 1048576).toStringAsFixed(0)} MB.',
              style: const TextStyle(color: Colors.white54, fontSize: 12)),
        ],
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Depois')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Atualizar')),
      ],
    ),
  );
  if (!context.mounted) return;
  if (ok != true) {
    await adiar(a);
    return;
  }
  await instalarAtualizacao(context, a);
}

Future<void> instalarAtualizacao(BuildContext context, Atualizacao a) async {
  // Android 8+: precisa da permissão "instalar apps desconhecidos" para este app
  if (await _canal.invokeMethod<bool>('podeInstalar') != true) {
    if (!context.mounted) return;
    final abrir = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Permitir a atualização'),
        content: const Text('Na próxima tela, ative “Permitir desta fonte” para o Simba Remoto. '
            'Depois, volte aqui e toque em Atualizar de novo.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Abrir configurações')),
        ],
      ),
    );
    if (abrir == true) await _canal.invokeMethod('abrirPermissao');
    return;
  }
  if (!context.mounted) return;
  final progresso = ValueNotifier<double?>(null);
  final cancelar = Completer<void>();
  final dialogo = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: const Text('Baixando a atualização'),
      content: ValueListenableBuilder<double?>(
        valueListenable: progresso,
        builder: (_, v, _) => Column(mainAxisSize: MainAxisSize.min, children: [
          LinearProgressIndicator(value: v),
          const SizedBox(height: 10),
          Text(v == null ? 'Conectando…' : '${(v * 100).toStringAsFixed(0)}%',
              style: const TextStyle(color: Colors.white70)),
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (!cancelar.isCompleted) cancelar.complete();
            Navigator.pop(ctx);
          },
          child: const Text('Cancelar'),
        ),
      ],
    ),
  );
  String? erro;
  String? arquivo;
  try {
    arquivo = await _baixar(a, progresso, cancelar.future);
  } catch (e) {
    erro = '$e';
  }
  if (cancelar.isCompleted) return;          // a pessoa cancelou: o diálogo já fechou
  if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  await dialogo;
  if (!context.mounted) return;
  if (arquivo == null) {
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não deu para baixar a atualização. Confira a internet e tente de novo.')));
    debugPrint('atualização: $erro');
    return;
  }
  await _canal.invokeMethod('instalar', {'caminho': arquivo});
}

Future<String?> _baixar(Atualizacao a, ValueNotifier<double?> progresso, Future<void> cancelado) async {
  final pasta = await _canal.invokeMethod<String>('pasta');
  final destino = File('$pasta/Simba-Remoto-${a.versao}.apk');
  final cliente = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  var parar = false;
  unawaited(cancelado.then((_) {
    parar = true;
    cliente.close(force: true);
  }));
  try {
    final req = await cliente.getUrl(Uri.parse(a.apk));   // segue o redirecionamento do GitHub
    req.headers.set('User-Agent', 'SimbaRemoto-Android');
    final resp = await req.close();
    if (resp.statusCode != 200) throw HttpException('HTTP ${resp.statusCode}');
    final total = resp.contentLength > 0 ? resp.contentLength : a.tamanho;
    final saida = destino.openWrite();
    var recebido = 0;
    await for (final bloco in resp) {
      if (parar) break;
      saida.add(bloco);
      recebido += bloco.length;
      if (total > 0) progresso.value = recebido / total;
    }
    await saida.close();
    if (parar) return null;
    if (total > 0 && recebido != total) throw const HttpException('download incompleto');
    return destino.path;
  } finally {
    cliente.close(force: true);
  }
}

class _NotasRolaveis extends StatefulWidget {
  final String texto;
  const _NotasRolaveis(this.texto);
  @override
  State<_NotasRolaveis> createState() => _NotasRolaveisState();
}

class _NotasRolaveisState extends State<_NotasRolaveis> {
  final _rolagem = ScrollController();

  @override
  void dispose() {
    _rolagem.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scrollbar(
        controller: _rolagem,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _rolagem,
          padding: const EdgeInsets.only(right: 12),
          child: Text(widget.texto, style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.35)),
        ),
      );
}
