import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../services/voice/voice_print.dart';
import '../../services/voice/voice_settings.dart';
import 'settings_parts.dart';
import 'voice_print_dialog.dart';
import '../../services/voice/codex_conversation.dart';
import '../../services/voice/live_session.dart';
import '../../services/voice/wake_word.dart';
import '../../services/voice/yanki_name.dart';
import '../../services/desktop/autostart.dart';

import 'package:flutter/material.dart';

import '../../l10n/dil.dart';
import '../../services/ai/ai_assistant.dart';
import '../../services/ai/ai_keys.dart';
import '../../services/mcp/mcp_client.dart';
import '../../services/mcp/mcp_servers.dart';
import '../../services/voice/folio_ajan.dart';
import '../desktop/ajan_skins.dart';
import '../desktop/yanki_glass.dart';

/// The settings' sections, as the list at their side names them.
enum SettingsPart {
  genel(Icons.tune_rounded),
  ses(Icons.graphic_eq_rounded),
  zeka(Icons.auto_awesome_outlined),
  bilgisayar(Icons.desktop_windows_outlined),
  gorunum(Icons.blur_on_rounded),
  sunucular(Icons.extension_outlined);

  const SettingsPart(this.icon);
  final IconData icon;

  String get label => switch (this) {
    genel => l('Genel'),
    ses => l('Ses'),
    zeka => l('Yapay zekâ'),
    bilgisayar => l('Bilgisayar'),
    gorunum => l('Görünüm'),
    sunucular => l('MCP sunucuları'),
  };

  String get about => switch (this) {
    genel => l('Adı, dili ve bulunduğunuz şehir.'),
    ses => l('Nasıl çağrıldığı ve kimin sesini dinlediği.'),
    zeka => l('Kimin konuştuğu, kimin düşündüğü.'),
    bilgisayar => l('Bilgisayarınızda ne yapabildiği ve neyi önce sorduğu.'),
    gorunum => l('Nasıl göründüğü ve ne zaman açıldığı.'),
    sunucular => l('Kullanabildiği başka programlar.'),
  };
}

/// Yankı's settings: the voice, the wake word, the look, the keys, and the
/// MCP servers its voice and Claude have.
class YankiSettingsPage extends StatefulWidget {
  const YankiSettingsPage({
    super.key,
    required this.ajan,
    this.onClose,
    this.part = SettingsPart.genel,
  });

  /// The section shown first.
  final SettingsPart part;

  /// What the computer would answer (the keyring, autostart, `lifeos`, the
  /// programs), so that a test asks none of them.
  @visibleForTesting
  static ({bool key, bool autostart, bool? screen, List<AiStatus> programs})?
  aroundForTest;
  final FolioAjan ajan;

  /// In a window of its own (not pushed over the full screen): its close
  /// button.
  final VoidCallback? onClose;

  @override
  State<YankiSettingsPage> createState() => _YankiSettingsPageState();
}

class _YankiSettingsPageState extends State<YankiSettingsPage> {
  FolioAjan get ajan => widget.ajan;
  final _city = TextEditingController();
  final _gemini = TextEditingController();
  bool _geminiKept = false;
  List<AiStatus>? _programs;
  final _probes = <String, (int, String?)?>{};
  bool? _autostart;

  /// LifeOS's computer control (`lifeos ekran denetim`), as LifeOS says;
  /// null while asked, or when this LifeOS has no such command.
  bool? _screen;
  String? _screenError;
  CodexCatalog? _catalog;
  String? _catalogError;
  bool _sampling = false;
  late SettingsPart _part = widget.part;

  /// The looks' pictures, still.
  final _still = ValueNotifier<double>(2.4);
  late final _pose = () {
    final m = AjanMotion();
    for (var i = 0; i < 90; i++) {
      m.step(2.4 + i / 60, 1, AjanMood.speaking, .45);
    }
    return m;
  }();
  final _name = TextEditingController();

  /// What came of the name last kept, and of the Gemini key.
  String? _nameSaid, _geminiSaid;
  bool _checkingKey = false;

  @override
  void initState() {
    super.initState();
    ajan.addListener(_changed);
    Dil.current.addListener(_changed);
    McpServers.instance.addListener(_changed);
    VoicePrint.instance.addListener(_changed);
    unawaited(VoicePrint.instance.load());
    _city.text = ajan.settings.city;
    _name.text = YankiName.current;
    unawaited(McpServers.instance.load(again: true));
    unawaited(_loadCatalog());
    if (YankiSettingsPage.aroundForTest case final around?) {
      _geminiKept = around.key;
      _autostart = around.autostart;
      _screen = around.screen;
      _programs = around.programs;
      return;
    }
    unawaited(() async {
      final k = await GroqChat.key(ApiService.gemini);
      if (mounted) setState(() => _geminiKept = k != null);
    }());
    unawaited(() async {
      final on = await Autostart.isOn();
      if (mounted) setState(() => _autostart = on);
    }());
    unawaited(_readScreen());
    unawaited(() async {
      final s = await AiAssistant.statuses();
      if (mounted) setState(() => _programs = s);
    }());
  }

  @override
  void dispose() {
    ajan.removeListener(_changed);
    Dil.current.removeListener(_changed);
    McpServers.instance.removeListener(_changed);
    VoicePrint.instance.removeListener(_changed);
    // A city typed and left without Enter is kept, not lost.
    _saveCity();
    unawaited(_saveName());
    _name.dispose();
    _still.dispose();
    _city.dispose();
    _gemini.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _saveCity() {
    final city = _city.text.trim();
    if (city != ajan.settings.city) {
      unawaited(ajan.saveSettings(ajan.settings.copyWith(city: city)));
    }
  }

  /// The name typed, kept; and whether it can be heard.
  Future<void> _saveName() async {
    final typed = YankiName.clean(_name.text);
    final name = typed == YankiName.own ? '' : typed;
    if (name == ajan.settings.name) return;
    await ajan.saveSettings(ajan.settings.copyWith(name: name));
    if (!mounted) return;
    _name.text = YankiName.current;
    final missing = await WakeWord.instance.unknownWords(YankiName.current);
    final near = missing == null || missing.isEmpty
        ? const <String>[]
        : await WakeWord.instance.soundsLike(YankiName.current);
    if (!mounted) return;
    setState(
      () => _nameSaid = missing == null
          ? null
          : missing.isEmpty
          ? l('Artık “{0}” ya da “Merhaba {0}” diyerek çağırabilirsiniz.', [
              YankiName.current,
            ])
          : near.isNotEmpty
          ? l(
              '“{0}” ses tanımanın sözlüğünde yok; benzer seslerle '
              'dinlenecek. Seslenince açılmazsa yaygın bir Türkçe ad deneyin. '
              '“Yankı” her zaman geçerlidir.',
              [YankiName.current],
            )
          : l(
              '“{0}” sözcüğünü bu bilgisayardaki ses tanıma bilmiyor: bu adla '
              'kendini tanıtır ama seslenince açılmaz. Yaygın bir Türkçe ad '
              'ya da sözcük deneyin.',
              [missing.join(' ')],
            ),
    );
  }

  Future<void> _saveGemini() async {
    final v = _gemini.text.trim();
    if (v.isEmpty || _checkingKey) return;
    setState(() {
      _checkingKey = true;
      _geminiSaid = null;
    });
    // Asked of Google first: a key that does not work is said so here, not
    // in the middle of the first conversation.
    final check = await GroqChat.check(v);
    final ok =
        check != KeyCheck.refused &&
        await GroqChat.setKey(ApiService.gemini, v);
    if (ok) _gemini.clear();
    if (!mounted) return;
    setState(() {
      _checkingKey = false;
      if (ok) _geminiKept = true;
      _geminiSaid = switch (check) {
        KeyCheck.refused => l(
          'Google bu anahtarı kabul etmedi; kaydedilmedi. Anahtarı Google AI '
          'Studio’dan yeniden kopyalayın.',
        ),
        _ when !ok => l(
          'Anahtar masaüstünün anahtarlığına yazılamadı. Anahtarlık (KWallet) '
          'kapalı olabilir; açıp yeniden deneyin.',
        ),
        KeyCheck.works => l('Anahtar çalışıyor ve kaydedildi.'),
        KeyCheck.unreachable => l(
          'Kaydedildi, ama Google’a ulaşılamadığı için denenemedi.',
        ),
      };
    });
  }

  Future<void> _forgetGemini() async {
    await GroqChat.setKey(ApiService.gemini, '');
    final left = await GroqChat.key(ApiService.gemini) != null;
    if (mounted) {
      setState(() {
        _geminiKept = left;
        _geminiSaid = null;
      });
    }
  }

  /// The switch asks LifeOS itself: GUI and CLI go through one layer.
  Future<void> _readScreen() async {
    final lifeos = McpServers.which('lifeos');
    if (lifeos == null) return;
    try {
      final r = await Process.run(lifeos, ['ekran', 'denetim', '--json']);
      final json = r.exitCode == 0 ? jsonDecode('${r.stdout}') : null;
      if (mounted && json is Map) setState(() => _screen = json['on'] == true);
    } catch (_) {}
  }

  Future<void> _setScreen(bool on) async {
    final lifeos = McpServers.which('lifeos');
    if (lifeos == null) return;
    final r = await Process.run(lifeos, [
      'ekran',
      'denetim',
      on ? 'aç' : 'kapat',
    ]);
    if (!mounted) return;
    setState(
      () => _screenError = r.exitCode == 0
          ? null
          : '${r.stderr}'.trim().isEmpty
          ? '${r.stdout}'.trim()
          : '${r.stderr}'.trim(),
    );
    await _readScreen();
  }

  /// "Yalnız benim sesim" on: taught first when it was not.
  Future<void> _onlyMe(bool on) async {
    if (on && !VoicePrint.instance.taught) {
      final taught = await VoicePrintDialog.show(context);
      if (taught != true) return;
    }
    await ajan.saveSettings(ajan.settings.copyWith(onlyMe: on));
  }

  static String _openingName(String o) => switch (o) {
    'kure' => l('Küre'),
    'sessiz' => l('Penceresiz'),
    _ => l('Tam ekran'),
  };

  /// Codex's models and voices, asked of Codex itself.
  Future<void> _loadCatalog() async {
    try {
      final c = await ajan.codex.catalog().timeout(const Duration(seconds: 40));
      if (mounted) setState(() => _catalog = c);
    } catch (e) {
      if (mounted) {
        setState(
          () => _catalogError = l('Codex’in listesi alınamadı: {0}', [e]),
        );
      }
    }
  }

  Future<void> _sample() async {
    if (_sampling || ajan.voice.active) return;
    setState(() => _sampling = true);
    try {
      await ajan.codex.sample();
    } catch (_) {
    } finally {
      if (mounted) setState(() => _sampling = false);
    }
  }

  Future<void> _chooseVoice(String id) async {
    final before = _catalog;
    if (before == null) return;
    setState(
      () => _catalog = CodexCatalog(before.models, before.voices, voice: id),
    );
    try {
      await ajan.codex.chooseVoice(id);
    } catch (e) {
      if (mounted) {
        setState(() {
          _catalog = before;
          _voiceError = l('Ses değiştirilemedi: {0}', [e]);
        });
      }
    }
  }

  String? _voiceError;

  static String _effortName(String e) => switch (e) {
    'minimal' => l('En az'),
    'low' => l('Düşük'),
    'medium' => l('Orta'),
    'high' => l('Yüksek'),
    'xhigh' => l('Çok yüksek'),
    'max' => l('En yüksek'),
    final other => other,
  };

  void _save(VoiceSettings s) => unawaited(ajan.saveSettings(s));

  // ── The sections ──────────────────────────────────────────────────────

  List<Widget> _genel(VoiceSettings s) => [
    SetCard(
      children: [
        SetRow(
          l('Adı'),
          _nameSaid ??
              l(
                'Yardımcınıza kendi seçtiğiniz adı verin; “Merhaba” ile bu '
                'adı söyleyince açılır.',
              ),
          SetField(
            controller: _name,
            most: 24,
            width: 200,
            onDone: () => unawaited(_saveName()),
          ),
        ),
        SetRow(
          l('Dil'),
          l('Ekranların ve konuşmanın dili.'),
          SetSegments(
            const {'tr', 'en'}.contains(s.language) ? s.language : 'sistem',
            {'sistem': l('Sistem dili'), 'tr': 'Türkçe', 'en': 'English'},
            (v) => _save(s.copyWith(language: v)),
          ),
        ),
        SetRow(
          l('Şehir'),
          l('Hava durumu için (ör. Kadıköy/İstanbul).'),
          SetField(controller: _city, width: 200, onDone: _saveCity),
        ),
      ],
    ),
  ];

  List<Widget> _ses(VoiceSettings s) {
    final print = VoicePrint.instance;
    return [
      SetCard(
        children: [
          SetSwitch(
            l('Sesli ajan'),
            l('Kapalıyken konuşmaz ve dinlemez.'),
            s.on,
            (v) => _save(s.copyWith(on: v)),
          ),
          SetSwitch(
            l('Sesle aç'),
            s.wake && _autostart == false
                ? l(
                    'Oturum açılınca başlaması kapalı: oturumu yeniden açınca '
                    'siz açana kadar dinlemez. Görünüm bölümünden açabilirsiniz.',
                  )
                : l(
                    '“{0}”, “Merhaba {0}” ya da “{0} açıl” deyin. Bu '
                    'bilgisayarda tanınır, hiçbir şey dışarı gitmez.',
                    [YankiName.current],
                  ),
            s.wake,
            (v) => _save(s.copyWith(wake: v)),
            tone: s.wake && _autostart == false ? SetColors.warn : null,
          ),
          SetSwitch(
            l('Sesle kapat'),
            l('“Kapan”, “görüşürüz” ya da “teşekkürler” deyince kapanır.'),
            s.voiceClose,
            (v) => _save(s.copyWith(voiceClose: v)),
          ),
        ],
      ),
      SetCard(
        title: l('Sizi tanıması'),
        note: s.onlyMe
            ? l(
                'Bir kilit değildir: ses kaydınız ya da çok benzer bir ses '
                'geçebilir.',
              )
            : null,
        children: [
          SetSwitch(
            l('Yalnız benim sesim'),
            l(
              'Başkasının sözüne, televizyona ve hoparlördeki görüşmeye cevap '
              'vermez; onların “evet”i onay sayılmaz.',
            ),
            s.onlyMe,
            (v) => unawaited(_onlyMe(v)),
          ),
          SetRow(
            l('Ses izi'),
            print.old
                ? l(
                    'Eski sürümle tanıtıldı; çalışır, ama yeniden '
                    'tanıtırsanız sizi daha iyi tanır.',
                  )
                : print.taught
                ? l('Tanıtıldı. Sesiniz değiştiyse yeniden tanıtın.')
                : s.onlyMe
                ? l(
                    'Ses izi yüklenemedi. Sesinizi yeniden tanıtın ya da '
                    '“Yalnız benim sesim”i kapatın.',
                  )
                : l('Henüz tanıtılmadı. Yedi kısa cümle okursunuz.'),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (print.taught)
                  TextButton(
                    onPressed: () async {
                      await ajan.saveSettings(
                        ajan.settings.copyWith(onlyMe: false),
                      );
                      await print.forget();
                    },
                    child: Text(l('Unut')),
                  ),
                const SizedBox(width: 4),
                FilledButton.tonal(
                  onPressed: ajan.voice.active
                      ? null
                      : () => unawaited(VoicePrintDialog.show(context)),
                  child: Text(
                    print.taught ? l('Yeniden tanıt') : l('Sesimi tanıt'),
                  ),
                ),
              ],
            ),
            tone: print.old || (s.onlyMe && !print.taught)
                ? SetColors.warn
                : null,
          ),
          if (s.onlyMe)
            SetRow(
              l('Ses denetimi'),
              l(
                'Sizi sık sık tanımıyorsa “Esnek”, başkalarına da cevap '
                'veriyorsa “Sıkı” seçin.',
              ),
              SetSegments(s.strictness, {
                'esnek': l('Esnek'),
                'denge': l('Dengeli'),
                'siki': l('Sıkı'),
              }, (v) => _save(s.copyWith(strictness: v))),
            ),
        ],
      ),
      SetCard(
        title: l('Konuşması'),
        children: [
          SetRow(
            l('Konuşma sesi'),
            l('Yankı’nın sesi. Bilgisayarın ses düzeyini değiştirmez.'),
            SetSegments(s.loudness, {
              'normal': l('Normal'),
              'yuksek': l('Yüksek'),
              'cok': l('Çok yüksek'),
            }, (v) => _save(s.copyWith(loudness: v))),
          ),
        ],
      ),
      SetCard(
        title: l('Mikrofon'),
        children: [
          SetSwitch(
            l('Kulaklık kullanıyorum'),
            l('O konuşurken sözünü kesebilirsiniz.'),
            s.headphones,
            (v) => _save(s.copyWith(headphones: v)),
          ),
          SetSwitch(
            l('Duyulanları günlüğe yaz'),
            l(
              'Seslenince açılmıyorsa nedenini anlamak için duyduğu '
              'sözcükleri bu bilgisayara yazar. Kapalıyken hiçbir şey '
              'yazılmaz.',
            ),
            s.heardLog,
            (v) => _save(s.copyWith(heardLog: v)),
          ),
        ],
      ),
    ];
  }

  AiStatus? _program(AiProvider p) =>
      _programs?.where((x) => x.provider == p).firstOrNull;

  Widget? _state(AiProvider p) {
    if (_programs == null) return const SetWait();
    final at = _program(p);
    if (at == null) return null;
    return SetBadge(
      at.usable
          ? l('Hazır')
          : at.path == null
          ? l('Kurulu değil')
          : l('Oturum açık değil'),
      good: at.usable,
    );
  }

  List<Widget> _zeka(VoiceSettings s) => [
    SetCard(
      title: l('Konuşan yapay zekâ'),
      note: l('Değişiklik sonraki konuşmada geçerli olur.'),
      children: [
        SetChoice(
          title: l('Otomatik'),
          detail: l('Codex’te oturum açıksa Codex, değilse Gemini.'),
          chosen: s.provider == 'oto',
          onTap: () => _save(s.copyWith(provider: 'oto')),
        ),
        SetChoice(
          title: 'Codex',
          detail: l('ChatGPT aboneliğinizle konuşur; ayrı ücret yazmaz.'),
          chosen: s.provider == 'codex',
          onTap: () => _save(s.copyWith(provider: 'codex')),
          badge: _state(AiProvider.codex),
        ),
        SetChoice(
          title: 'Gemini Live',
          detail: l(
            'Kendi Google anahtarınızla konuşur; kullandıkça ödersiniz.',
          ),
          chosen: s.provider == 'gemini',
          onTap: () => _save(s.copyWith(provider: 'gemini')),
          badge: SetBadge(
            _geminiKept ? l('Hazır') : l('Anahtar yok'),
            good: _geminiKept,
          ),
        ),
      ],
    ),
    if (s.provider != 'gemini') _codex(s),
    if (s.provider != 'codex') _geminiCard(s),
    _claude(s),
  ];

  Widget _codex(VoiceSettings s) {
    final c = _catalog;
    final model =
        c?.models.where((m) => m.id == s.codexModel).firstOrNull ??
        c?.models.where((m) => m.isDefault).firstOrNull;
    final efforts = (model?.efforts.isNotEmpty ?? false)
        ? model!.efforts
        : const ['low', 'medium', 'high', 'xhigh'];
    Widget missing(String why) =>
        Text(why, style: const TextStyle(fontSize: 13, color: SetColors.muted));
    Widget waiting() => c == null && _catalogError == null
        ? const SetWait()
        : missing(l('Codex yok'));
    final program = _program(AiProvider.codex);
    return SetCard(
      title: 'Codex',
      note: program == null || program.usable
          ? null
          : l(
              'Kurmak için: npm i -g @openai/codex, sonra codex login ile '
              'ChatGPT hesabınızı açın.',
            ),
      children: [
        SetRow(
          l('Model'),
          _catalogError ?? l('Sesin arkasında düşünen model.'),
          c == null
              ? waiting()
              : SetMenu(s.codexModel, {
                  '': l('Varsayılan'),
                  for (final m in c.models)
                    m.id: m.isDefault
                        ? l('{0} (varsayılan)', [m.name])
                        : m.name,
                }, (v) => _save(s.copyWith(codexModel: v))),
          tone: _catalogError == null ? null : SetColors.bad,
        ),
        SetRow(
          l('Düşünmesi'),
          s.codexEffort == 'low' || s.codexEffort == 'minimal'
              ? l('En hızlısı bu; konuşma ve ekran işleri için önerilir.')
              : l(
                  'Bu ayar her adımı geciktirir. Ekran işleri hızlansın '
                  'isterseniz “Düşük” seçin.',
                ),
          SetMenu(s.codexEffort, {
            for (final e in efforts) e: _effortName(e),
          }, (v) => _save(s.copyWith(codexEffort: v))),
          tone: const {'low', 'minimal'}.contains(s.codexEffort)
              ? null
              : SetColors.warn,
        ),
        SetSwitch(
          l('Hızlı yanıt'),
          l('Öncelikli sırayı kullanır; ChatGPT kotanız daha çabuk harcanır.'),
          s.fast,
          (v) => _save(s.copyWith(fast: v)),
        ),
        SetRow(
          l('Sesi'),
          _voiceError ??
              l(
                'ChatGPT hesabınızın sesidir: burada değişince ChatGPT '
                'uygulamalarında da değişir.',
              ),
          c == null
              ? waiting()
              : c.voices.isEmpty
              ? missing(l('Okunamadı'))
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SetMenu(c.voice, {
                      for (final v in c.voices) v.id: v.name,
                    }, (v) => unawaited(_chooseVoice(v))),
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: l('Dinle'),
                      onPressed: _sampling || ajan.voice.active
                          ? null
                          : () => unawaited(_sample()),
                      icon: _sampling
                          ? const SetWait()
                          : const Icon(Icons.play_arrow_rounded),
                    ),
                  ],
                ),
          tone: _voiceError == null ? null : SetColors.bad,
        ),
      ],
    );
  }

  Widget _geminiCard(VoiceSettings s) => SetCard(
    title: 'Gemini Live',
    children: [
      SetRow(
        l('Gemini anahtarı'),
        _geminiSaid ??
            (_geminiKept
                ? l('Kayıtlı. Anahtar masaüstünün anahtarlığında durur.')
                : l(
                    'Google AI Studio’dan alınır, masaüstünün anahtarlığında '
                    'saklanır. Kullanım ücreti Google hesabınıza yazılır.',
                  )),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SetField(
                controller: _gemini,
                secret: true,
                width: 320,
                saveOutside: false,
                hint: _geminiKept ? l('•••••••• (kayıtlı)') : 'AIza…',
                onDone: () => unawaited(_saveGemini()),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton.tonal(
              onPressed: _checkingKey ? null : () => unawaited(_saveGemini()),
              child: Text(_checkingKey ? l('Deneniyor…') : l('Kaydet')),
            ),
            if (_geminiKept)
              TextButton(
                onPressed: () => unawaited(_forgetGemini()),
                child: Text(l('Unut')),
              ),
          ],
        ),
        wide: true,
      ),
      SetRow(
        l('Model'),
        l(
          'Standart model daha çabuk cevap verir; Extended Thinking zor '
          'işlerde daha iyi düşünür.',
        ),
        SetMenu(
          s.geminiModel,
          LiveSession.models,
          (v) => _save(s.copyWith(geminiModel: v)),
        ),
      ),
      if (s.geminiModel == LiveSession.thinker)
        SetRow(
          l('Düşünmesi'),
          l('Arttıkça cevap gecikir ve ücret artar.'),
          SetSegments(s.geminiThinking, {
            for (final e in const ['low', 'medium', 'high']) e: _effortName(e),
          }, (v) => _save(s.copyWith(geminiThinking: v))),
        ),
      SetRow(
        l('Sesi'),
        l('Gemini konuşurken duyulan ses.'),
        SetMenu(s.voice, {
          '': l('Varsayılan'),
          for (final v in LiveSession.voices) v: v,
        }, (v) => _save(s.copyWith(voice: v))),
      ),
      SetRow(
        l('Mikrofon duyarlılığı'),
        l(
          'Sizi duymuyorsa “Yüksek” seçin; televizyon ya da gürültü araya '
          'giriyorsa “Düşük”.',
        ),
        SetSegments(s.geminiEar, {
          'dusuk': l('Düşük'),
          'yuksek': l('Yüksek'),
        }, (v) => _save(s.copyWith(geminiEar: v))),
      ),
    ],
  );

  Widget _claude(VoiceSettings s) {
    final program = _program(AiProvider.claude);
    return SetCard(
      title: 'Claude',
      action: _state(AiProvider.claude),
      note: program == null || program.usable
          ? null
          : l(
              'Kurmak için: npm i -g @anthropic-ai/claude-code, sonra claude '
              'ile giriş yapın.',
            ),
      children: [
        SetSwitch(
          l('Ağır işleri Claude yapsın'),
          l(
            'Taslak, uzun inceleme ve araştırma Claude’a gider. Ekran işleri '
            'hiçbir zaman gitmez.',
          ),
          s.handOn,
          (v) => _save(s.copyWith(handOn: v)),
        ),
        if (s.handOn) ...[
          SetRow(
            l('Model'),
            l('Varsayılan: Claude Code’un kendi seçimi.'),
            SetMenu(s.claudeModel, {
              '': l('Varsayılan'),
              'fable': 'Fable',
              'opus': 'Opus',
              'sonnet': 'Sonnet',
              'haiku': 'Haiku',
            }, (v) => _save(s.copyWith(claudeModel: v))),
          ),
          SetRow(
            l('Eforu'),
            l('Yüksek efor daha yavaş ve pahalıdır.'),
            SetMenu(s.claudeEffort, {
              for (final e in const ['low', 'medium', 'high', 'xhigh', 'max'])
                e: _effortName(e),
            }, (v) => _save(s.copyWith(claudeEffort: v))),
          ),
        ],
      ],
    );
  }

  List<Widget> _bilgisayar(VoiceSettings s) => [
    SetCard(
      children: [
        if (_screen != null)
          SetSwitch(
            l('Bilgisayarı yönetsin'),
            _screenError ??
                l(
                  'Ekranı görür, tıklar, yazar ve uygulama açar. Masaüstü ilk '
                  'kullanımda ekranı paylaşma izni sorar.',
                ),
            _screen!,
            (v) => unawaited(_setScreen(v)),
            tone: _screenError == null ? null : SetColors.bad,
          ),
        SetSwitch(
          l('İşe başlayınca küçülsün'),
          l(
            'Bilgisayarı kullanacağı zaman tam ekrandan küreye geçer; '
            'yaptığını görürsünüz.',
          ),
          s.shrink,
          (v) => _save(s.copyWith(shrink: v)),
        ),
      ],
    ),
    SetCard(
      title: l('Onay'),
      children: [
        SetSwitch(
          l('Her değişiklikte sor'),
          l('Kapalıyken yalnız önemli işlerde sorar.'),
          s.askAll,
          (v) => _save(s.copyWith(askAll: v)),
        ),
        if (!s.askAll)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 16, 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _list(
                    l('Sormadan yapar'),
                    Icons.check_rounded,
                    SetColors.good,
                    [
                      l('Site, uygulama ve müzik açma'),
                      l('Ekranda tıklama ve yazma'),
                      l('Ses ve parlaklık'),
                      l('Ajandaya kayıt'),
                    ],
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: _list(
                    l('Önce sorar'),
                    Icons.front_hand_outlined,
                    SetColors.warn,
                    [
                      l('Silme, kurma ve güncelleme'),
                      l('Sistem ve sunucu ayarları'),
                      l('SMS, arama, ileti, dosya gönderme'),
                      l('Bilgisayarı kapatma'),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  ];

  static Widget _list(
    String title,
    IconData icon,
    Color color,
    List<String> items,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      ),
      for (final x in items)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  x,
                  style: const TextStyle(
                    fontSize: 12.5,
                    height: 1.35,
                    color: SetColors.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
    ],
  );

  List<Widget> _gorunum(VoiceSettings s) => [
    Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: LayoutBuilder(
        builder: (context, box) {
          final columns = box.maxWidth < 480 ? 2 : 4;
          const gap = 12.0;
          final width = (box.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final k in AjanSkin.values)
                _look(k, AjanSkin.of(s.skin) == k, width),
            ],
          );
        },
      ),
    ),
    SetCard(
      title: l('Açılış'),
      children: [
        SetRow(
          l('Seslenince'),
          switch (s.opening) {
            'kure' => l('Her zaman üstte duran küçük küre olarak açılır.'),
            'sessiz' => l('Pencere açılmaz; tepside ve bildirimde görünür.'),
            _ => l('Tam ekran açılır.'),
          },
          SetSegments(s.opening, {
            for (final o in VoiceSettings.openings) o: _openingName(o),
          }, (v) => _save(s.copyWith(opening: v))),
        ),
        SetSwitch(
          l('Oturum açılınca başla'),
          l('Pencere açmadan başlar ve seslenmenizi bekler.'),
          _autostart ?? false,
          (v) async {
            setState(() => _autostart = v);
            await Autostart.set(v);
          },
        ),
        SetSwitch(
          l('Sistem tepsisinde kal'),
          l('Pencere kapanınca tepside durur; oradan açılır.'),
          s.tray,
          (v) => _save(s.copyWith(tray: v)),
        ),
      ],
    ),
  ];

  /// A look, drawn as it is on the full screen.
  Widget _look(AjanSkin k, bool chosen, double width) => Semantics(
    inMutuallyExclusiveGroup: true,
    selected: chosen,
    button: true,
    label: k.label,
    excludeSemantics: true,
    onTap: () => ajan.setSkin(k.name),
    child: SizedBox(
      width: width,
      child: Material(
        color: SetColors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: chosen ? SetColors.accent : SetColors.line,
            width: chosen ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => ajan.setSkin(k.name),
          child: Column(
            children: [
              SizedBox(
                height: 86,
                child: ClipRect(
                  child: Center(
                    child: OverflowBox(
                      maxWidth: double.infinity,
                      child: RepaintBoundary(
                        child: CustomPaint(
                          size: Size(78 * k.aspect.clamp(1.0, 2.0), 78),
                          painter: k.figure(_still, _pose),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
                child: Text(
                  k.label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: chosen ? SetColors.text : SetColors.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  List<Widget> _sunucular(VoiceSettings s) => [
    SetCard(
      note: l(
        'Okuyan araçlar hiç onay istemez. Geri alınamayan ya da başkasına '
        'giden bir iş önce sorulur; “Hep izin ver” dediğiniz araçlar burada '
        'listelenir. Claude yalnız okuyan araçları kullanabilir.',
      ),
      children: [
        for (final m in McpServers.instance.all) _server(m),
        if (McpServers.instance.all.isEmpty)
          Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              l('Henüz sunucu yok.'),
              style: const TextStyle(color: SetColors.muted),
            ),
          ),
        InkWell(
          onTap: () => _edit(null),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 16, 14),
            child: Row(
              children: [
                const Icon(
                  Icons.add_rounded,
                  size: 20,
                  color: SetColors.accent,
                ),
                const SizedBox(width: 14),
                Text(
                  l('Sunucu ekle'),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: SetColors.accent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  ];

  Future<void> _probe(McpServerConfig s) async {
    setState(() => _probes[s.id] = null);
    final r = await McpClient.probe(s);
    if (mounted) setState(() => _probes[s.id] = r);
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: ThemeData.dark(useMaterial3: true).copyWith(
      scaffoldBackgroundColor: SetColors.ground,
      colorScheme: const ColorScheme.dark(
        primary: SetColors.accent,
        secondaryContainer: Color(0xFF26344E),
        onSecondaryContainer: SetColors.text,
        surface: SetColors.card,
        onSurface: SetColors.text,
      ),
      textTheme: ThemeData.dark().textTheme.apply(
        fontFamily: 'Inter',
        bodyColor: SetColors.text,
      ),
    ),
    child: Scaffold(
      body: LayoutBuilder(
        builder: (context, box) => box.maxWidth < 760
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _tabs(),
                  Expanded(child: _page(20)),
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _side(),
                  Expanded(child: _page(40)),
                ],
              ),
      ),
    ),
  );

  VoidCallback? get _close =>
      widget.onClose ??
      (Navigator.canPop(context) ? () => Navigator.pop(context) : null);

  Widget _side() => Container(
    width: 236,
    color: SetColors.side,
    padding: const EdgeInsets.fromLTRB(12, 18, 12, 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox.square(
              dimension: 52,
              child: CustomPaint(
                painter: GlassOrbPainter(
                  _still,
                  _pose,
                  pixel: 1 / MediaQuery.devicePixelRatioOf(context),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    YankiName.current,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    l('Ayarlar'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: SetColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        for (final p in SettingsPart.values) _item(p, stretch: true),
      ],
    ),
  );

  Widget _tabs() => Container(
    color: SetColors.side,
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [for (final p in SettingsPart.values) _item(p)]),
    ),
  );

  /// The chosen tab, brought into sight where the row of them is longer
  /// than the window.
  final _tab = GlobalKey();

  void _showTab() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final at = _tab.currentContext;
    if (at != null && Scrollable.maybeOf(at, axis: Axis.horizontal) != null) {
      unawaited(Scrollable.ensureVisible(at, alignment: .5));
    }
  });

  Widget _item(SettingsPart p, {bool stretch = false}) {
    final chosen = p == _part;
    if (chosen && !stretch) _showTab();
    return Padding(
      key: chosen ? _tab : null,
      padding: stretch
          ? const EdgeInsets.only(bottom: 4)
          : const EdgeInsets.only(right: 4),
      child: Semantics(
        selected: chosen,
        button: true,
        child: Material(
          color: chosen ? SetColors.raised : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _part = p),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                mainAxisSize: stretch ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  Icon(
                    p.icon,
                    size: 19,
                    color: chosen ? SetColors.accent : SetColors.muted,
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      p.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: chosen
                            ? SetColors.text
                            : const Color(0xFFC3CFDF),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _page(double side) {
    final s = ajan.settings;
    return ListView(
      // Each section from its own top.
      key: ValueKey(_part),
      padding: EdgeInsets.fromLTRB(side, 26, side, 32),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              _part.label,
                              style: const TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _part.about,
                            style: const TextStyle(
                              fontSize: 13.5,
                              color: SetColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_close case final close?)
                      IconButton(
                        tooltip: l('Kapat'),
                        onPressed: close,
                        icon: const Icon(Icons.close_rounded),
                      ),
                  ],
                ),
                const SizedBox(height: 24),
                ...switch (_part) {
                  SettingsPart.genel => _genel(s),
                  SettingsPart.ses => _ses(s),
                  SettingsPart.zeka => _zeka(s),
                  SettingsPart.bilgisayar => _bilgisayar(s),
                  SettingsPart.gorunum => _gorunum(s),
                  SettingsPart.sunucular => _sunucular(s),
                },
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _server(McpServerConfig m) {
    final probe = _probes[m.id];
    final probing = _probes.containsKey(m.id) && probe == null;
    final said = probe == null
        ? null
        : probe.$2 == null
        ? l('{0} araç', [probe.$1])
        : l('Yanıt yok: {0}', [probe.$2]);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 16, 12),
      child: Row(
        children: [
          Icon(
            m.builtIn ? Icons.verified_outlined : Icons.extension_outlined,
            color: SetColors.accent,
            size: 20,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  m.builtIn ? m.name : '${m.name}  ·  ${m.prefix}…',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  m.command.isEmpty
                      ? l(
                          'Bu bilgisayarda bulunamadı. Kuruluysa Yankı’yı '
                          'yeniden açın; olmazsa “Sunucu ekle” ile programın '
                          'yolunu verin.',
                        )
                      : [m.command, ...m.args].join(' '),
                  style: const TextStyle(
                    fontFamily: 'JetBrainsMono',
                    fontSize: 11.5,
                    color: SetColors.muted,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                if (m.allowed.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        Text(
                          l('Sormadan:'),
                          style: const TextStyle(
                            fontSize: 12,
                            color: SetColors.muted,
                          ),
                        ),
                        for (final t in m.allowed.toList()..sort())
                          InputChip(
                            label: Text(
                              t,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            visualDensity: VisualDensity.compact,
                            tooltip: l('Yeniden onay iste'),
                            onDeleted: () =>
                                McpServers.instance.setAllowed(m.id, t, false),
                          ),
                      ],
                    ),
                  ),
                if (said != null || probing)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      probing ? l('Deneniyor…') : said!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: probe?.$2 == null
                            ? SetColors.good
                            : SetColors.bad,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: l('Dene'),
            onPressed: probing || m.command.isEmpty ? null : () => _probe(m),
            icon: const Icon(Icons.play_circle_outline_rounded),
          ),
          if (!m.builtIn) ...[
            IconButton(
              tooltip: l('Düzenle'),
              onPressed: () => _edit(m),
              icon: const Icon(Icons.edit_outlined),
            ),
            IconButton(
              tooltip: l('Sil'),
              onPressed: () => _remove(m),
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ],
          const SizedBox(width: 6),
          SetToggle(
            value: m.on && m.command.isNotEmpty,
            onChanged: m.command.isEmpty
                ? null
                : (v) => McpServers.instance.setOn(m.id, v),
          ),
        ],
      ),
    );
  }

  Future<void> _remove(McpServerConfig m) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l('{0} silinsin mi?', [m.name])),
        content: Text(l('Yankı bu sunucunun araçlarını artık kullanmaz.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(l('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(l('Sil')),
          ),
        ],
      ),
    );
    if (yes == true) await McpServers.instance.remove(m.id);
  }

  Future<void> _edit(McpServerConfig? m) async {
    final got = await showDialog<McpServerConfig>(
      context: context,
      builder: (_) => _ServerDialog(server: m),
    );
    if (got == null) return;
    await McpServers.instance.put(got);
    unawaited(_probe(got));
  }
}

/// A server added or changed: its id, name, command line, environment.
class _ServerDialog extends StatefulWidget {
  const _ServerDialog({this.server});
  final McpServerConfig? server;

  @override
  State<_ServerDialog> createState() => _ServerDialogState();
}

class _ServerDialogState extends State<_ServerDialog> {
  late final _id = TextEditingController(text: widget.server?.id ?? '');
  late final _name = TextEditingController(text: widget.server?.name ?? '');
  late final _command = TextEditingController(
    text: widget.server == null
        ? ''
        : [
            widget.server!.command,
            ...widget.server!.args,
          ].map(_quote).join(' '),
  );
  late final _env = TextEditingController(
    text: [
      for (final e in (widget.server?.env ?? const {}).entries)
        '${e.key}=${e.value}',
    ].join('\n'),
  );
  late bool _approve = widget.server?.approve ?? true;
  String? _error;

  static String _quote(String a) =>
      a.isEmpty || a.contains(RegExp(r'''[\s"']''')) ? '"$a"' : a;

  /// A command line split as a shell would, quotes kept together.
  static List<String> split(String line) {
    final out = <String>[];
    final b = StringBuffer();
    String? q;
    var any = false;
    for (final ch in line.split('')) {
      if (q != null) {
        if (ch == q) {
          q = null;
        } else {
          b.write(ch);
        }
      } else if (ch == '"' || ch == "'") {
        q = ch;
        any = true;
      } else if (ch.trim().isEmpty) {
        if (b.isNotEmpty || any) out.add(b.toString());
        b.clear();
        any = false;
      } else {
        b.write(ch);
      }
    }
    if (b.isNotEmpty || any) out.add(b.toString());
    // No shell runs the command: "~/Belgeler" is made the home folder here,
    // as a shell would.
    final home = Platform.environment['HOME'] ?? '';
    return [
      for (final w in out)
        home.isNotEmpty && (w == '~' || w.startsWith('~/'))
            ? '$home${w.substring(1)}'
            : w,
    ];
  }

  void _save() {
    final id = _id.text.trim().toLowerCase();
    final parts = split(_command.text.trim());
    if (!McpServerConfig.validId(id)) {
      return setState(
        () => _error = l(
          'Kısa ad küçük harfle başlamalı; yalnız a-z, 0-9 ve _ (2-24).',
        ),
      );
    }
    if (id == McpServers.folioId || id == McpServers.lifeosId) {
      return setState(() => _error = l('Bu ad LifeOS’a ayrılmış.'));
    }
    if (widget.server == null &&
        McpServers.instance.all.any((s) => s.id == id)) {
      return setState(() => _error = l('Bu adla bir sunucu var.'));
    }
    if (parts.isEmpty) return setState(() => _error = l('Komut boş.'));
    final env = <String, String>{};
    for (final l in _env.text.split('\n')) {
      final i = l.indexOf('=');
      if (i > 0) env[l.substring(0, i).trim()] = l.substring(i + 1).trim();
    }
    Navigator.pop(
      context,
      McpServerConfig(
        id: id,
        name: _name.text.trim().isEmpty ? id : _name.text.trim(),
        command: parts.first,
        args: parts.skip(1).toList(),
        env: env,
        on: widget.server?.on ?? true,
        approve: _approve,
        allowed: widget.server?.allowed ?? const {},
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: SetColors.card,
    title: Text(
      widget.server == null ? l('MCP sunucusu ekle') : l('Sunucuyu düzenle'),
    ),
    content: SizedBox(
      width: 520,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _id,
            enabled: widget.server == null,
            decoration: InputDecoration(
              labelText: l('Kısa ad'),
              helperText: l('Araçların öneki olur: github → github_…'),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            decoration: InputDecoration(labelText: l('Görünen ad')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _command,
            style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 13),
            decoration: InputDecoration(
              labelText: l('Komut'),
              hintText: l(
                'npx -y @modelcontextprotocol/server-filesystem ~/Belgeler',
              ),
              helperText: l(
                'Standart giriş/çıkışla (stdio) konuşan bir MCP sunucusu.',
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _env,
            minLines: 2,
            maxLines: 4,
            style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 13),
            decoration: InputDecoration(
              labelText: l('Ortam değişkenleri (isteğe bağlı)'),
              hintText: 'GITHUB_TOKEN=…',
              helperText: l(
                'Her satıra bir AD=değer. mcp.json dosyasında saklanır.',
              ),
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _approve,
            onChanged: (v) => setState(() => _approve = v),
            title: Text(l('Değişiklik yapan araçlar için onay iste')),
          ),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: SetColors.bad)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(l('Vazgeç')),
      ),
      FilledButton(onPressed: _save, child: Text(l('Kaydet'))),
    ],
  );
}
