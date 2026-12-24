import 'dart:convert';
import 'dart:typed_data';

/// Bencode mínimo. Strings viram Uint8List; dicionários têm chaves String (latin1).
Uint8List bcodificar(Object x) {
  final b = BytesBuilder(copy: false);
  void enc(Object? v) {
    if (v is bool) v = v ? 1 : 0;
    if (v is int) {
      b.add(ascii.encode('i${v}e'));
    } else if (v is String) {
      final s = utf8.encode(v);
      b.add(ascii.encode('${s.length}:'));
      b.add(s);
    } else if (v is List<int>) {
      b.add(ascii.encode('${v.length}:'));
      b.add(v);
    } else if (v is List) {
      b.addByte(0x6c);
      for (final i in v) {
        enc(i);
      }
      b.addByte(0x65);
    } else if (v is Map) {
      b.addByte(0x64);
      final chaves = v.keys.map((k) => k as String).toList()..sort();
      for (final k in chaves) {
        enc(k);
        enc(v[k]);
      }
      b.addByte(0x65);
    } else {
      throw ArgumentError('tipo $v');
    }
  }

  enc(x);
  return b.takeBytes();
}

Object bdecodificar(List<int> b) {
  var i = 0;
  Object dec() {
    final c = b[i];
    if (c == 0x69) {
      // i
      final f = b.indexOf(0x65, i);
      final n = int.parse(ascii.decode(b.sublist(i + 1, f)));
      i = f + 1;
      return n;
    }
    if (c == 0x6c) {
      i++;
      final r = <Object>[];
      while (b[i] != 0x65) {
        r.add(dec());
      }
      i++;
      return r;
    }
    if (c == 0x64) {
      i++;
      final r = <String, Object>{};
      while (b[i] != 0x65) {
        final k = dec() as Uint8List;
        r[latin1.decode(k)] = dec();
      }
      i++;
      return r;
    }
    if (c >= 0x30 && c <= 0x39) {
      final f = b.indexOf(0x3a, i);
      final n = int.parse(ascii.decode(b.sublist(i, f)));
      if (f + 1 + n > b.length) throw const FormatException('truncado');
      final s = Uint8List.fromList(b.sublist(f + 1, f + 1 + n));
      i = f + 1 + n;
      return s;
    }
    throw const FormatException('bencode inválido');
  }

  return dec();
}
