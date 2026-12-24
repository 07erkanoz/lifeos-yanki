import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Words the computer's listener knows that sound like one it does not: a
/// name such as "Luna" is not in its small dictionary and could never be
/// heard, however it was said. Turkish is written as it is spoken, so the
/// letters are compared, near sounds costing less.
abstract final class SoundAlike {
  static const _near = [
    ('a', 'e', .5), ('ı', 'i', .3), ('o', 'ö', .4), ('u', 'ü', .3), //
    ('o', 'u', .5), ('ö', 'ü', .5), ('e', 'i', .5), ('a', 'ı', .6),
    ('b', 'p', .3), ('d', 't', .3), ('g', 'k', .4), ('c', 'ç', .3),
    ('c', 'j', .3), ('j', 'ş', .4), ('ç', 'ş', .5), ('s', 'z', .3),
    ('s', 'ş', .5), ('v', 'f', .4), ('m', 'n', .5), ('l', 'r', .6),
    ('ğ', 'g', .5), ('ğ', 'y', .5), ('y', 'i', .5), ('h', 'k', .7),
  ];
  static final _cost = {
    for (final (a, b, c) in _near) ...{'$a$b': c, '$b$a': c},
  };

  /// Letters Turkish does not have, as they are said.
  static String spoken(String word) => word
      .replaceAll('sh', 'ş')
      .replaceAll('ch', 'ç')
      .replaceAll('ph', 'f')
      .replaceAll('x', 'ks')
      .replaceAll('q', 'k')
      .replaceAll('w', 'v')
      .replaceAll('j', 'c')
      .replaceAllMapped(RegExp(r'(.)\1'), (m) => m[1]!);

  /// How far apart two words sound; [limit]: given up beyond it.
  static double distance(String a, String b, {double limit = 99}) {
    var row = [for (var j = 0; j <= b.length; j++) j * .9];
    for (var i = 1; i <= a.length; i++) {
      final next = List<double>.filled(b.length + 1, i * .9);
      var least = next[0];
      for (var j = 1; j <= b.length; j++) {
        final x = a[i - 1], y = b[j - 1];
        // The first sound is heard best.
        final weight = i == 1 && j == 1 ? 1.4 : 1.0;
        next[j] = [
          row[j] + .9,
          next[j - 1] + .9,
          row[j - 1] + (x == y ? 0 : (_cost['$x$y'] ?? 1.2) * weight),
        ].reduce(math.min);
        least = math.min(least, next[j]);
      }
      if (least > limit) return least;
      row = next;
    }
    return row.last;
  }

  /// The nearest of [words] to [name], and its two halves each as a word;
  /// the nearest first, none that sounds like something else.
  static List<String> of(String name, List<String> words, {int most = 4}) {
    final said = spoken(name);
    List<(double, String)> nearest(String part, int count) {
      final limit = part.length * .3;
      final found = <(double, String)>[];
      for (final w in words) {
        if ((w.length - part.length).abs() > 1) continue;
        final d = distance(part, w, limit: limit);
        if (d <= limit) found.add((d, w));
      }
      found.sort((a, b) => a.$1.compareTo(b.$1));
      return found.take(count).toList();
    }

    final all = nearest(said, most);
    for (var at = 2; at <= said.length - 2; at++) {
      final a = nearest(said.substring(0, at), 1);
      final b = nearest(said.substring(at), 1);
      if (a.isEmpty || b.isEmpty) continue;
      all.add((a.first.$1 + b.first.$1 + .4, '${a.first.$2} ${b.first.$2}'));
    }
    all.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final (_, w) in all.take(most)) w];
  }

  /// The words of a Vosk model: its grammar file begins with them, each
  /// with its length before it.
  static List<String> wordsIn(String model) {
    final file = File('$model${Platform.pathSeparator}Gr.fst');
    if (!file.existsSync()) return const [];
    return parse(file.readAsBytesSync());
  }

  static final _letters = RegExp(r'^[a-zçğıöşü]{2,14}$');

  static List<String> parse(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    // An OpenFst symbol table: its mark, name, next free key and count,
    // then (length, letters, key) for each.
    const mark = [0x74, 0xfb, 0xb2, 0x7e]; // 2125658996
    for (var at = 0; at + 40 < bytes.length && at < 4096; at++) {
      if (bytes[at] != mark[0] ||
          bytes[at + 1] != mark[1] ||
          bytes[at + 2] != mark[2] ||
          bytes[at + 3] != mark[3]) {
        continue;
      }
      var i = at + 4;
      i += 4 + data.getInt32(i, Endian.little) + 8;
      final count = data.getInt64(i, Endian.little);
      i += 8;
      final out = <String>[];
      for (var n = 0; n < count && i + 4 < bytes.length; n++) {
        final length = data.getInt32(i, Endian.little);
        if (length < 0 || i + 12 + length > bytes.length) break;
        final w = utf8.decode(
          bytes.sublist(i + 4, i + 4 + length),
          allowMalformed: true,
        );
        if (_letters.hasMatch(w)) out.add(w);
        i += 12 + length;
      }
      return out;
    }
    return const [];
  }
}
