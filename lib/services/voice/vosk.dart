// Vosk's C API over dart:ffi: speech recognised on this computer, for the
// wake phrase alone. The library comes with Folio's build on Linux
// (linux/vosk.cmake puts lib/libvosk.so beside the executable). From
// AvukatOS Asistan's, where it worked well.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../l10n/dil.dart';

typedef _ModelNewC = Pointer<Void> Function(Pointer<Utf8>);
typedef _RecNewC = Pointer<Void> Function(Pointer<Void>, Float, Pointer<Utf8>);
typedef _RecNewD = Pointer<Void> Function(Pointer<Void>, double, Pointer<Utf8>);
typedef _AcceptC = Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32);
typedef _AcceptD = int Function(Pointer<Void>, Pointer<Uint8>, int);
typedef _StrC = Pointer<Utf8> Function(Pointer<Void>);
typedef _VoidC = Void Function(Pointer<Void>);
typedef _VoidD = void Function(Pointer<Void>);
typedef _LogC = Void Function(Int32);
typedef _LogD = void Function(int);
typedef _FindC = Int32 Function(Pointer<Void>, Pointer<Utf8>);
typedef _FindD = int Function(Pointer<Void>, Pointer<Utf8>);
typedef _WordsC = Void Function(Pointer<Void>, Int32);
typedef _WordsD = void Function(Pointer<Void>, int);

class Vosk {
  final _ModelNewC _modelNew;
  final _RecNewD _recNew;
  final _AcceptD _accept;
  final _StrC _result, _partial;
  final _VoidD _reset, _recFree, _modelFree;
  final _WordsD _words;
  final _FindD _find;

  Vosk._(DynamicLibrary k)
    : _modelNew = k.lookupFunction<_ModelNewC, _ModelNewC>('vosk_model_new'),
      _recNew = k.lookupFunction<_RecNewC, _RecNewD>('vosk_recognizer_new_grm'),
      _accept = k.lookupFunction<_AcceptC, _AcceptD>(
        'vosk_recognizer_accept_waveform',
      ),
      _result = k.lookupFunction<_StrC, _StrC>('vosk_recognizer_result'),
      _partial = k.lookupFunction<_StrC, _StrC>(
        'vosk_recognizer_partial_result',
      ),
      _reset = k.lookupFunction<_VoidC, _VoidD>('vosk_recognizer_reset'),
      _recFree = k.lookupFunction<_VoidC, _VoidD>('vosk_recognizer_free'),
      _modelFree = k.lookupFunction<_VoidC, _VoidD>('vosk_model_free'),
      _words = k.lookupFunction<_WordsC, _WordsD>('vosk_recognizer_set_words'),
      _find = k.lookupFunction<_FindC, _FindD>('vosk_model_find_word') {
    k.lookupFunction<_LogC, _LogD>('vosk_set_log_level')(-1);
  }

  /// With a given library: the binding's probe in the tests.
  @visibleForTesting
  static Vosk forTest(DynamicLibrary library) => Vosk._(library);

  static Vosk? _one;

  /// None where the library is not (a build without it, macOS).
  static Vosk? load() {
    if (_one != null) return _one;
    final dir = File(Platform.resolvedExecutable).parent.path;
    final candidates = Platform.isWindows
        ? ['$dir\\libvosk.dll', 'libvosk.dll']
        : Platform.isLinux
        ? ['$dir/lib/libvosk.so', 'libvosk.so']
        : <String>[];
    for (final c in candidates) {
      try {
        return _one = Vosk._(DynamicLibrary.open(c));
      } catch (_) {}
    }
    return null;
  }

  Pointer<Void> model(String path) {
    final p = path.toNativeUtf8();
    try {
      final m = _modelNew(p);
      if (m == nullptr) {
        throw Exception(l('Vosk modeli açılamadı: {0}', [path]));
      }
      return m;
    } finally {
      malloc.free(p);
    }
  }

  void freeModel(Pointer<Void> m) => _modelFree(m);

  /// Whether [word] is in the model: one that is not is never heard.
  bool knows(Pointer<Void> model, String word) {
    final w = word.toNativeUtf8();
    try {
      return _find(model, w) >= 0;
    } finally {
      malloc.free(w);
    }
  }

  /// A recogniser that knows only [phrases] (and "[unk]").
  VoskRecognizer recognizer(
    Pointer<Void> model,
    List<String> phrases, {
    int rate = 16000,
  }) {
    final g = jsonEncode([...phrases, '[unk]']).toNativeUtf8();
    try {
      final r = _recNew(model, rate.toDouble(), g);
      if (r == nullptr) throw Exception(l('Vosk tanıyıcısı açılamadı'));
      _words(r, 1); // a confidence for each word of a final result
      return VoskRecognizer._(this, r);
    } finally {
      malloc.free(g);
    }
  }
}

class VoskRecognizer {
  final Vosk _v;
  final Pointer<Void> _r;
  Pointer<Uint8> _buffer = malloc<Uint8>(32000);
  int _size = 32000;
  bool _closed = false;

  VoskRecognizer._(this._v, this._r);

  /// A piece of PCM in → (what was heard, whether the utterance ended,
  /// each word's confidence 0–1, how long it took from the first word to
  /// the last in seconds, and the words alone without the pauses between
  /// them; the last three only for an ended one).
  (String, bool, List<(String, double)>, double, double) feed(Uint8List pcm) {
    if (_closed) return ('', false, const [], 0, 0);
    if (pcm.length > _size) {
      malloc.free(_buffer);
      _size = pcm.length;
      _buffer = malloc<Uint8>(_size);
    }
    _buffer.asTypedList(pcm.length).setAll(0, pcm);
    final ended = _v._accept(_r, _buffer, pcm.length) == 1;
    final json = (ended ? _v._result(_r) : _v._partial(_r)).toDartString();
    try {
      final m = decode(json);
      final words = (m['result'] as List? ?? []).whereType<Map>().toList();
      final confidence = [
        for (final k in words)
          ('${k['word']}', (k['conf'] as num?)?.toDouble() ?? 0),
      ];
      // From the first word's start to the last one's end: the room's hum
      // around them is not counted (it held every wake back as "too long").
      final span = words.isEmpty
          ? 0.0
          : ((words.last['end'] as num?)?.toDouble() ?? 0) -
                ((words.first['start'] as num?)?.toDouble() ?? 0);
      var spoken = 0.0;
      for (final k in words) {
        spoken +=
            ((k['end'] as num?)?.toDouble() ?? 0) -
            ((k['start'] as num?)?.toDouble() ?? 0);
      }
      return (
        '${m['text'] ?? m['partial'] ?? ''}',
        ended,
        confidence,
        span,
        spoken,
      );
    } catch (_) {
      return ('', ended, const <(String, double)>[], 0.0, 0.0);
    }
  }

  /// Vosk writes numbers in the C library's locale: on a Turkish Linux
  /// (GTK calls setlocale) a confidence is `1,000000` and the JSON breaks —
  /// AvukatOS's wake word never fired for it. The comma becomes a point.
  static Map decode(String json) {
    try {
      return jsonDecode(json) as Map;
    } on FormatException {
      return jsonDecode(
        json.replaceAllMapped(
          RegExp(r'(:\s*-?\d+),(\d)'),
          (m) => '${m[1]}.${m[2]}',
        ),
      ) as Map;
    }
  }

  void reset() {
    if (!_closed) _v._reset(_r);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _v._recFree(_r);
    malloc.free(_buffer);
  }
}

/// Words added to the wake grammar as decoys: with the phrase alone, Vosk
/// rounded every sound (TV, talk) to the nearest match — the phrase. With
/// common words there, random speech falls on them; the phrase comes only
/// when said. (All in the small Turkish model; one missing is ignored.)
const voskDecoys = [
  'merhaba', 'selam', 'tamam', 'evet', 'hayır', 'bir', 'bu', 'şu', 'o', //
  'ne', 'nasıl', 'var', 'yok', 'için', 'ile', 'ama', 'çok', 'daha', 'gibi',
  'sonra', 'şimdi', 'bugün', 'yarın', 'akşam', 'sabah', 'haber', 'maç',
  'film', 'dizi', 'program', 'televizyon', 'hayat', 'ankara', 'türkiye',
  'araba', 'para', 'kadın', 'adam', 'çocuk', 'anne', 'baba', 'abi', 'abla',
  'hoca', 'doktor', 'avukat', 'hakim', 'savcı', 'mahkeme', 'dava', 'polis',
  'asker', 'oyun', 'gol', 'takım', 'istiyorum', 'geliyor', 'gidiyor',
  'diyor', 'dedi', 'oldu', 'olur', 'bak', 'bakalım', 'tabii', 'neden',
  'çünkü', 'herkes', 'insan', 'dünya', 'ülke', 'devlet', 'başkan', 'bakan',
  'seçim', 'ekonomi', 'dolar', 'euro', 'faiz', 'hava', 'yağmur', 'güneş',
  'saat', 'dakika', 'hafta', 'yıl', 'ay', 'gün', 'gece', 'yemek', 'su',
  'ev', 'iş', 'okul', 'öğretmen', 'öğrenci', 'kız', 'oğlan', 'arkadaş',
  'sevgili', 'aşk', 'sistem', 'istasyon', 'aslan', 'hasta', 'asi', 'astım',
  'açık', 'aç', 'kapı', 'acil', 'ajans', 'çıl', 'aşil',
];

/// Wake sensitivity → the least confidence for each word.
const voskThresholds = {'dusuk': .92, 'orta': .82, 'yuksek': .68};

/// The trigger: the utterance ended, what was heard is exactly the phrase
/// (no word before or after), every word passes [threshold], and its words
/// took ≤ 2.5 s, the pause between "Merhaba" and the name not counted: it
/// turned a clear one away (24.12.2026). A sentence on TV with the word in
/// it does not.
///
/// [leads]: a sentence that begins with the phrase wakes too ("Merhaba
/// Yankı, bugün…" in one breath). [checked]: whose voice it was is asked
/// next, so noise before it and how long it took do not matter.
bool isWakePhrase(
  String heard,
  bool ended,
  String phrase, {
  double voiced = 0,
  List<(String, double)> confidence = const [],
  double threshold = .82,
  bool leads = false,
  bool checked = false,
}) {
  if (!ended) return false;
  var said = [
    for (final k in heard.trim().split(RegExp(r'\s+')))
      if (k.isNotEmpty) k,
  ];
  checked = checked || leads;
  if (checked) {
    final noise = said.takeWhile((k) => k == '[unk]').length;
    said = said.sublist(noise);
    if (confidence.length > noise) confidence = confidence.sublist(noise);
  }
  final m = said.join(' ');
  final wanted = phrase.trim(), words = wanted.split(' ').length;
  final alone = m == wanted;
  if (!alone && !(leads && m.startsWith('$wanted '))) return false;
  if (alone && !checked && voiced > 2.5) return false;
  if (confidence.length < words) return false;
  return confidence.take(words).every((k) => k.$2 >= threshold);
}
