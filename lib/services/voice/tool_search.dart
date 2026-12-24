import 'dart:math';

import 'ajan_tools.dart';

/// Finds the tools that fit what a voice wants done, in its own words, on
/// this computer.
///
/// A word that is in few tools says more than one that is in many: "PC
/// durumu" gave the weather and the statutes, as "durum" is in the text of
/// half of them and "PC" was too short to count (24.12.2026). Words are
/// compared by their beginnings, as Turkish puts its endings behind, and
/// one thing's several names ("RAM", "bellek", "memory") count as one.
abstract final class ToolSearch {
  static const _stop = {
    'icin', 'ile', 've', 'veya', 'ya', 'da', 'de', 'bir', 'bu', 'su', 'o', //
    'olan', 'var', 'yok', 'nedir', 'ne', 'mi', 'mu', 'nasil', 'hangi', 'kac',
    'bana', 'benim', 'lutfen', 'bak', 'bakar', 'goster', 'soyle', 'ver',
    'et', 'yap', 'kontrol', 'ogren', 'bilgi', 'bilgisi', 'kullanici', 'nin',
    'the', 'of', 'my', 'is', 'and', 'for', 'to', 'what', 'show', 'get', 'an',
  };

  /// The names of one thing; the first word stands for them.
  static const _same = [
    ['bilgisayar', 'pc', 'makine', 'computer', 'laptop', 'sistem', 'system'],
    ['durum', 'status', 'saglik', 'state', 'health'],
    ['bellek', 'ram', 'memory', 'hafiza'],
    ['islemci', 'cpu', 'processor'],
    ['disk', 'depolama', 'storage'],
    ['pil', 'batarya', 'battery', 'sarj'],
    ['ag', 'internet', 'network', 'wifi', 'kablosuz', 'baglanti'],
    ['uygulama', 'program', 'app', 'application', 'yazilim'],
    ['guncelle', 'update', 'surum'],
    ['yazici', 'printer', 'printers', 'yazdir'],
    ['sorun', 'hata', 'ariza', 'problem', 'doktor', 'doctor', 'yavas'],
    ['sunucu', 'server', 'servers'],
    ['telefon', 'phone', 'cep'],
    ['mesaj', 'sms', 'message', 'ileti', 'chat'],
    ['ses', 'volume', 'sound'],
    ['ekran', 'screen', 'monitor'],
    ['parlaklik', 'brightness'],
    ['televizyon', 'tv', 'cast', 'kanal'],
    ['ayar', 'setting', 'settings'],
    ['servis', 'service', 'services'],
    ['pencere', 'window', 'windows'],
    ['surec', 'process', 'processes', 'gorev'],
    ['kur', 'install', 'yukle'],
    ['kaldir', 'remove', 'uninstall'],
    ['takvim', 'ajanda', 'agenda', 'calendar', 'randevu'],
    ['surucu', 'driver', 'drivers', 'donanim'],
    ['yedek', 'backup', 'backups'],
    ['fotograf', 'foto', 'photo', 'photos', 'resim'],
  ];

  static String fold(String s) => s
      .replaceAll('I', 'ı')
      .toLowerCase()
      .replaceAll('i̇', 'i')
      .replaceAll('ı', 'i')
      .replaceAll('ğ', 'g')
      .replaceAll('ü', 'u')
      .replaceAll('ş', 's')
      .replaceAll('ö', 'o')
      .replaceAll('ç', 'c');

  static List<String> _words(String s) =>
      fold(s)
          .replaceAll('wi-fi', 'wifi')
          .split(RegExp(r'[^a-z0-9]+'))
          .where((w) => w.length > 1)
          .toList();

  /// Two words of one root: the shorter begins the longer, or they agree
  /// for five letters. Three letters or fewer ("ram", "pil") are the word
  /// itself, with at most a short ending; "ram" is not in "program".
  static bool _akin(String a, String b) {
    if (a == b) return true;
    final (short, long) = a.length <= b.length ? (a, b) : (b, a);
    if (short.length <= 3) {
      return short.length == 3 &&
          long.startsWith(short) &&
          long.length <= short.length + 2;
    }
    final n = min(short.length, 5);
    return long.startsWith(short.substring(0, n));
  }

  /// The names a word of the need goes by.
  static Set<String> _names(String word) => {
    word,
    for (final same in _same)
      if (same.any((s) => _akin(s, word))) ...same,
  };

  static List<Map<String, Object?>> best(
    String need,
    Iterable<Map<String, Object?>> tools, {
    int most = 6,
  }) {
    final wanted = [
      for (final w in _words(need).toSet())
        if (!_stop.contains(w)) _names(w),
    ];
    // Two words for one thing count once.
    final ideas = <Set<String>>[];
    for (final w in wanted) {
      if (!ideas.any((i) => i.length == w.length && i.containsAll(w))) {
        ideas.add(w);
      }
    }
    if (ideas.isEmpty) return const [];
    final read = [
      for (final t in tools)
        (
          t,
          {
            ..._words('${t['name']}'.replaceAll('_', ' ')),
            ..._words('${t['title'] ?? ''}'),
          },
          {
            ..._words('${t['description'] ?? ''}'),
            ..._words('${t[AjanToolHost.server] ?? ''}'),
          },
        ),
    ];
    bool has(Set<String> words, Set<String> idea) =>
        words.any((w) => idea.any((i) => _akin(i, w)));
    final points = List.filled(read.length, 0.0);
    for (final idea in ideas) {
      final inName = [for (final (_, n, _) in read) has(n, idea)];
      final inText = [for (final (_, _, t) in read) has(t, idea)];
      final many = [
        for (var i = 0; i < read.length; i++)
          if (inName[i] || inText[i]) i,
      ].length;
      if (many == 0) continue;
      final weight = log(1 + read.length / many);
      for (var i = 0; i < read.length; i++) {
        points[i] += weight * (inName[i] ? 1.8 : (inText[i] ? 1 : 0));
      }
    }
    final order = [
      for (var i = 0; i < read.length; i++)
        if (points[i] > 0) i,
    ]..sort((a, b) => points[b].compareTo(points[a]));
    if (order.isEmpty) return const [];
    // What only shares a common word with the need is left out.
    final least = points[order.first] * .3;
    return [
      for (final i in order.take(most))
        if (points[i] >= least) read[i].$1,
    ];
  }
}
