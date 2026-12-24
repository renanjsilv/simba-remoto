// Quem está conectando: nome e foto que aparecem na janela de aceite do computador.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _canal = MethodChannel('simba/atualizar');

class Perfil {
  final String nome;
  final Uint8List? foto; // PNG 96x96
  final String aparelho; // "Samsung Galaxy S24"
  const Perfil(this.nome, this.foto, this.aparelho);

  static String? _aparelhoCache;

  static Future<String> modelo() async {
    if (_aparelhoCache != null) return _aparelhoCache!;
    try {
      _aparelhoCache = (await _canal.invokeMethod<String>('aparelho')) ?? 'Android';
    } catch (_) {
      _aparelhoCache = 'Android';
    }
    return _aparelhoCache!;
  }

  static Future<Perfil> carregar() async {
    final p = await SharedPreferences.getInstance();
    final f = p.getString('perfil_foto');
    Uint8List? foto;
    if (f != null) {
      try {
        foto = base64.decode(f);
      } catch (_) {}
    }
    return Perfil(p.getString('nome') ?? 'Celular', foto, await modelo());
  }

  static Future<void> salvarFoto(Uint8List? png) async {
    final p = await SharedPreferences.getInstance();
    if (png == null) {
      await p.remove('perfil_foto');
    } else {
      await p.setString('perfil_foto', base64.encode(png));
    }
  }

  /// Abre a galeria do Android e devolve a foto já recortada em PNG 96x96 (ou null se cancelou).
  static Future<Uint8List?> escolherFoto() async {
    try {
      return await _canal.invokeMethod<Uint8List>('escolherFoto');
    } catch (_) {
      return null;
    }
  }

  Map<String, Object?> paraEnvio() => {
        'nome': nome,
        'so': 'android',
        'ap': aparelho,
        if (foto != null) 'foto': base64.encode(foto!),
      };
}

String iniciais(String nome) {
  final partes = nome.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (partes.isEmpty) return '?';
  if (partes.length == 1) return partes.first.substring(0, 1).toUpperCase();
  return (partes.first.substring(0, 1) + partes.last.substring(0, 1)).toUpperCase();
}
