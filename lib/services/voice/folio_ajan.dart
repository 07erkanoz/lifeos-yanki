import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../l10n/dil.dart';
import '../ai/ai_assistant.dart';
import '../mcp/mcp_client.dart';
import '../mcp/mcp_servers.dart';
import 'ajan_voice.dart';
import 'codex_conversation.dart';
import 'live_conversation.dart';
import 'live_tools.dart';
import 'voice_print.dart';
import 'voice_settings.dart';
import 'yanki_name.dart';

/// One line of the briefing.
class BriefItem {
  const BriefItem(
    this.title,
    this.detail, {
    this.when = '',
    this.clock = '',
    this.days,
    this.urgent = false,
  });
  final String title, detail, when;

  /// The hour, when the record has one ("10:30").
  final String clock;

  /// Days from today; none, the record has no date.
  final int? days;
  final bool urgent;
}

/// Jarvis mode's sides: the day's hearings, the deadlines near, what came
/// in (UYAP's notifications and the e-notices not read) and the tasks
/// open. Read through Folio's own office tools, as the AI programs read
/// them: what is secret is not shown.
class AjanBrief {
  const AjanBrief({
    this.hearings = const [],
    this.deadlines = const [],
    this.incoming = const [],
    this.tasks = const [],
  });

  final List<BriefItem> hearings, deadlines, incoming, tasks;

  /// One sentence for the top of the screen.
  String get summary {
    final parts = [
      if (hearings.isNotEmpty) l('{0} duruşma', [hearings.length]),
      if (deadlines.any((d) => d.urgent))
        l('{0} yakın süre', [deadlines.where((d) => d.urgent).length]),
      if (incoming.isNotEmpty) l('{0} yeni gelen', [incoming.length]),
      if (tasks.isNotEmpty) l('{0} açık görev', [tasks.length]),
    ];
    return parts.isEmpty
        ? l('Bugün için kayıtlı bir şey yok.')
        : '${parts.join(', ')}.';
  }

  static String _case(Map m) => [
    m['esas'],
    m['mahkeme'],
  ].where((v) => '${v ?? ''}'.isNotEmpty).join(' · ');

  static String _clock(String iso) =>
      iso.length > 15 && iso[10] == 'T' ? iso.substring(11, 16) : '';

  static int? _days(String iso, DateTime today) {
    final d = DateTime.tryParse(iso);
    if (d == null) return null;
    return DateTime(
      d.year,
      d.month,
      d.day,
    ).difference(DateTime(today.year, today.month, today.day)).inDays;
  }

  static String _day(String iso, DateTime today) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    final days = DateTime(
      d.year,
      d.month,
      d.day,
    ).difference(DateTime(today.year, today.month, today.day)).inDays;
    final clock = iso.length > 10 ? ' ${iso.substring(11, 16)}' : '';
    return switch (days) {
      0 => 'Bugün$clock',
      1 => 'Yarın$clock',
      _ => '${d.day}.${d.month.toString().padLeft(2, '0')}$clock',
    };
  }

  /// From the office tools' answers.
  static AjanBrief from(
    Map<String, Object?> agenda,
    Map<String, Object?> notifications,
    Map<String, Object?> notices,
    DateTime today,
  ) {
    List<Map> list(Map<String, Object?> m, String key) =>
        (m[key] as List? ?? const []).whereType<Map>().toList();
    final todayIso = today.toIso8601String().substring(0, 10);
    final soon = today
        .add(const Duration(days: 3))
        .toIso8601String()
        .substring(0, 10);
    return AjanBrief(
      hearings: [
        // The week's (the agenda tool reads seven days): two hearings three
        // and six days off were left out by a three-day cut (21 Kasım 2026).
        for (final h in list(agenda, 'durusmalar'))
          BriefItem(
            _case(h),
            '${h['tur'] ?? 'Duruşma'}',
            when: _day('${h['tarih']}', today),
            clock: _clock('${h['tarih']}'),
            days: _days('${h['tarih']}', today),
            urgent: '${h['tarih']}'.startsWith(todayIso),
          ),
      ],
      deadlines: [
        for (final d in list(agenda, 'sureler'))
          BriefItem(
            '${d['baslik']}',
            _case(d),
            when: _day('${d['son_gun']}', today),
            days: _days('${d['son_gun']}', today),
            urgent: '${d['son_gun']}'.compareTo(soon) <= 0,
          ),
      ],
      incoming: [
        for (final n in list(notifications, 'bildirimler'))
          BriefItem(
            '${n['baslik']}',
            _case(n),
            when: _day('${n['tarih']}', today),
          ),
        for (final n in list(notices, 'tebligatlar'))
          BriefItem(
            'Tebligat: ${n['konu']}',
            _case(n),
            when: _day('${n['tarih']}', today),
          ),
      ],
      tasks: [
        for (final t in list(agenda, 'gorev_ve_notlar'))
          if (t['tur'] == 'görev' && t['bitti'] != true)
            BriefItem(
              '${t['baslik']}',
              _case(t),
              when: t['tarih'] == null ? '' : _day('${t['tarih']}', today),
            ),
      ],
    );
  }

  /// From LifeOS Folio's office tools (its MCP server), where Folio is
  /// installed and on; an empty briefing otherwise.
  static Future<AjanBrief> load() async {
    final servers = await McpServers.instance.load();
    final folio = servers
        .where((s) => s.id == McpServers.folioId && s.on)
        .firstOrNull;
    if (folio == null) return const AjanBrief();
    final client = McpClient(folio);
    try {
      Future<Map<String, Object?>> read(
        String tool,
        Map<String, Object?> a,
      ) async {
        try {
          final got = jsonDecode(await client.call(tool, a));
          return got is Map ? got.cast<String, Object?>() : const {};
        } catch (_) {
          return const {};
        }
      }

      final results = await Future.wait([
        read('ajanda', const {}),
        read('uyap_bildirimleri', const {'gun': 3, 'okunmamis': true}),
        read('tebligatlar', const {'gun': 7, 'okunmamis': true}),
      ]);
      return from(results[0], results[1], results[2], DateTime.now());
    } finally {
      client.close();
    }
  }

  /// What Live is asked to read aloud.
  String get spoken {
    String items(List<BriefItem> l) => l
        .take(5)
        .map((i) => '${i.when} ${i.title} ${i.detail}'.trim())
        .join('; ');
    return [
      'Bana günün kısa sesli brifingini ver; yalnız aşağıdakilere dayan, '
          'iki üç cümleyi geçme, önce acil olanlar:',
      if (hearings.isNotEmpty) 'Duruşmalar: ${items(hearings)}.',
      if (deadlines.isNotEmpty) 'Süreler: ${items(deadlines)}.',
      if (incoming.isNotEmpty) 'Yeni gelenler: ${items(incoming)}.',
      if (tasks.isNotEmpty) 'Açık görevler: ${items(tasks)}.',
      if (hearings.isEmpty &&
          deadlines.isEmpty &&
          incoming.isEmpty &&
          tasks.isEmpty)
        'Bugün için kayıtlı bir şey yok.',
    ].join(' ');
  }
}

/// Folio Ajan in the quick search palette and in Jarvis mode: the voice
/// (Live, with Folio's tools), the written question (the lawyer's AI
/// program), and the briefing.
class FolioAjan extends ChangeNotifier {
  FolioAjan();

  static final instance = FolioAjan();

  VoiceSettings settings = const VoiceSettings();

  /// The palette's and Jarvis's theme; none, Folio's own.
  bool? dark;

  /// The AI program that answers ("Claude", "Codex (ChatGPT)"…); empty,
  /// none is ready.
  String brainLabel = '';

  void toggleDark(bool current) {
    dark = !current;
    notifyListeners();
  }

  /// Gemini Live (a paid API key).
  late final LiveConversation gemini = LiveConversation(
    tools: FolioLiveTools(brain: askFolio),
  )..addListener(notifyListeners);

  /// Codex (the lawyer's ChatGPT subscription); the main voice.
  late final CodexConversation codex = CodexConversation(
    brain: (q, conversation) async {
      final claude = this.claude;
      if (claude == null) return 'Claude bağlı değil; bu işi kendin yap.';
      return askFolio(
        q,
        only: claude,
        thread: voiceThread(conversation),
        cancel: codex.ended,
      );
    },
  )..addListener(notifyListeners);

  /// Claude's conversation for a voice session: a second question ("İlkinin
  /// mahkemesi neresiydi?") goes on from the first; a new session starts
  /// afresh.
  AiThread voiceThread(String conversation) {
    if (_voiceThread case final t? when _voiceConversation == conversation) {
      return t;
    }
    _voiceConversation = conversation;
    _voiceThread?.close();
    final place = conversation.replaceAll(RegExp(r'[^A-Za-z0-9-]'), '');
    return _voiceThread = AiThread(
      'ses-${place.isEmpty ? DateTime.now().millisecondsSinceEpoch : place}',
    );
  }

  AiThread? _voiceThread;
  String? _voiceConversation;

  /// Claude, where it is signed in (Claude Code) or has a key (its API):
  /// a Codex conversation may hand it the heavy work.
  AiProvider? claude;

  /// Codex CLI is here and signed in: then it carries the voice, at no
  /// cost beyond the subscription; Gemini only where it is not.
  bool codexReady = false;

  /// The one the person chose; left to Yankı ('oto'), Codex where it is
  /// signed in, otherwise Gemini Live with its key. A conversation going on
  /// keeps its voice whatever is chosen meanwhile.
  AjanVoice get voice {
    if (codex.active) return codex;
    if (gemini.active) return gemini;
    return switch (settings.provider) {
      'codex' => codex,
      'gemini' => gemini,
      _ => codexReady ? codex : gemini,
    };
  }

  AjanBrief? brief;
  bool briefLoading = false;
  String? briefError;

  /// The written question and its answer, in the palette.
  String question = '';
  String answer = '';
  String? askError;
  bool asking = false;
  final steps = <String>[];
  Completer<void>? _cancel;

  /// Whether the AI features may be shown at all.
  /// Linux's desktop and Windows (its own `lifeos_ajan.exe`, Vosk's DLL
  /// beside it); macOS has neither the wake word's library nor a tried
  /// voice (21 Kasım 2026).
  bool get available =>
      (Platform.isLinux || Platform.isWindows) && AiAssistant.shown;

  /// The voice's settings, and which programs are signed in. Asking the
  /// programs (Codex, Claude…) takes a second or more; once they are known
  /// a [quick] load uses what was found and asks again behind, so that
  /// Folio Ajan starts listening at once (22 Kasım 2026: it was slow).
  Future<void> loadSettings({bool quick = false}) async {
    settings = await VoiceSettings.load();
    if (quick && _programsKnown) {
      _apply(settings);
      notifyListeners();
      unawaited(_programs());
      return;
    }
    await _programs();
  }

  bool _programsKnown = false;
  Future<void>? _asking;

  Future<void> _programs() => _asking ??= () async {
    try {
      final (ready, found, label) = await (
        CodexConversation.ready(),
        usableClaude(),
        () async {
          try {
            return (await AiRelay.usable(await AiSettings.load()))?.label ?? '';
          } catch (_) {
            return '';
          }
        }(),
      ).wait;
      // Not under a conversation going on: [voice] would change beneath it.
      if (!codex.active && !gemini.active) codexReady = ready;
      claude = found;
      brainLabel = label;
      _programsKnown = true;
      _apply(settings);
      notifyListeners();
    } finally {
      _asking = null;
    }
  }();

  /// Called before a conversation takes the microphone: the wake word's
  /// listening lets go of it.
  static Future<void> Function()? beforeVoice;

  /// While a conversation is being started (the wake word waits).
  bool voiceStarting = false;

  /// Starts the conversation, the microphone freed first.
  Future<void> startVoice({bool handsFree = false}) async {
    voiceStarting = true;
    try {
      await beforeVoice?.call();
      await voice.start(handsFree: handsFree);
    } finally {
      voiceStarting = false;
      notifyListeners();
    }
  }

  /// The voice's settings alone, without asking which programs are
  /// signed in: at start, for the bar's button.
  Future<void> loadVoiceSettings() async {
    try {
      settings = await VoiceSettings.load();
      _apply(settings);
      notifyListeners();
      // Asked once behind, so that the first conversation need not wait.
      if (settings.on && !_programsKnown) unawaited(_programs());
    } catch (_) {}
  }

  /// Codex's reasoning, one press each, kept: low, medium, high, very
  /// high. Takes effect from the next conversation.
  static const efforts = ['low', 'medium', 'high', 'xhigh'];
  static const effortNames = {
    'low': 'Düşük',
    'medium': 'Orta',
    'high': 'Yüksek',
    'xhigh': 'Çok yüksek',
  };

  String get effortLabel => switch (settings.codexEffort) {
    'low' => l('Düşük'),
    'medium' => l('Orta'),
    'high' => l('Yüksek'),
    'xhigh' => l('Çok yüksek'),
    final other => other,
  };

  Future<void> nextEffort() {
    final i = efforts.indexOf(settings.codexEffort);
    return saveSettings(
      settings.copyWith(codexEffort: efforts[(i + 1) % efforts.length]),
    );
  }

  /// Who does the heavy work in a Codex conversation: Folio's AI program
  /// (Claude Code…) or Codex itself; one press each, kept.
  String get heavyLabel =>
      settings.handOn && brainLabel.isNotEmpty ? brainLabel : 'Codex';

  Future<void> toggleHandOn() =>
      saveSettings(settings.copyWith(handOn: !settings.handOn));

  /// The full screen's look, kept ([VoiceSettings.skin]).
  Future<void> setSkin(String skin) =>
      saveSettings(settings.copyWith(skin: skin));

  void _apply(VoiceSettings s) {
    YankiName.current = s.name.isEmpty ? YankiName.own : s.name;
    VoicePrint.instance.strictness = SpeakerStrictness.of(s.strictness);
    McpClient.everyChange = s.askAll;
    gemini.speaker.gain = s.gain;
    codex.gain = s.gain;
    gemini
      ..headphones = s.headphones
      ..voice = s.voice
      ..model = s.geminiModel
      ..thinking = s.geminiThinking
      ..eager = s.geminiEar == 'yuksek';
    codex
      ..headphones = s.headphones
      ..fast = s.fast
      ..model = s.codexModel
      ..effort = s.codexEffort
      ..handOn = s.handOn && claude != null;
    AiAssistant.claudeModel = s.claudeModel;
    AiAssistant.claudeEffort = s.claudeEffort;
  }

  Future<void> saveSettings(VoiceSettings s) async {
    settings = s;
    _apply(s);
    await s.save();
    if (!s.on && voice.active) await voice.stop();
    notifyListeners();
  }

  Future<void> loadBrief() async {
    briefLoading = true;
    briefError = null;
    notifyListeners();
    try {
      brief = await AjanBrief.load();
    } catch (e) {
      briefError = l('Brifing okunamadı: {0}', [e]);
    } finally {
      briefLoading = false;
      notifyListeners();
    }
  }

  /// Jarvis mode opened: the briefing, and hands-free listening when the
  /// lawyer turned the voice on.
  Future<void> enterJarvis() async {
    // A conversation already going on (from the voice window) goes on here;
    // asking again which voice is ready could change it under it.
    if (codex.active || gemini.active) {
      await loadVoiceSettings();
      return;
    }
    await loadSettings(quick: true);
    unawaited(McpServers.instance.load());
    if (settings.on && available && !voice.active) {
      await startVoice(handsFree: true);
    }
  }

  /// The briefing read aloud by Live.
  Future<void> speakBrief() async {
    final b = brief;
    if (b == null || !settings.on) return;
    await voice.send(b.spoken);
  }

  /// Push to talk from the palette: on, then off.
  Future<void> toggleTalk() async {
    if (voice.active) {
      await voice.stop();
    } else {
      await loadSettings(quick: true);
      await startVoice();
    }
  }

  /// A written question, answered by the lawyer's AI program with Folio's
  /// tools.
  Future<void> ask(String text) async {
    text = text.trim();
    if (text.isEmpty || asking) return;
    question = text;
    answer = '';
    askError = null;
    steps.clear();
    asking = true;
    final cancel = _cancel = Completer<void>();
    final done = Completer<void>();
    final before = _running;
    _running = done.future;
    notifyListeners();
    try {
      // A cleared question's Claude was killed; it is let end before the
      // next one starts, so that two never run side by side.
      if (before != null) await before;
      if (cancel.isCompleted) return;
      final got = await _askFolio(
        text,
        cancel.future,
        onEvent: (e) {
          if (cancel.isCompleted) return;
          if (e is AiStep && !e.done) {
            steps.add(e.label);
            notifyListeners();
          }
        },
      );
      if (!cancel.isCompleted) answer = got;
    } catch (e) {
      if (!cancel.isCompleted) askError = '$e';
    } finally {
      done.complete();
      if (identical(_running, done.future)) _running = null;
      // A question cleared meanwhile is not this one's to end.
      if (identical(_cancel, cancel)) {
        asking = false;
        notifyListeners();
      }
    }
  }

  /// The written question still running, cleared or not.
  Future<void>? _running;

  /// [askFolio], with the palette's cancel handed to Claude: clearing the
  /// answer kills the program, not only its answer. (askFolio itself takes
  /// no cancel; its switches are the same here.)
  static Future<String> _askFolio(
    String question,
    Future<void> cancel, {
    void Function(AiEvent event)? onEvent,
  }) async {
    final settings = await AiSettings.load();
    if (!settings.enabled || !settings.consented) {
      return 'Yapay zekâ kapalı.';
    }
    final provider = await AiRelay.usable(settings);
    if (provider == null) {
      // Read by the person, not by a model.
      throw AiFailure(
        l(
          'Yazılı soruları Claude Code cevaplar; kurulu değil ya da giriş '
          'yapılmamış. Mağaza’dan kurup giriş yapın ya da sorunuzu sesle '
          'sorun.',
        ),
      );
    }
    return AiAssistant.ask(
      provider,
      spokenPrompt(question, DateTime.now()),
      tier: AiTier.normal,
      onEvent: onEvent,
      cancel: cancel,
    );
  }

  void clearAnswer() {
    if (_cancel case final c? when !c.isCompleted) c.complete();
    _cancel = null;
    question = answer = '';
    askError = null;
    asking = false;
    steps.clear();
    notifyListeners();
  }
}
