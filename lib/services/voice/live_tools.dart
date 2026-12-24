import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../ai/ai_keys.dart';
import 'ajan_tools.dart';
import 'general_tools.dart';
import 'tool_search.dart';

/// What Live may call, and what answers it.
abstract class LiveToolBox {
  /// The declarations for a new session: what this conversation needs now.
  Future<List<Map<String, Object?>>> declarations();

  /// [name] run with [args]; [question] is what the lawyer last said.
  Future<Map<String, Object?>> call(
    String name,
    Map<String, Object?> args, {
    String question = '',
  });

  /// Written into a new session after the conversation's lines: the last
  /// summaries, so that "that decision" still means something.
  String get remembered => '';

  /// What the summaries cost, dollars.
  double get spent => 0;

  /// Pictures the last calls gave, as data URLs, taken once.
  List<String> takeImages() => const [];

  /// The conversation is over ([ToolHost.conversationEnded]).
  void conversationEnded() {}
}

/// Folio's own tools for Live, the way AvukatOS Asistan (`canli_araclar.dart`)
/// keeps the cost down, since Live re-bills every declaration every turn:
///
/// - Only the core tools are declared; the rest are found with
///   [findTool] (on this computer, free) and run with [runTool]. A tool
///   found and run in a conversation is declared in its next sessions.
/// - A long answer is summarized by Gemini Flash for the question asked;
///   Live sees the summary and a `metin_id`, the whole is kept here and
///   asked with [askText], word for word.
/// - Heavier work (a draft, a long reading) goes to the lawyer's AI program
///   ([brainTool]).
///
/// The tools are Folio's MCP tools run in Folio itself ([ToolHost]),
/// the same the AI panel's API services use: Folio's data, within the
/// lawyer's rights, secret notes hidden.
class FolioLiveTools implements LiveToolBox {
  FolioLiveTools({
    required this.brain,
    Future<ToolHost> Function()? host,
    Future<String> Function(String prompt, int most)? flash,
  }) : _host = host ?? _here,
       _flashOverride = flash;

  static Future<ToolHost> _here() async => AjanToolHost.open();

  final Future<String> Function(String question) brain;
  final Future<ToolHost> Function() _host;
  final Future<String> Function(String prompt, int most)? _flashOverride;

  static const findTool = 'arac_bul',
      runTool = 'arac_calistir',
      askText = 'metinde_sor',
      brainTool = 'folio_ajan_sor';

  /// Declared in every session.
  static const core = {
    'ajanda',
    'tebligatlar',
    'uyap_bildirimleri',
    'dosyalar',
    'dosya_ara',
    'dosya_sec',
    'dosya_bilgisi',
    'dosya_evraklari',
    'evrak_oku',
    'mevzuat_madde',
    'karar_ara',
    'sure_hesapla',
    'tebligat_oku',
    'ajanda_ekle',
    'not_ekle',
    ...AjanGeneralTools.names,
    ...lifeosCore,
  };

  /// LifeOS's own apps (`lifeos mcp sun`, 21.12.2026) a voice is asked for
  /// most: the agenda without Folio, the phone, İleti, "telefonumu bul".
  /// The rest of them (TV, the cast, files to a nearby device…) are found
  /// with [findTool]. Declared only when the LifeOS server lists them.
  static const lifeosCore = {
    // "Bilgisayarın durumu nasıl" (24.12.2026): the rules name these, none
    // was declared, the search did not find them, and Yankı said it had no
    // tools at all.
    'lifeos_doctor',
    'lifeos_processes',
    'lifeos_printers',
    'lifeos_lifeos_read',
    'lifeos_agenda',
    'lifeos_agenda_add',
    'lifeos_phone_dial',
    'lifeos_phone_call_control',
    'lifeos_phone_messages',
    'lifeos_phone_sms',
    'lifeos_chat_write',
    'lifeos_nearby_ring',
    // The computer itself, the screen as LifeOS lists it: looking each one
    // up with [findTool] first made every step a turn longer.
    'lifeos_app_open',
    'lifeos_windows',
    'lifeos_screen_elements',
    'lifeos_screen_shot',
    'lifeos_screen_click',
    'lifeos_screen_type',
    'lifeos_screen_key',
    'lifeos_screen_scroll',
    'lifeos_screen_batch',
  };

  /// The screen's answers are given as they are: a summary loses the
  /// numbers its elements are reached by, and takes a second or two.
  static bool _asItIs(String name) =>
      name.contains('screen_') || name.endsWith('app_open');
  static const _mostOfScreen = 12000;

  /// Put before the lawyer in the AI panel: there is no panel here.
  static const _panelOnly = {'bulgu_oner', 'taslak_oner'};

  static const _summaryOver = 2500,
      _keptAsIs = 600,
      _mostPromoted = 8,
      _mostAdded = 15;
  static const flashModel = 'gemini-3.8-flash';

  ToolHost? _ready;
  Map<String, Map<String, Object?>>? _all;
  final _promoted = <String>{};
  final _texts = <String, (String, String)>{};
  final _summaries = <String>[];
  int _textCount = 0;
  double _spent = 0;

  @override
  double get spent => _spent;

  @override
  void conversationEnded() => _ready?.conversationEnded();

  /// [again]: asked anew for a new session; a server that was late or
  /// turned on since has its tools then (each keeps its own list).
  Future<Map<String, Map<String, Object?>>> _tools({bool again = false}) async {
    if (_all case final all? when !again) return all;
    final host = _ready ??= await _host();
    return _all = {
      for (final t in await host.tools())
        if (!_panelOnly.contains(t['name'])) '${t['name']}': t,
    };
  }

  static Map<String, Object?> _declare(Map<String, Object?> t) => {
    'name': t['name'],
    'description': '${t['description'] ?? ''}',
    'parametersJsonSchema':
        t['inputSchema'] ??
        {'type': 'object', 'properties': <String, Object?>{}},
  };

  @override
  Future<List<Map<String, Object?>>> declarations() async {
    final all = await _tools(again: true);
    // A small server the person added is at hand whole; a large one's tools
    // are found, as Folio's and LifeOS's are.
    final added = [
      for (final t in all.values)
        if (t[AjanToolHost.added] == true) '${t['name']}',
    ];
    final whole = added.length <= _mostAdded ? added.toSet() : const <String>{};
    return [
      for (final t in all.values)
        if (core.contains(t['name']) ||
            _promoted.contains(t['name']) ||
            whole.contains(t['name']))
          _declare(t),
      _find(all),
      _run,
      _ask,
      _brain,
    ];
  }

  @override
  String get remembered => _summaries.isEmpty
      ? ''
      : '\n\nSon araç özetleri (metin_id ile asılları sorulabilir):\n'
            '${_summaries.join('\n')}';

  /// What may be found, by whose it is, for the description of [findTool].
  static String _map(Map<String, Map<String, Object?>> all) {
    final groups = <String, List<String>>{};
    for (final e in all.entries) {
      if (core.contains(e.key)) continue;
      (groups['${e.value[AjanToolHost.server] ?? 'Diğer'}'] ??= []).add(e.key);
    }
    return [for (final g in groups.entries) '${g.key}: ${g.value.join(', ')}']
        .join('. ');
  }

  Map<String, Object?> _find(Map<String, Map<String, Object?>> all) => {
    'name': findTool,
    'description':
        'Bilgisayarda sana hemen gösterilenlerden çok daha fazla araç var '
        '(${all.length} tane). Elindekilerle yapamadığın bir istekte '
        '"yapamam" ya da "aracım yok" demeden ÖNCE bunu çağır: ihtiyacı kendi '
        'sözlerinle yaz; uygun araçları (ad, '
        'açıklama, parametreler) döndürür, sonra $runTool ile çalıştır. Adını '
        'zaten biliyorsan aramadan $runTool ile çalıştır. '
        'Bulunabilecek araçlar: ${_map(all)}.',
    'parametersJsonSchema': {
      'type': 'object',
      'properties': {
        'ihtiyac': {
          'type': 'string',
          'description': 'ne gerekiyor, ör. "icra dosyasında kasa durumu"',
        },
      },
      'required': ['ihtiyac'],
    },
  };

  static const _run = {
    'name': runTool,
    'description': '$findTool ile bulunan bir aracı çalıştırır.',
    'parametersJsonSchema': {
      'type': 'object',
      'properties': {
        'ad': {'type': 'string', 'description': '$findTool’un verdiği ad'},
        'argumanlar': {
          'type': 'string',
          'description': 'JSON nesnesi, ör. {"ifade": "2024/512"}',
        },
      },
      'required': ['ad'],
    },
  };

  static const _ask = {
    'name': askText,
    'description':
        'Özetlenmiş bir araç sonucunun ASLINA soru sorar (tarih, tutar, '
        'ifade, gerekçe…): cevap asıldan, ilgili cümleler aynen alıntılanarak '
        'gelir. Özette olmayan bir ayrıntıyı ASLA tahmin etme, bunu çağır.',
    'parametersJsonSchema': {
      'type': 'object',
      'properties': {
        'metin_id': {'type': 'string'},
        'soru': {'type': 'string'},
      },
      'required': ['metin_id', 'soru'],
    },
  };

  static const _brain = {
    'name': brainTool,
    'description':
        'Ağır işler için avukatın yapay zekâ programına (Claude Code, Codex, '
        'Antigravity ya da API) sorar: dilekçe ya da belge taslağı, birçok '
        'evrakı okuyup değerlendirme, uzun hukuki inceleme. Kısa sorular için '
        'önce araçları kullan; bu birkaç dakika sürebilir. Ekrana '
        'dokunamaz: site ya da uygulama açma, tıklama, yazma ve ayar için '
        'kullanma.',
    'parametersJsonSchema': {
      'type': 'object',
      'properties': {
        'soru': {
          'type': 'string',
          'description': 'Avukatın isteği, gerekli bütün ayrıntıyla.',
        },
      },
      'required': ['soru'],
    },
  };

  @override
  Future<Map<String, Object?>> call(
    String name,
    Map<String, Object?> args, {
    String question = '',
  }) async {
    switch (name) {
      case findTool:
        return found('${args['ihtiyac'] ?? ''}', await _tools());
      case runTool:
        return _runFound(args, question);
      case askText:
        return _askKept(args);
      case brainTool:
        final answer = await brain('${args['soru'] ?? ''}');
        return _shorten('Yapay zekâ programının cevabı', answer, question);
    }
    final all = await _tools();
    if (!all.containsKey(name)) {
      return {'hata': 'böyle bir araç yok; önce $findTool ile ara'};
    }
    return _answered(name, await _ready!.call(name, args), question);
  }

  static String _cut(String s, int n) =>
      s.length > n ? '${s.substring(0, n)}…' : s;

  /// A long answer the summary failed for: its start, at most 4000
  /// characters. Texts between [_summaryOver] and 4000 are given whole;
  /// a fixed cut threw for them (RangeError).
  static String unsummarized(String text) =>
      text.length <= 4000 ? text : '${text.substring(0, 4000)}\n…[kısaltıldı]';

  static Map<String, String> _parameters(Map<String, Object?> t) {
    final schema = (t['inputSchema'] as Map?) ?? const {};
    final props = ((schema['properties'] as Map?) ?? const {})
        .cast<String, Object?>();
    final needed = {
      for (final r in schema['required'] as List? ?? const []) '$r',
    };
    return {
      for (final e in props.entries)
        '${e.key}${needed.contains(e.key) ? ' (zorunlu)' : ''}':
            '${(e.value as Map?)?['type'] ?? 'string'}'
            '${(e.value as Map?)?['description'] == null ? '' : ' — ${_cut('${(e.value as Map)['description']}', 90)}'}',
    };
  }

  /// The tools that fit [need], best first ([ToolSearch]).
  static Map<String, Object?> found(
    String need,
    Map<String, Map<String, Object?>> all,
  ) {
    final fit = ToolSearch.best(need, all.values);
    if (fit.isEmpty) {
      return {
        'sonuc':
            'bu sözlerle uygun araç bulunamadı; aşağıdaki adlardan uyanı '
            '$runTool ile çalıştır ya da başka sözlerle yeniden ara',
        'araclar': _map(all),
      };
    }
    return {
      'araclar': [
        for (final t in fit)
          {
            'ad': t['name'],
            'aciklama': _cut('${t['description'] ?? ''}', 300),
            'parametreler': _parameters(t),
          },
      ],
      'not': 'Uygun olanı $runTool ile çalıştır (argumanlar JSON).',
    };
  }

  Future<Map<String, Object?>> _runFound(
    Map<String, Object?> args,
    String question,
  ) async {
    final all = await _tools();
    final name = '${args['ad'] ?? ''}'.trim();
    final t = all[name];
    if (t == null) {
      return {'hata': 'böyle bir araç yok; önce $findTool ile ara'};
    }
    final Map<String, Object?> given;
    final raw = args['argumanlar'];
    try {
      given = raw is Map
          ? raw.cast<String, Object?>()
          : raw == null || '$raw'.trim().isEmpty
          ? <String, Object?>{}
          : (jsonDecode('$raw') as Map).cast<String, Object?>();
    } catch (_) {
      return {
        'hata': 'argumanlar geçerli bir JSON nesnesi değil',
        'parametreler': _parameters(t),
      };
    }
    final schema = (t['inputSchema'] as Map?) ?? const {};
    final missing = [
      for (final r in schema['required'] as List? ?? const [])
        if ('${given['$r'] ?? ''}'.trim().isEmpty) '$r',
    ];
    if (missing.isNotEmpty) {
      return {
        'hata': 'eksik parametre: ${missing.join(', ')}',
        'parametreler': _parameters(t),
      };
    }
    _promoted
      ..remove(name)
      ..add(name);
    while (_promoted.length > _mostPromoted) {
      _promoted.remove(_promoted.first);
    }
    return _answered(name, await _ready!.call(name, given), question);
  }

  Future<Map<String, Object?>> _answered(
    String name,
    String out,
    String question,
  ) async {
    _images.addAll(_ready!.takeImages());
    return _asItIs(name)
        ? {'sonuc': _cut(out, _mostOfScreen)}
        : _shorten(name, out, question);
  }

  final _images = <String>[];

  @override
  List<String> takeImages() {
    final out = [..._images];
    _images.clear();
    return out;
  }

  String _keep(String title, String text) {
    final id = 'm${++_textCount}';
    _texts[id] = (title, text);
    while (_texts.length > 12) {
      _texts.remove(_texts.keys.first);
    }
    return id;
  }

  /// A long answer kept whole here and summarized for Live.
  Future<Map<String, Object?>> _shorten(
    String title,
    String text,
    String question,
  ) async {
    if (text.length <= _keptAsIs) return {'sonuc': text};
    final id = _keep(title, text);
    if (text.length <= _summaryOver) return {'sonuc': text, 'metin_id': id};
    try {
      final summary = await _flash(
        'Avukatın sorusu: "${question.isEmpty ? '(belirtilmedi)' : question}"\n'
        'Kaynak: $title\n\nÇıktı:\n$text\n\n'
        'Bu çıktıyı, avukatın sorusunu cevaplamaya yetecek şekilde Türkçe '
        'özetle: en çok 150 kelime; tarih, esas/karar no, tutar, ad ve '
        'süreleri AYNEN koru; çıktıda olmayan hiçbir bilgi ekleme; soruyla '
        'ilgisiz kısımları at. Soruyla ilgili bilgi yoksa bunu açıkça yaz.',
        600,
      );
      _summaries.add('$title [$id]: ${_cut(summary, 500)}');
      while (_summaries.length > 3) {
        _summaries.removeAt(0);
      }
      return {
        'ozet': summary,
        'metin_id': id,
        'not':
            'Bu bir ÖZET; aslı saklı. Ayrıntı için $askText (metin_id ile). '
            'Özette olmayanı tahmin etme.',
      };
    } catch (_) {
      return {'sonuc': unsummarized(text), 'metin_id': id};
    }
  }

  Future<Map<String, Object?>> _askKept(Map<String, Object?> args) async {
    final kept = _texts['${args['metin_id'] ?? ''}'.trim()];
    if (kept == null) {
      return {'hata': 'metin bulunamadı; metin_id araç sonucunda yazar'};
    }
    try {
      return {
        'cevap': await _flash(
          'Kaynak: ${kept.$1}\n\n${kept.$2}\n\nSoru: ${args['soru'] ?? ''}\n\n'
          'Yalnız bu metne dayanarak Türkçe cevapla. İlgili cümleleri tırnak '
          'içinde AYNEN alıntıla; tarih, tutar, esas/karar no ve adları '
          'değiştirme. Metinde yoksa "metinde yok" de, tahmin etme.',
          1200,
        ),
      };
    } catch (e) {
      return {'hata': 'okunamadı: $e'};
    }
  }

  // Gemini 3.8 Flash, dollars a million tokens; twice that from 2027.
  static bool get _dearer => !DateTime.now().isBefore(DateTime(2027));
  static double get _flashIn => _dearer ? 1.50 : 0.75;
  static double get _flashOut => _dearer ? 7.50 : 3.75;

  Future<String> _flash(String prompt, int most) async {
    if (_flashOverride case final f?) return f(prompt, most);
    final key = await GroqChat.key(ApiService.gemini);
    if (key == null) throw StateError('Gemini anahtarı yok');
    final client = HttpClient();
    try {
      final request = await client.postUrl(
        Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/'
          '$flashModel:generateContent',
        ),
      );
      request.headers
        ..set('x-goog-api-key', key)
        ..contentType = ContentType.json;
      request.write(
        jsonEncode({
          'contents': [
            {
              'role': 'user',
              'parts': [
                {'text': prompt},
              ],
            },
          ],
          // A summary needs no thought; thinking is billed as output.
          'generationConfig': {
            'temperature': 0.1,
            'maxOutputTokens': most,
            'thinkingConfig': {'thinkingLevel': 'low'},
          },
        }),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 60),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        throw HttpException('Gemini ${response.statusCode}');
      }
      final json = jsonDecode(body) as Map;
      final usage = json['usageMetadata'];
      if (usage is Map) {
        int n(Object? v) => (v as num?)?.toInt() ?? 0;
        final input = n(usage['promptTokenCount']);
        final output =
            n(usage['candidatesTokenCount']) + n(usage['thoughtsTokenCount']);
        _spent += (input * _flashIn + output * _flashOut) / 1e6;
        unawaited(AiUsage.add(ApiService.gemini, input: input, output: output));
      }
      final parts =
          ((((json['candidates'] as List?)?.firstOrNull as Map?)?['content']
                  as Map?)?['parts']
              as List?) ??
          const [];
      final text = parts
          .whereType<Map>()
          .where((p) => p['thought'] != true)
          .map((p) => '${p['text'] ?? ''}')
          .join()
          .trim();
      if (text.isEmpty) throw StateError('boş cevap');
      return text;
    } finally {
      client.close();
    }
  }
}

/// Only the AI program, through one tool: when Folio's own tools are not
/// to be given (tests, the trial window).
class BrainOnlyTools implements LiveToolBox {
  BrainOnlyTools(this.brain);
  final Future<String> Function(String question) brain;

  @override
  Future<List<Map<String, Object?>>> declarations() async => const [
    FolioLiveTools._brain,
  ];

  @override
  Future<Map<String, Object?>> call(
    String name,
    Map<String, Object?> args, {
    String question = '',
  }) async => name == FolioLiveTools.brainTool
      ? {'sonuc': await brain('${args['soru'] ?? ''}')}
      : {'hata': 'Bu araç yok: $name'};

  @override
  List<String> takeImages() => const [];

  @override
  void conversationEnded() {}

  @override
  String get remembered => '';

  @override
  double get spent => 0;
}
