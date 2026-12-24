// Teclado de PC do Simba Remoto (como o "teclado especial" do AnyDesk): todas as teclas de um
// teclado de computador, modificadores que ficam presos e atalhos prontos.
//
// Modificadores (Ctrl, Alt, Shift, Super): 1 toque = vale para a próxima tecla; 2º toque =
// travado (vale até tocar de novo); 3º toque = solto. Dá para combinar vários (Ctrl+Shift+Esc).
// Sem Ctrl/Alt/Super, letras e símbolos vão como texto (funciona com qualquer layout no PC);
// com eles, vão como tecla + modificadores (atalhos).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

typedef EnviarTecla = void Function(String tecla, List<String> mods);

enum _Mod { solto, umaVez, travado }

class _K {
  final String rotulo;
  final String? tecla; // nome enviado ao PC (Enter, F5, a, 1, -…)
  final String? mod; // ctrl/alt/shift/super
  final String? acima; // símbolo com Shift (layout US)
  final double peso;
  const _K(this.rotulo, {this.tecla, this.mod, this.acima, this.peso = 1});
}

const _linhas = <List<_K>>[
  [
    _K('Esc', tecla: 'Escape'),
    _K('F1', tecla: 'F1'), _K('F2', tecla: 'F2'), _K('F3', tecla: 'F3'), _K('F4', tecla: 'F4'),
    _K('F5', tecla: 'F5'), _K('F6', tecla: 'F6'), _K('F7', tecla: 'F7'), _K('F8', tecla: 'F8'),
    _K('F9', tecla: 'F9'), _K('F10', tecla: 'F10'), _K('F11', tecla: 'F11'), _K('F12', tecla: 'F12'),
  ],
  [
    _K('PrtSc', tecla: 'Print'), _K('Ins', tecla: 'Insert'), _K('Del', tecla: 'Delete'),
    _K('Home', tecla: 'Home'), _K('End', tecla: 'End'), _K('PgUp', tecla: 'PageUp'),
    _K('PgDn', tecla: 'PageDown'), _K('Pause', tecla: 'Pause'),
  ],
  [
    _K('`', tecla: '`', acima: '~'), _K('1', tecla: '1', acima: '!'), _K('2', tecla: '2', acima: '@'),
    _K('3', tecla: '3', acima: '#'), _K('4', tecla: '4', acima: r'$'), _K('5', tecla: '5', acima: '%'),
    _K('6', tecla: '6', acima: '^'), _K('7', tecla: '7', acima: '&'), _K('8', tecla: '8', acima: '*'),
    _K('9', tecla: '9', acima: '('), _K('0', tecla: '0', acima: ')'), _K('-', tecla: '-', acima: '_'),
    _K('=', tecla: '=', acima: '+'), _K('⌫', tecla: 'Backspace', peso: 1.6),
  ],
  [
    _K('Tab', tecla: 'Tab', peso: 1.5),
    _K('q', tecla: 'q'), _K('w', tecla: 'w'), _K('e', tecla: 'e'), _K('r', tecla: 'r'), _K('t', tecla: 't'),
    _K('y', tecla: 'y'), _K('u', tecla: 'u'), _K('i', tecla: 'i'), _K('o', tecla: 'o'), _K('p', tecla: 'p'),
    _K('[', tecla: '[', acima: '{'), _K(']', tecla: ']', acima: '}'), _K(r'\', tecla: r'\', acima: '|'),
  ],
  [
    _K('Caps', tecla: 'CapsLock', peso: 1.7),
    _K('a', tecla: 'a'), _K('s', tecla: 's'), _K('d', tecla: 'd'), _K('f', tecla: 'f'), _K('g', tecla: 'g'),
    _K('h', tecla: 'h'), _K('j', tecla: 'j'), _K('k', tecla: 'k'), _K('l', tecla: 'l'), _K('ç', tecla: 'ç'),
    _K(';', tecla: ';', acima: ':'), _K("'", tecla: "'", acima: '"'), _K('Enter', tecla: 'Enter', peso: 1.8),
  ],
  [
    _K('Shift', mod: 'shift', peso: 2.1),
    _K('z', tecla: 'z'), _K('x', tecla: 'x'), _K('c', tecla: 'c'), _K('v', tecla: 'v'), _K('b', tecla: 'b'),
    _K('n', tecla: 'n'), _K('m', tecla: 'm'), _K(',', tecla: ',', acima: '<'), _K('.', tecla: '.', acima: '>'),
    _K('/', tecla: '/', acima: '?'), _K('↑', tecla: 'Up'), _K('Shift', mod: 'shift', peso: 1.4),
  ],
  [
    _K('Ctrl', mod: 'ctrl', peso: 1.4), _K('Super', mod: 'super', peso: 1.4), _K('Alt', mod: 'alt', peso: 1.3),
    _K('Espaço', tecla: 'Space', peso: 5), _K('Alt', mod: 'alt', peso: 1.3), _K('Ctrl', mod: 'ctrl', peso: 1.4),
    _K('←', tecla: 'Left'), _K('↓', tecla: 'Down'), _K('→', tecla: 'Right'),
  ],
];

class _Atalho {
  final String rotulo;
  final String tecla;
  final List<String> mods;
  final String? dica;
  const _Atalho(this.rotulo, this.tecla, this.mods, [this.dica]);
}

const _atalhos = <_Atalho>[
  _Atalho('Copiar', 'c', ['ctrl'], 'Ctrl+C'),
  _Atalho('Colar', 'v', ['ctrl'], 'Ctrl+V'),
  _Atalho('Colar (Super)', 'v', ['super'], 'Super+V'),
  _Atalho('Recortar', 'x', ['ctrl'], 'Ctrl+X'),
  _Atalho('Desfazer', 'z', ['ctrl'], 'Ctrl+Z'),
  _Atalho('Refazer', 'y', ['ctrl'], 'Ctrl+Y'),
  _Atalho('Selecionar tudo', 'a', ['ctrl'], 'Ctrl+A'),
  _Atalho('Salvar', 's', ['ctrl'], 'Ctrl+S'),
  _Atalho('Procurar', 'f', ['ctrl'], 'Ctrl+F'),
  _Atalho('Nova aba', 't', ['ctrl'], 'Ctrl+T'),
  _Atalho('Fechar aba', 'w', ['ctrl'], 'Ctrl+W'),
  _Atalho('Reabrir aba', 't', ['ctrl', 'shift'], 'Ctrl+Shift+T'),
  _Atalho('Atualizar', 'F5', [], 'F5'),
  _Atalho('Trocar janela', 'Tab', ['alt'], 'Alt+Tab'),
  _Atalho('Fechar janela', 'F4', ['alt'], 'Alt+F4'),
  _Atalho('Menu Iniciar', 'Super', [], 'Super'),
  _Atalho('Área de trabalho', 'd', ['super'], 'Super+D'),
  _Atalho('Bloquear', 'l', ['super'], 'Super+L'),
  _Atalho('Captura de tela', 'Print', [], 'PrtSc'),
  _Atalho('Gerenciador de tarefas', 'Escape', ['ctrl', 'shift'], 'Ctrl+Shift+Esc'),
  _Atalho('Ctrl+Alt+Del', 'Delete', ['ctrl', 'alt'], 'Ctrl+Alt+Del'),
];

class TecladoPC extends StatefulWidget {
  final EnviarTecla tecla;
  final void Function(String texto) texto;
  final void Function(String botao) clique;
  final VoidCallback fechar;
  final bool grande;
  /// Deitado: só as 5 linhas de digitação (sem F1–F12 e Home/End, que ficam em Atalhos).
  final bool compacto;
  final VoidCallback? tecladoAndroid;
  final VoidCallback? alternarTamanho;
  final double altura;
  const TecladoPC({super.key, required this.tecla, required this.texto, required this.clique, required this.fechar, required this.altura,
      this.grande = false, this.alternarTamanho, this.compacto = false, this.tecladoAndroid});

  @override
  State<TecladoPC> createState() => _TecladoPCState();
}

class _TecladoPCState extends State<TecladoPC> {
  final _mods = <String, _Mod>{'ctrl': _Mod.solto, 'alt': _Mod.solto, 'shift': _Mod.solto, 'super': _Mod.solto};
  bool _caps = false;
  int _aba = 0; // 0 teclado, 1 atalhos

  List<String> get _ativos => [for (final e in _mods.entries) if (e.value != _Mod.solto) e.key];

  void _alternarMod(String m) {
    HapticFeedback.selectionClick();
    setState(() => _mods[m] = switch (_mods[m]!) {
          _Mod.solto => _Mod.umaVez,
          _Mod.umaVez => _Mod.travado,
          _Mod.travado => _Mod.solto,
        });
  }

  void _soltarUmaVez() {
    if (_mods.values.contains(_Mod.umaVez)) {
      setState(() {
        for (final k in _mods.keys) {
          if (_mods[k] == _Mod.umaVez) _mods[k] = _Mod.solto;
        }
      });
    }
  }

  void _apertar(_K k) {
    HapticFeedback.selectionClick();
    if (k.mod != null) return _alternarMod(k.mod!);
    final t = k.tecla!;
    if (t == 'CapsLock') {
      // Caps fica aqui no celular: as letras já vão maiúsculas como texto
      setState(() => _caps = !_caps);
      return;
    }
    final mods = _ativos;
    final atalho = mods.any((m) => m != 'shift');
    final imprimivel = t.length == 1;
    if (imprimivel && !atalho) {
      final shift = mods.contains('shift');
      var s = t;
      if (RegExp(r'[a-zç]').hasMatch(t)) {
        if (shift != _caps) s = t.toUpperCase();
      } else if (shift && k.acima != null) {
        s = k.acima!;
      }
      widget.texto(s);
    } else {
      widget.tecla(t, mods);
    }
    _soltarUmaVez();
  }

  Widget _tecla(_K k, double alt) {
    final estado = k.mod != null ? _mods[k.mod]! : _Mod.solto;
    final shift = _mods['shift'] != _Mod.solto;
    var rotulo = k.rotulo;
    if (k.tecla != null && k.tecla!.length == 1) {
      if (RegExp(r'[a-zç]').hasMatch(k.tecla!)) {
        if (shift != _caps) rotulo = rotulo.toUpperCase();
      } else if (shift && k.acima != null) {
        rotulo = k.acima!;
      }
    }
    final caps = k.tecla == 'CapsLock' && _caps;
    final cor = switch (estado) {
      _Mod.travado => Colors.white,
      _Mod.umaVez => const Color(0xFF5A5E66),
      _Mod.solto => caps ? const Color(0xFF5A5E66) : (k.mod != null || (k.tecla?.length ?? 0) > 1 ? const Color(0xFF2E3036) : const Color(0xFF3A3D43)),
    };
    final corTexto = estado == _Mod.travado ? Colors.black : Colors.white;
    return Expanded(
      flex: (k.peso * 10).round(),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Material(
          color: cor,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => _apertar(k),
            child: SizedBox(
              height: alt,
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Text(rotulo + (estado == _Mod.travado ? ' (fixo)' : ''),
                        style: TextStyle(color: corTexto, fontSize: 14, fontWeight: FontWeight.w500)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _cabecalho() {
    Widget aba(int i, String t) => Padding(
          padding: const EdgeInsets.only(right: 4),
          child: ChoiceChip(
            label: Text(t),
            selected: _aba == i,
            onSelected: (_) => setState(() => _aba = i),
            showCheckmark: false,
            visualDensity: VisualDensity.compact,
          ),
        );
    final mods = _ativos;
    return Row(children: [
      // rola de lado em celular estreito, em vez de vazar
      Expanded(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            aba(0, 'Teclado'),
            aba(1, 'Atalhos'),
            // colar é o mais usado: fica sempre à mão, sem trocar de aba
            ActionChip(
              label: const Text('Super+V'),
              tooltip: 'Colar no computador',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                HapticFeedback.selectionClick();
                widget.tecla('v', const ['super']);
              },
            ),
            const SizedBox(width: 8),
            Text(
              mods.isEmpty ? '' : mods.map((m) => {'ctrl': 'Ctrl', 'alt': 'Alt', 'shift': 'Shift', 'super': 'Super'}[m]).join(' + ') + ' +',
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ]),
        ),
      ),
      if (widget.tecladoAndroid != null)
        IconButton(
          tooltip: 'Teclado do Android (acentos e voz)',
          visualDensity: VisualDensity.compact,
          onPressed: widget.tecladoAndroid,
          icon: const Icon(Icons.keyboard_alt_outlined),
        ),
      if (widget.alternarTamanho != null)
        IconButton(
          tooltip: widget.grande ? 'Teclado menor' : 'Teclado maior',
          visualDensity: VisualDensity.compact,
          onPressed: widget.alternarTamanho,
          icon: Icon(widget.grande ? Icons.unfold_less : Icons.unfold_more),
        ),
      IconButton(
        tooltip: 'Fechar teclado',
        visualDensity: VisualDensity.compact,
        onPressed: widget.fechar,
        icon: const Icon(Icons.keyboard_hide_outlined, size: 20),
      ),
    ]);
  }

  Widget _gradeAtalhos() {
    Widget b(String rotulo, String dica, VoidCallback f) => Padding(
          padding: const EdgeInsets.all(3),
          child: Material(
            color: const Color(0xFF2E3036),
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                HapticFeedback.selectionClick();
                f();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(rotulo, style: const TextStyle(fontSize: 13)),
                  Text(dica, style: const TextStyle(fontSize: 11, color: Colors.white54)),
                ]),
              ),
            ),
          ),
        );
    return SingleChildScrollView(
      child: Wrap(children: [
        for (final a in _atalhos) b(a.rotulo, a.dica ?? '', () => widget.tecla(a.tecla, a.mods)),
        b('Clique do meio', 'botão da rodinha', () => widget.clique('meio')),
        b('Clique direito', 'menu de contexto', () => widget.clique('dir')),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 7 linhas de teclas cabendo na altura dada (menos o cabeçalho)
    final linhas = widget.compacto ? _linhas.sublist(2) : _linhas;
    final cab = widget.altura < 220 ? 32.0 : 44.0;
    final altTecla = ((widget.altura - cab - 8) / linhas.length - 4).floorToDouble().clamp(14.0, 46.0);
    return Container(
      height: widget.altura,
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
      decoration: const BoxDecoration(
        color: Color(0xF0181A1E),
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
      child: Column(children: [
        SizedBox(height: cab, child: _cabecalho()),
        Expanded(
          child: _aba == 1
              ? _gradeAtalhos()
              : Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [for (final l in linhas) Row(children: [for (final k in l) _tecla(k, altTecla)])],
                ),
        ),
      ]),
    );
  }
}
