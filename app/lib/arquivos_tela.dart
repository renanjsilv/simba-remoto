// Aba Arquivos: os aparelhos da rede, o que este celular mostra a eles e o "Compartilhar › Simba Remoto".
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'rede.dart';

const _verde = Color(0xFF2EC27E);
const _nomesSo = {'simba': 'Simba OS', 'windows': 'Windows', 'linux': 'Linux', 'android': 'Android'};
const _arquivos = MethodChannel('simba/arquivos');

IconData iconeSo(String so) => so == 'android' ? Icons.smartphone : (so == 'windows' ? Icons.desktop_windows_outlined : Icons.computer);

String tamanho(int n) {
  var v = n.toDouble();
  for (final u in ['B', 'KB', 'MB', 'GB']) {
    if (v < 1024 || u == 'GB') return '${v.toStringAsFixed(u == 'B' ? 0 : 1).replaceAll('.', ',')} $u';
    v /= 1024;
  }
  return '';
}

String _maiuscula(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

void _dizer(BuildContext c, String s) => ScaffoldMessenger.of(c)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(s)));

/// Garante a permissão (mostra a espera, com Cancelar). true se entrou.
Future<bool> garantirAcesso(BuildContext context, Rede rede, Aparelho a) async {
  if (rede.liberado(a.id)) return true;
  final nav = Navigator.of(context);
  var aberta = true;
  String? erro;
  final espera = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      icon: Icon(iconeSo(a.so), size: 40),
      title: Text('Esperando a permissão de ${a.nome}', textAlign: TextAlign.center),
      content: const Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Apareceu um pedido na tela dele. Assim que alguém tocar em Permitir, os arquivos abrem aqui.',
            textAlign: TextAlign.center, style: TextStyle(color: Colors.white60)),
        SizedBox(height: 20),
        LinearProgressIndicator(),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar'))],
    ),
  ).then((_) => aberta = false);
  try {
    await rede.pedir(a);
  } on FalhaRede catch (e) {
    erro = e.motivo;
  } catch (_) {
    erro = 'não deu certo';
  }
  final cancelou = !aberta;
  if (aberta) nav.pop();
  await espera;
  if (erro != null && !cancelou && context.mounted) _dizer(context, '${a.nome}: $erro');
  return erro == null && !cancelou;
}

/// Uma transferência com andamento e Cancelar. `fn` recebe (andamento, parou).
Future<bool> comAndamento(
    BuildContext context, String titulo, Future<void> Function(void Function(int, int), bool Function()) fn) async {
  final nav = Navigator.of(context);
  final prog = ValueNotifier<(int, int)>((0, 0));
  var aberta = true;
  final dialogo = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(titulo, style: const TextStyle(fontSize: 18)),
        content: ValueListenableBuilder(
          valueListenable: prog,
          builder: (_, p, _) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            LinearProgressIndicator(value: p.$2 > 0 ? p.$1 / p.$2 : null),
            const SizedBox(height: 10),
            Text(p.$2 > 0 ? '${tamanho(p.$1)} de ${tamanho(p.$2)}' : 'Preparando…', style: const TextStyle(color: Colors.white60)),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar'))],
      ),
    ),
  ).then((_) => aberta = false);
  String? erro;
  var ultimo = DateTime(0);
  try {
    await fn((n, t) {
      final agora = DateTime.now();
      if (aberta && (n >= t || agora.difference(ultimo).inMilliseconds > 100)) {
        ultimo = agora;
        prog.value = (n, t);
      }
    }, () => !aberta);
  } on FalhaRede catch (e) {
    erro = e.motivo;
  } catch (_) {
    erro = 'não deu certo';
  }
  final cancelou = !aberta;
  if (aberta) nav.pop();
  await dialogo;
  if (erro != null && context.mounted) _dizer(context, cancelou ? 'Cancelado' : _maiuscula(erro));
  return erro == null;
}

/// lista = [{caminho, nome, tam}] (cópias no cache, apagadas no fim)
Future<void> enviarVarios(BuildContext context, Rede rede, Aparelho a, List<Map> lista, String destino) async {
  final total = lista.fold<int>(0, (s, f) => s + (f['tam'] as num).toInt());
  final ok = await comAndamento(context, 'Enviando para ${a.nome}', (andamento, parou) async {
    var antes = 0;
    for (final (i, f) in lista.indexed) {
      await rede.enviar(a, File(f['caminho']), f['nome'], destino, lista.length - i - 1, (n, _) => andamento(antes + n, total), parou);
      antes += (f['tam'] as num).toInt();
    }
  });
  for (final f in lista) {
    File(f['caminho']).delete().catchError((Object _) => File(f['caminho']));
  }
  if (ok && context.mounted) {
    _dizer(context, lista.length == 1 ? 'Enviado para ${a.nome}' : '${lista.length} arquivos enviados para ${a.nome}');
  }
}

// ---------------------------------------------------------------- a aba
class TelaArquivos extends StatefulWidget {
  final Rede rede;
  const TelaArquivos({super.key, required this.rede});
  @override
  State<TelaArquivos> createState() => TelaArquivosState();
}

class TelaArquivosState extends State<TelaArquivos> with WidgetsBindingObserver {
  Map? _e; // estado do lado nativo
  bool _ligarAoVoltar = false;
  Rede get rede => widget.rede;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _iniciar();
  }

  Future<void> _iniciar() async {
    await _ler();
    await rede.iniciar(id: _e?['id']);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      rede.iniciar();
      _ler().then((_) {
        if (_ligarAoVoltar && _e?['acesso'] == true) _ligar(true); // voltou da tela de permissão do Android
        _ligarAoVoltar = false;
      });
    } else if (s == AppLifecycleState.paused) {
      rede.pausar();
    }
  }

  Future<void> _ler() async {
    try {
      final e = await canalRede.invokeMethod<Map>('estado');
      if (mounted) setState(() => _e = e);
    } catch (_) {}
  }

  Future<void> _ligar(bool v) async {
    if (v && _e?['acesso'] != true) {
      final ir = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Acesso aos arquivos'),
          content: const Text('Para mostrar as pastas do celular aos seus aparelhos, o Android pede uma permissão, uma vez só.\n\n'
              'Só quem você permitir vê os arquivos, e só as pastas que você escolher.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Agora não')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continuar')),
          ],
        ),
      );
      if (ir != true) return;
      _ligarAoVoltar = true;
      await canalRede.invokeMethod('pedirAcesso');
      return;
    }
    await canalRede.invokeMethod('ligar', {'v': v});
    await _ler();
  }

  Future<void> abrir(Aparelho a) async {
    if (!a.perto) return _dizer(context, '${a.nome} não está na rede agora');
    if (!await garantirAcesso(context, rede, a) || !mounted) return;
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => TelaPasta(rede: rede, aparelho: a, caminho: '/')));
  }

  /// Veio de "Compartilhar" em outro app.
  Future<void> compartilhar(List<Map> lista) async {
    final total = lista.fold<int>(0, (s, f) => s + (f['tam'] as num).toInt());
    final a = await showModalBottomSheet<Aparelho>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListenableBuilder(
          listenable: rede,
          builder: (ctx, _) {
            final perto = rede.aparelhos.where((a) => a.perto && (!rede.liberado(a.id) || rede.podeGravar(a.id))).toList();
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.asset('assets/simba.png', width: 38, height: 38)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Enviar com o Simba Remoto', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                      Text('${lista.length == 1 ? lista.first['nome'] : '${lista.length} arquivos'} · ${tamanho(total)}',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60, fontSize: 13)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 22),
                const Text('Aparelhos nesta rede', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 14),
                if (perto.isEmpty)
                  const Row(children: [
                    SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                    SizedBox(width: 14),
                    Expanded(child: Text('Procurando… Abra o Simba Remoto no outro aparelho.', style: TextStyle(color: Colors.white60))),
                  ])
                else
                  Wrap(spacing: 14, runSpacing: 14, children: [
                    for (final a in perto)
                      InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => Navigator.pop(ctx, a),
                        child: SizedBox(
                          width: 92,
                          child: Column(children: [
                            CircleAvatar(radius: 29, backgroundColor: const Color(0xFF34373E), child: Icon(iconeSo(a.so), size: 27, color: Colors.white)),
                            const SizedBox(height: 8),
                            Text(a.nome, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                          ]),
                        ),
                      ),
                  ]),
                const SizedBox(height: 22),
                const Text('Chega na pasta Downloads › Simba Remoto do outro aparelho.', style: TextStyle(color: Colors.white54, fontSize: 13)),
              ]),
            );
          },
        ),
      ),
    );
    if (a == null || !mounted || !await garantirAcesso(context, rede, a) || !mounted) return;
    await enviarVarios(context, rede, a, lista, '~');
  }

  Future<void> _escolherPastas() async {
    final sel = {...(_e?['pastas'] as List? ?? []).cast<String>()};
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const ListTile(
              title: Text('O que os outros podem ver', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
              subtitle: Text('Só quem você permitir. Ninguém apaga nem altera nada.'),
            ),
            for (final n in (_e?['todas'] as List? ?? []).cast<String>())
              CheckboxListTile(
                value: sel.contains(n),
                title: Text(n),
                subtitle: n == 'Armazenamento interno' ? const Text('Todas as pastas do celular') : null,
                onChanged: (v) {
                  set(() => v == true ? sel.add(n) : sel.remove(n));
                  canalRede.invokeMethod('pastas', {'v': sel.toList()});
                },
              ),
          ]),
        ),
      ),
    );
    await _ler();
  }

  Future<void> _gerenciar() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final l = (_e?['liberados'] as List? ?? []).cast<Map>();
          return SafeArea(
            child: ListView(shrinkWrap: true, children: [
              ListTile(
                title: const Text('Aparelhos liberados', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
                subtitle: Text(l.isEmpty ? 'Nenhum. Marque “Nunca mais perguntar” ao permitir um aparelho.' : 'Entram neste celular sem perguntar.'),
              ),
              for (final a in l)
                ListTile(
                  leading: Icon(iconeSo(a['so'])),
                  title: Text(a['nome']),
                  subtitle: Text('${_nomesSo[a['so']] ?? 'Aparelho'} · ${a['gravar'] == true ? 'vê e envia arquivos' : 'só vê e copia'}'),
                  trailing: TextButton(
                    onPressed: () async {
                      await canalRede.invokeMethod('tirar', {'id': a['id']});
                      await _ler();
                      if (ctx.mounted) set(() {});
                    },
                    child: const Text('Tirar'),
                  ),
                ),
            ]),
          );
        },
      ),
    );
  }

  Widget _titulo(String t) => Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8, top: 26),
      child: Text(t, style: const TextStyle(fontWeight: FontWeight.w600)));

  @override
  Widget build(BuildContext context) {
    final e = _e;
    final n = (e?['liberados'] as List?)?.length ?? 0;
    final pastas = (e?['pastas'] as List?)?.cast<String>() ?? [];
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => Future.wait([rede.procurar(), Future<void>.delayed(const Duration(milliseconds: 900))]),
          child: ListenableBuilder(
            listenable: rede,
            builder: (context, _) {
              final aps = rede.aparelhos;
              return ListView(padding: const EdgeInsets.fromLTRB(20, 24, 20, 24), children: [
                Row(children: [
                  ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.asset('assets/simba.png', width: 52, height: 52, filterQuality: FilterQuality.none)),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Arquivos', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                      Text('Todos os seus aparelhos em um lugar', style: TextStyle(color: Colors.white60)),
                    ]),
                  ),
                ]),
                _titulo('Aparelhos nesta rede'),
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: aps.isEmpty
                      ? const ListTile(
                          leading: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                          title: Text('Procurando…'),
                          subtitle: Text('Abra o Simba Remoto no outro aparelho, na mesma rede Wi-Fi.'))
                      : Column(children: [
                          for (final (i, a) in aps.indexed) ...[
                            if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16, color: Colors.white10),
                            ListTile(
                              enabled: a.perto,
                              leading: Icon(iconeSo(a.so)),
                              title: Text(a.nome),
                              subtitle: Row(children: [
                                Container(
                                    width: 8,
                                    height: 8,
                                    margin: const EdgeInsets.only(right: 6),
                                    decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: !a.perto ? Colors.white30 : rede.liberado(a.id) ? _verde : const Color(0xFFE0A030))),
                                Flexible(
                                  child: Text(
                                      '${_nomesSo[a.so] ?? 'Aparelho'} · ${!a.perto ? 'fora da rede' : rede.liberado(a.id) ? 'acesso liberado' : 'pede permissão'}',
                                      overflow: TextOverflow.ellipsis),
                                ),
                              ]),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => abrir(a),
                              onLongPress: rede.liberado(a.id)
                                  ? () async {
                                      await rede.esquecer(a.id);
                                      if (context.mounted) _dizer(context, '${a.nome} vai pedir permissão de novo');
                                    }
                                  : null,
                            ),
                          ],
                        ]),
                ),
                _titulo('Este celular'),
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(children: [
                    SwitchListTile(
                      secondary: const Icon(Icons.wifi_tethering),
                      title: const Text('Aparecer para os outros'),
                      subtitle: const Text('Eles pedem permissão para entrar'),
                      value: e?['ligado'] == true,
                      activeTrackColor: const Color(0xFF2F9E57),
                      activeThumbColor: Colors.white,
                      onChanged: e == null ? null : _ligar,
                    ),
                    if (e?['ligado'] == true && e?['acesso'] != true)
                      ListTile(
                        leading: const Icon(Icons.warning_amber, color: Color(0xFFE0A030)),
                        title: const Text('Falta a permissão do Android'),
                        subtitle: const Text('Toque para liberar o acesso aos arquivos'),
                        onTap: () => canalRede.invokeMethod('pedirAcesso'),
                      ),
                    ListTile(
                      leading: const Icon(Icons.folder_outlined),
                      title: const Text('O que os outros podem ver'),
                      subtitle: Text(pastas.isEmpty ? 'Nada' : pastas.join(', ')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _escolherPastas,
                    ),
                    ListTile(
                      leading: const Icon(Icons.verified_user_outlined),
                      title: const Text('Aparelhos liberados'),
                      subtitle: Text(n == 0 ? 'Nenhum entra sem perguntar' : n == 1 ? '1 entra sem perguntar' : '$n entram sem perguntar'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await _ler();
                        await _gerenciar();
                      },
                    ),
                  ]),
                ),
              ]);
            },
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- dentro de um aparelho
class TelaPasta extends StatefulWidget {
  final Rede rede;
  final Aparelho aparelho;
  final String caminho;
  const TelaPasta({super.key, required this.rede, required this.aparelho, required this.caminho});
  @override
  State<TelaPasta> createState() => _TelaPastaState();
}

class _TelaPastaState extends State<TelaPasta> {
  List<Item>? _itens;
  String? _erro;
  bool _buscando = false;
  String _filtro = '';
  Aparelho get a => widget.aparelho;
  bool get raiz => widget.caminho == '/';

  @override
  void initState() {
    super.initState();
    _ler();
  }

  Future<void> _ler() async {
    try {
      final l = await widget.rede.listar(a, widget.caminho);
      if (mounted) {
        setState(() {
          _itens = l;
          _erro = null;
        });
      }
    } on FalhaRede catch (e) {
      if (mounted) setState(() => _erro = _maiuscula(e.motivo));
    } catch (_) {
      if (mounted) setState(() => _erro = 'Não deu certo');
    }
  }

  String _de(Item i) => raiz ? '/${i.nome}' : '${widget.caminho}/${i.nome}';

  static (IconData, Color) _icone(Item i) {
    if (i.pasta) return (Icons.folder, const Color(0xFFB8BCC4));
    final ext = i.nome.split('.').last.toLowerCase();
    if (const {'jpg', 'jpeg', 'png', 'webp', 'gif', 'heic', 'avif', 'bmp', 'svg'}.contains(ext)) return (Icons.image_outlined, const Color(0xFF7FB2EF));
    if (const {'mp4', 'mkv', 'webm', 'mov', 'avi', '3gp'}.contains(ext)) return (Icons.movie_outlined, const Color(0xFFB79BE8));
    if (const {'mp3', 'ogg', 'opus', 'flac', 'wav', 'm4a'}.contains(ext)) return (Icons.music_note_outlined, const Color(0xFF6FCF8F));
    if (ext == 'pdf') return (Icons.picture_as_pdf_outlined, const Color(0xFFE57373));
    if (const {'zip', 'rar', '7z', 'gz', 'xz', 'zst', 'tar'}.contains(ext)) return (Icons.folder_zip_outlined, const Color(0xFFE0A84F));
    return (Icons.description_outlined, const Color(0xFFB8BCC4));
  }

  Future<void> _tocar(Item i) async {
    if (i.pasta) {
      await Navigator.push(
          context, MaterialPageRoute<void>(builder: (_) => TelaPasta(rede: widget.rede, aparelho: a, caminho: _de(i))));
    } else {
      await _baixar(i, abrir: true);
    }
  }

  Future<void> _baixar(Item i, {required bool abrir}) async {
    File? f;
    final ok = await comAndamento(context, abrir ? 'Abrindo ${i.nome}' : 'Copiando ${i.nome}', (andamento, parou) async {
      final cache = Directory((await canalRede.invokeMethod<String>('pastaBaixados'))!);
      // só o último aberto fica no cache
      if (await cache.exists()) await cache.delete(recursive: true);
      f = await widget.rede.baixar(a, _de(i), cache, andamento, parou);
    });
    if (!ok || !mounted) return;
    if (abrir) {
      String? aviso;
      try {
        if (await canalRede.invokeMethod<bool>('abrirArquivo', {'caminho': f!.path}) != true) {
          aviso = 'Nenhum aplicativo abre este arquivo. Use “Salvar no celular”.';
        }
      } on PlatformException {
        aviso = 'Não foi possível abrir. Use “Salvar no celular”.';
      }
      if (aviso != null && mounted) _dizer(context, aviso);
    } else {
      final nome = await canalRede.invokeMethod<String>('salvarBaixado', {'caminho': f!.path});
      if (mounted) _dizer(context, nome != null ? 'Salvo em Download › Simba Remoto' : 'Não foi possível salvar');
    }
  }

  Future<void> _enviar() async {
    final l = (await _arquivos.invokeListMethod<Map>('escolher'))?.cast<Map>();
    if (l == null || l.isEmpty || !mounted) return;
    await enviarVarios(context, widget.rede, a, l, raiz ? '~' : widget.caminho);
    await _ler();
  }

  @override
  Widget build(BuildContext context) {
    final itens = _itens?.where((i) => _filtro.isEmpty || i.nome.toLowerCase().contains(_filtro.toLowerCase())).toList();
    String data(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: _buscando
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(hintText: 'Procurar nesta pasta', border: InputBorder.none),
                onChanged: (v) => setState(() => _filtro = v))
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a.nome, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                Text(raiz ? 'Pastas liberadas' : widget.caminho.substring(1).replaceAll('/', ' › '),
                    style: const TextStyle(fontSize: 12.5, color: Colors.white60)),
              ]),
        actions: [
          IconButton(
              tooltip: _buscando ? 'Fechar a busca' : 'Procurar',
              icon: Icon(_buscando ? Icons.close : Icons.search),
              onPressed: () => setState(() {
                    _buscando = !_buscando;
                    _filtro = '';
                  })),
        ],
      ),
      floatingActionButton: widget.rede.podeGravar(a.id) && _erro == null
          ? FloatingActionButton.extended(onPressed: _enviar, icon: const Icon(Icons.file_upload_outlined), label: const Text('Enviar arquivo'))
          : null,
      body: _erro != null
          ? Center(
              child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.wifi_off, size: 44, color: Colors.white38),
                const SizedBox(height: 14),
                Text(_erro!, textAlign: TextAlign.center),
                const SizedBox(height: 14),
                FilledButton(
                    onPressed: () async {
                      if (await garantirAcesso(context, widget.rede, a)) await _ler();
                    },
                    child: const Text('Tentar de novo')),
              ]),
            ))
          : itens == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _ler,
                  child: itens.isEmpty
                      ? ListView(children: const [
                          SizedBox(height: 160),
                          Center(child: Text('Nada por aqui', style: TextStyle(color: Colors.white54))),
                        ])
                      : ListView.builder(
                          padding: const EdgeInsets.only(bottom: 96),
                          itemCount: itens.length,
                          itemBuilder: (_, n) {
                            final i = itens[n];
                            final (ic, cor) = _icone(i);
                            return ListTile(
                              leading: Icon(ic, size: 30, color: cor),
                              title: Text(i.nome, maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Text(i.pasta ? 'Pasta' : '${tamanho(i.tam)} · ${data(i.quando)}',
                                  style: const TextStyle(color: Colors.white54, fontSize: 12.5)),
                              trailing: i.pasta
                                  ? const Icon(Icons.chevron_right)
                                  : PopupMenuButton<bool>(
                                      onSelected: (abrir) => _baixar(i, abrir: abrir),
                                      itemBuilder: (_) => const [
                                        PopupMenuItem(value: true, child: Text('Abrir')),
                                        PopupMenuItem(value: false, child: Text('Salvar no celular')),
                                      ]),
                              onTap: () => _tocar(i),
                            );
                          }),
                ),
    );
  }
}
