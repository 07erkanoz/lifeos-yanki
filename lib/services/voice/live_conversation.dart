import 'dart:async';
import 'dart:convert';

import '../../l10n/dil.dart';

import 'package:flutter/foundation.dart';

import '../ai/ai_keys.dart';
import 'ajan_tools.dart';
import 'ajan_voice.dart';
import 'live_audio.dart';
import 'live_session.dart';
import 'live_tools.dart';
import 'live_usage.dart';
import 'ajan_approval.dart';
import 'speaker_guard.dart';
import 'speech_gate.dart';
import 'yanki_name.dart';

enum LiveState {
  /// The microphone is shut.
  off,

  /// Hands free: the microphone is open but its sound stays here until
  /// someone begins to speak.
  waiting,
  connecting,
  listening,
  thinking,

  /// The brain (Claude Code, Codex, Antigravity or an API) is at work.
  working,
  speaking,
}

class LiveLine {
  LiveLine(this.who, this.text);

  /// `avukat`, `ajan` or `bilgi`.
  final String who;
  String text;
}

/// "21 Kasım 2026 Cumartesi, saat 09:05".
String ajanToday(DateTime now) {
  const days = [
    'Pazartesi',
    'Salı',
    'Çarşamba',
    'Perşembe',
    'Cuma',
    'Cumartesi',
    'Pazar',
  ];
  const months = [
    'Ocak',
    'Şubat',
    'Mart',
    'Nisan',
    'Mayıs',
    'Haziran',
    'Temmuz',
    'Ağustos',
    'Eylül',
    'Ekim',
    'Kasım',
    'Aralık',
  ];
  final hm =
      '${now.hour.toString().padLeft(2, '0')}:'
      '${now.minute.toString().padLeft(2, '0')}';
  return '${now.day} ${months[now.month - 1]} ${now.year} '
      '${days[now.weekday - 1]}, saat $hm';
}

/// LifeOS Folio's tools, where Folio is installed: the lawyer's cases.
String ajanFolio() =>
    'Dosya, müvekkil, duruşma, süre, ajanda, tebligat, UYAP, evrak, karar '
    've mevzuat araçları varsa LifeOS Folio’nundur (kullanıcı avukattır): '
    'bu sorularda yalnız onlara dayan. UYAP’tan güncel bilgi '
    '(uyap_guncelle) alabilir, inmemiş evrakı indirebilir (evrak_indir) ve '
    'e-tebligatın metnini okuyabilirsin (tebligat_oku); bunlar biraz '
    'sürer, beklerken “UYAP’tan alıyorum” de. Elektronik tebligatlar '
    'UETS’ten gelir. Gelmiş bir şey sorulursa önce Folio’nun aldığına bak '
    '(tebligatlar), açıkça yoklaman istenirse uyap_guncelle ile tazele. '
    'Folio UYAP’a bağlı değilse Folio kendi penceresinde e-imza PIN’ini '
    'ister: kullanıcıya “Folio’da e-imza PIN’inizi girin” de; PIN’i sesli '
    'isteme. Süreyi söylerken adını ve son gününü tarihiyle söyle; '
    'onaylanmamışsa denetlenmesi gerektiğini belirt. Evrak listesi '
    'sayfalıdır ve en yeniden eskiye gelir: aradığını “ara” ile bul.';

/// What the voice may do beyond reading, and how. It asked before every
/// step until 0.2.2 and was of no use so (24.12.2026): what can be undone is
/// done at once, and the few things that cannot, or that reach someone else,
/// are asked by the tool itself ([McpClient.asks]).
String ajanWrites() =>
    'Kullanıcı bir şey istediyse onay sorma, hemen yap ve ne yaptığını tek '
    'cümleyle söyle: site, uygulama, müzik ya da pencere açma, ekranda '
    'çalışma, ses, parlaklık, ajandaya kayıt ve not böyledir. Geri '
    'alınamayan ya da başkasına giden işlerde (silme, kaldırma, kurma, '
    'güncelleme, sistem ayarı, SMS, arama, ileti, dosya gönderme, kapatma) '
    'araç onayı kendisi ister: ne yapacağını alıcısı ve metniyle söyleyip '
    'aracı hemen çağır, ayrıca “yapayım mı?” diye sorma; araç kullanıcının '
    '“evet” demesini bekler. Onaylanmazsa ısrar etme. İstenmeyen hiçbir '
    'şeyi kendiliğinden ekleme, silme ya da gönderme. '
    'Ajandaya görev ya da süre ajanda_ekle, not not_ekle, dosya notu '
    'dosya_notu_ekle iledir. lifeos_ '
    'ile başlayan araçlar LifeOS Linux’undur: bilgisayarın kendisi '
    '(sorunlar, e-imza kartı ve okuyucusu, yazıcı, servisler) ve '
    '~/.ssh/config’teki sunucular; bilgisayar ve sunucu sorularında onlara '
    'bak. Bu bilgisayarın LifeOS uygulamaları da onlardadır: ajanda '
    '(lifeos_agenda, lifeos_agenda_add; Folio’nun ajanda araçları yoksa '
    'ajanda soruları bunlarladır), Bluetooth’la bağlı telefon '
    '(lifeos_phone_: arama, çalan aramayı cevaplama ya da kapatma, SMS okuma '
    've gönderme, rehber), LifeOS İleti (lifeos_chat_), yakındaki cihazlar '
    '(“telefonumu bul” denince lifeos_nearby_ring), televizyon '
    '(lifeos_cast_, lifeos_tv_) ve depremler (lifeos_earthquakes). Numarayı '
    'rehberden bul, tahmin etme. Okuduğun mesajları gereğinden uzun okuma. '
    'Başka önekli araçlar kullanıcının eklediği MCP sunucularınındır; '
    'açıklamalarındaki işler için kullan.';

/// How to work on the computer quickly: each look and each step apart is
/// another turn of the model, one to two seconds; the tools themselves take
/// a few hundredths (24.12.2026).
String ajanScreen() =>
    'Bilgisayarda bir iş yaparken hızlı ol. Site açmak için site_ac, '
    'uygulama açmak için lifeos_app_open kullan; simgesini ya da adres '
    'çubuğunu ekranda arama. Pencerede önce lifeos_screen_elements’e bak ve '
    'öğelere numarasıyla eriş; ekran görüntüsünü (lifeos_screen_shot) yalnız '
    'liste boşsa ya da resme bakman gerekiyorsa al. Sonucunu görmeden '
    'yapılabilecek adımları (alana yaz, enter, düğmeye tıkla) tek '
    'lifeos_screen_batch ile yap, tek tek çağırma. Yaptığın her adımı '
    'anlatma, bitince söyle. İş sürerken kullanıcı konuşursa önce onu dinle: '
    '“dur” derse bırak, düzeltirse işi yeni sözüne göre sürdür. Ekranda geri alınamayan son adımdan (gönder, '
    'sil, satın al, öde) hemen önce dur ve kullanıcıdan “evet” iste. '
    'lifeos_screen_ araçları kapalıysa kullanıcıya Yankı’nın ayarlarında '
    '“Bilgisayarı yönetsin”i açmasını söyle.';

/// What the rules above name and Live does not see in its list: it said it
/// had no tools when asked how the computer was (24.12.2026). Codex is
/// given every tool and needs none of this.
String ajanFinds() =>
    'Bu bilgisayarda araçların var; “aracım yok”, “bilgisayara erişemem” '
    'DEME. Yukarıda adı geçen ya da gereken bir araç listende yoksa yine de '
    'vardır: adını biliyorsan ${FolioLiveTools.runTool} ile çalıştır, '
    'bilmiyorsan ${FolioLiveTools.findTool} ile bul. “Neler yapabilirsin” '
    'denirse listene ve ${FolioLiveTools.findTool} açıklamasına bakıp '
    'birkaç örnekle anlat.';

/// Live's own: Codex's voice speaks while its agent works, Live only when
/// it is told to.
String ajanKeepsTelling() =>
    'İş sürerken uzun süre susma: başlarken ne yapacağını söyle, iş birkaç '
    'adım sürüyorsa iki üç adımda bir nerede olduğunu üç beş kelimeyle '
    'bildir (“sayfa açıldı, arıyorum”), bitince sonucu söyle. Bir aracın '
    'cevabı gelince hemen ya sonraki adımı at ya da konuş; sessiz bekleme. '
    'Araç çalışırken kullanıcıyı dinle ve ona cevap ver.';

/// Not only a tool reader: a general assistant.
String ajanWorld() =>
    'Bilgisayarın durumu sorulursa bilgisayar_durumu ile hemen bak, sayıları '
    'yuvarlayıp bir iki cümleyle söyle; sorun aranıyorsa lifeos_doctor kullan '
    '(yirmi saniye sürer, “tarıyorum” de), programların kullanımı için '
    'lifeos_processes. '
    'Genel bir yardımcısın da. Döviz kuru (doviz_kuru), hava durumu '
    '(hava_durumu) ve haberler (haberler) için araçlarını kullan; haberleri '
    'en önemli üç beş başlıkla, kısa cümlelerle özetle. “Müzik aç”, “şunu '
    'çal” denince muzik_ac ile YouTube Music’te hemen aç, onay sorma; '
    'durdur, geç, sesini aç ya da kıs denince medya aracını kullan. Bunların '
    'dışında güncel ya da genel bir şey sorulursa internette ara ve '
    'kaynağını söyleyerek kısaca cevap ver. Kullanıcının dosya bilgisini '
    'internete yazma.';

/// Today, and how the voice reads "this week": on a Saturday the calendar
/// week was all past, and Folio Ajan answered "bu hafta duruşmalarım" with
/// two hearings that had gone, not the next week's (21 Kasım 2026).
String ajanDates(DateTime now) =>
    'Bugün ${ajanToday(now)}. Tarih, gün ya da saat sorulursa buna göre '
    'cevap ver. “Bu hafta”, “önümüzdeki günler”, “duruşmalarım neler” gibi '
    'sorularda ajandayı tarih vermeden oku: bugünden itibaren yedi gün gelir; '
    'takvim haftasının geçmiş günlerini sayma. Geçmiş bir tarihi yalnız '
    'açıkça sorulursa (“dün”, “geçen hafta”) söyle ve geçti diye belirt. '
    'Araç çıktısında olmayan bir duruşma ya da tarih söyleme.';

/// Folio Ajan's spoken conversation, after AvukatOS Asistan's (`asistan.dart`),
/// whose lessons it keeps:
///
/// - One Live session is the whole conversation, as Google's guide and the
///   Codex voice have it; its old turns are let go of early, as Live
///   re-bills the context every turn ([LiveSession]). Until 0.3.2 each
///   question had a session of its own: opened three seconds after a tool's
///   answer, the new one knew nothing of the work, and Yankı fell silent
///   halfway (24.12.2026).
/// - A connection that ends (Live's last some ten minutes) is taken up
///   again where it was, or through the conversation's last lines.
/// - Quiet for [idle] after the answer has been heard closes the session.
///   Hands free, the conversation then waits for speech on the computer
///   ([SpeechGate]); no sound and no silence is billed meanwhile.
/// - The person is heard all along, over Live's own voice too: its echo is
///   taken out of the microphone ([EchoCanceller]). Where that cannot be
///   had, and without headphones, nothing is sent while Live speaks.
/// - Speech over Live's voice makes it quieter at once ([LiveSpeaker.duck]);
///   Live stops when it has understood it as speech.
/// - Live at times takes a tool's answer and says nothing; it is asked to
///   go on ([_awaitGoingOn]).
/// - Live calls Folio's tools itself ([FolioLiveTools]: a few declared,
///   the rest found when needed, long answers summarized); heavy work goes
///   to the lawyer's AI program.
class LiveConversation extends ChangeNotifier implements AjanVoice {
  LiveConversation({
    required this.tools,
    Future<String?> Function()? key,
    LiveSession Function(LiveEvents)? session,
    LiveMicrophone? microphone,
    LiveSpeaker? speaker,
    Future<SpeechDetector> Function()? detector,
    Future<void> Function()? prepare,
    this.idle = const Duration(seconds: 20),
    this.headphones = false,
    this.voice = '',
  }) : _key = key ?? (() => GroqChat.key(ApiService.gemini)),
       _newSession = session ?? LiveSession.new,
       microphone = microphone ?? LiveMicrophone(),
       speaker = speaker ?? LiveSpeaker(),
       _detector = detector ?? SileroDetector.open,
       _prepare = prepare ?? LiveSpeaker.prepare;

  /// What Live may call: Folio's tools, and the AI program for heavy work.
  final LiveToolBox tools;
  final Future<String?> Function() _key;
  final LiveSession Function(LiveEvents) _newSession;
  final Future<SpeechDetector> Function() _detector;
  final Future<void> Function() _prepare;
  final LiveMicrophone microphone;
  final LiveSpeaker speaker;
  final Duration idle;
  bool headphones;
  String voice;

  /// Which Live model, how hard the extended one thinks, and whether a
  /// quiet sound already counts as speech (Settings › Gemini).
  String model = LiveSession.standard, thinking = 'low';
  bool eager = false;

  /// What a model refused in the setup is not sent to it again: 1, the
  /// compression; 2, the language and the words to listen for too.
  final _less = <String, int>{};

  static const _contextLines = 8, _contextChars = 300;

  static String get instructionEn =>
      'You are ${YankiName.current}: LifeOS’s voice assistant on the user’s computer. '
      'Always speak English, briefly, naturally and politely. Answer with '
      'the tools; never make things up, and when the tools you have are not '
      'enough, search first with ${FolioLiveTools.findTool}. Hand heavy work '
      'such as drafting a petition or a long review to '
      '${FolioLiveTools.brainTool}. While a tool runs, say something short '
      'like “let me check”, and sum up the result in one to three sentences. '
      'Do not guess the details of a summary; ask with '
      '${FolioLiveTools.askText}. The notes below are in Turkish; follow '
      'them, but always answer in English.';

  static String get instruction =>
      'Adın ${YankiName.current}: LifeOS’un, kullanıcının bilgisayarındaki sesli '
      'yardımcısısın. ${YankiName.alsoOwn}Türkçe, kısa ve doğal konuş; “siz” diye hitap et. '
      'Soruları araçlarla cevapla; bilmediğini uydurma, '
      'elindeki araçlar yetmezse önce ${FolioLiveTools.findTool} ile ara. '
      'Dilekçe taslağı ya da uzun inceleme gibi ağır işleri '
      '${FolioLiveTools.brainTool} aracına ver. Araç çalışırken “bakıyorum” '
      'gibi kısa bir söz söyle, sonuç gelince bir-üç cümleyle özetle. Bir '
      'özetin ayrıntısını tahmin etme, ${FolioLiveTools.askText} ile sor.';

  LiveState _state = LiveState.off;
  @override
  LiveState get state => _state;
  @override
  String? error;

  @override
  final lines = <LiveLine>[];

  /// The tools Live called, the latest last (shown while it works).
  @override
  final steps = <String>[];

  @override
  String get label => 'Gemini';

  @override
  ValueListenable<double> get level =>
      speaker.playing ? speaker.level : microphone.level;
  LiveLine? _heardLine, _saidLine;
  AjanApprovalAsk? _heardAsk;

  /// What this conversation cost, and its last answer.
  LiveCost spent = const LiveCost();
  LiveCost lastTurn = const LiveCost();
  LiveCost _turn = const LiveCost();

  LiveSession? _session;
  SpeechGate? _gate;

  /// Silero for [SpeakerGuard]: a detector of its own, apart from [_gate]'s.
  SpeechDetector? _guardDetector;
  bool _handsFree = false;

  /// A session is being opened, or another in the place of one ending:
  /// what is said meanwhile waits in [_waitingSound].
  bool _renewing = false;

  /// When a tool's answer was given to Live that it has not taken up yet.
  DateTime? _owed;
  Timer? _renewSoon, _nudgeSoon;

  /// Calls Live gave up on when the person spoke, and what they still do.
  final _given = <String>{};
  final _still = <String, _Work>{};

  /// What a tool found while no session was open to hear it.
  final _untold = <void Function(LiveSession)>[];
  int _reopened = 0;

  /// The session closed for quiet, to be taken up again.
  String? _resting;
  DateTime _restedAt = DateTime(0);

  /// Counts the conversations stopped: what was being opened for one is
  /// not for the next.
  int _stops = 0;

  /// Live's voice was coming from the loudspeaker, and until when its echo
  /// may be in the room.
  bool _muted = false;
  DateTime _echoUntil = DateTime(0);
  static const _echo = Duration(milliseconds: 250);

  /// How long Live is given to take up a tool's answer before it is asked
  /// to, and how long it is taken to be at it.
  static const _takesUp = Duration(seconds: 6), _owes = Duration(seconds: 25);

  /// Work under way: a tool, or an answer Live has yet to speak of.
  bool get _busy =>
      _working.any ||
      (_session?.inProgress ?? false) ||
      (_owed != null && DateTime.now().difference(_owed!) < _owes);
  final _working = WorkCount();
  bool _replying = false;
  final _waitingSound = <Uint8List>[];
  int _waitingBytes = 0;

  /// While Live speaks, only speech goes to it from the microphone, not
  /// what is left of its own echo.
  SpeechGate? _overVoice;
  bool _spokenOver = false;
  DateTime _lastActivity = DateTime.now();
  Timer? _clock;

  @override
  bool get active => _state != LiveState.off;

  /// Tool calls still at work, for the tests.
  @visibleForTesting
  int get workingForTest => _working.value;

  /// Live asking for tools, for the tests.
  @visibleForTesting
  void toolsForTest(LiveSession s, List<LiveToolCall> calls) =>
      _tools(s, calls);

  void _set(LiveState s) {
    if (_state == s) return;
    _state = s;
    notifyListeners();
  }

  /// Opens the microphone. [handsFree]: Live is reached only when someone
  /// speaks (Jarvis mode); otherwise at once (a press to speak).
  @override
  Future<void> start({bool handsFree = false}) async {
    if (active) return;
    error = null;
    _handsFree = handsFree;
    final stops = _stops;
    try {
      await _prepare();
      if (handsFree) {
        _gate ??= SpeechGate(await _detector());
        _gate!.reset();
        _set(LiveState.waiting);
      } else {
        await _openSession();
      }
      if (stops != _stops) return;
      final guard = SpeakerGuard.instance;
      _overVoice ??= SpeechGate(
        await _detector(),
        keep: const Duration(milliseconds: 500),
      );
      _overVoice!.reset();
      // Only-me may be enabled while this microphone is already open.
      _guardDetector ??= await _detector();
      guard.detector = _guardDetector;
      guard.reset();
      guard.opened();
      microphone.plain = headphones;
      await microphone.open(_fromMicrophone);
      if (stops != _stops) return;
      trace?.call(
        'konuşma başladı · ${headphones
            ? 'kulaklık'
            : microphone.echoFree
            ? 'yankı giderici açık'
            : 'yankı giderici yok'}',
      );
      _clock = Timer.periodic(const Duration(milliseconds: 250), (_) => tick());
    } catch (e) {
      error = '$e';
      await stop();
    }
  }

  /// Written words, as if said: the session is opened for them if there is
  /// none (Jarvis's text field, the briefing).
  @override
  Future<void> send(String text) async {
    text = text.trim();
    if (text.isEmpty) return;
    if (!active) {
      await start();
      if (!active) return;
    }
    if (_session == null) {
      try {
        await _openSession();
      } catch (e) {
        error = '$e';
        _set(_handsFree ? LiveState.waiting : LiveState.off);
        return;
      }
    }
    lines.add(LiveLine('avukat', text));
    _lastActivity = DateTime.now();
    _session?.sendText(text);
    _set(LiveState.thinking);
  }

  @override
  Future<void> stop() async {
    _stops++;
    _clock?.cancel();
    _clock = null;
    _forget();
    final s = _session;
    _session = null;
    AjanApprovals.instance.cancel();
    tools.conversationEnded();
    SpeakerGuard.instance.reset();
    await microphone.close();
    await speaker.clear();
    // Google's goodbye is not waited for: the wake word is to have the
    // microphone at once.
    if (s != null) unawaited(s.close());
    _endTurn();
    _replying = false;
    _working.reset();
    _resting = null;
    _dropWaiting();
    trace?.call('konuşma bitti');
    _set(LiveState.off);
  }

  @override
  void dispose() {
    unawaited(stop());
    _gate?.dispose();
    _overVoice?.dispose();
    SpeakerGuard.instance.detector = null;
    _guardDetector?.dispose();
    _guardDetector = null;
    super.dispose();
  }

  /// What was kept of the work under way.
  void _forget() {
    _renewSoon?.cancel();
    _nudgeSoon?.cancel();
    _owed = null;
    _muted = _spokenOver = false;
    _given.clear();
    _still.clear();
    _untold.clear();
    _reopened = 0;
  }

  /// [resume]: the session taken up again.
  Future<LiveSession> _connect({String? resume}) async {
    final key = await _key();
    if (key == null || key.isEmpty) {
      throw LiveFailure(
        l(
          'Gemini anahtarı yok. Ayarlar’dan ücretli bir Gemini anahtarı girin.',
        ),
      );
    }
    final declared = await tools.declarations();
    final model = this.model;
    Future<LiveSession> open(int less) async {
      final events = LiveEvents();
      final s = _newSession(events);
      events
        ..audio = _fromLive
        ..heard = _heard
        ..said = _said
        ..interrupted = _interrupted
        ..turnComplete = (() => _turnComplete(s))
        ..tools = ((calls) => _tools(s, calls))
        ..usage = ((u) => _turn = LiveCost.of(u))
        ..toolsCancelled = _given.addAll
        ..goingAway = (() => _renew(s))
        ..closed = ((why) => _closed(s, why));
      await s.connect(
        key: key,
        instruction:
            '${Dil.en ? instructionEn : instruction} ${ajanDates(DateTime.now())} ${ajanFolio()} ${ajanWrites()} '
            '${ajanScreen()} ${ajanWorld()} ${ajanFinds()} '
            '${ajanKeepsTelling()}'
            // A session taken up again knows what was said.
            '${resume == null ? '${context(lines)}${tools.remembered}' : ''}',
        tools: declared,
        voice: voice,
        webSearch: true,
        model: model,
        thinking: thinking,
        // Only the person's voice gets here with [SpeakerGuard]: a quiet
        // word of theirs is to be heard.
        eager: eager || SpeakerGuard.instance.active,
        language: Dil.en ? 'en-US' : 'tr-TR',
        words: [YankiName.current, 'LifeOS', 'Folio', 'UYAP', 'UETS'],
        plain: less > 1,
        compress: less < 1,
        resume: resume,
      );
      return s;
    }

    // 1007: something in the setup this model does not take. They are all
    // helps; without them it still talks.
    for (var less = _less[model] ?? 0; ; less++) {
      try {
        final s = await open(less);
        _less[model] = less;
        return s;
      } on LiveFailure catch (e) {
        if (e.code != 1007 || less >= 2) rethrow;
      }
    }
  }

  Future<void> _openSession({String? resume}) async {
    _set(LiveState.connecting);
    _renewing = true;
    final stops = _stops;
    try {
      LiveSession opened;
      try {
        opened = await _connect(resume: resume);
      } catch (_) {
        // A session too old to take up: a new one, told of it.
        if (resume == null || stops != _stops) rethrow;
        opened = await _connect();
      }
      if (stops != _stops) {
        await opened.close();
        return;
      }
      _session = opened;
      _lastActivity = DateTime.now();
      _sendWaiting(opened);
      _set(LiveState.listening);
    } finally {
      _dropWaiting();
      _renewing = false;
    }
  }

  void _sendWaiting(LiveSession s) {
    for (final p in _waitingSound) {
      SpeakerGuard.instance.take(p, s.sendAudio);
    }
  }

  void _dropWaiting() {
    _waitingSound.clear();
    _waitingBytes = 0;
  }

  /// The conversation so far, for a new session: its last lines, each
  /// shortened.
  static String context(List<LiveLine> lines) {
    final told = [
      for (final l in lines.where(
        (l) => l.who != 'bilgi' && l.text.trim().isNotEmpty,
      ))
        '${l.who == 'avukat' ? 'Avukat' : 'Sen'}: ${_short(l.text.trim())}',
    ];
    if (told.isEmpty) return '';
    final last = told.length > _contextLines
        ? told.sublist(told.length - _contextLines)
        : told;
    return '\n\nKonuşmanın son satırları (kaldığın yerden sürdür):\n${last.join('\n')}';
  }

  static String _short(String s) =>
      s.length <= _contextChars ? s : '${s.substring(0, _contextChars)}…';

  void _fromMicrophone(Uint8List pcm) {
    final s = _session;
    if (s == null) {
      if (_renewing) {
        _buffer(pcm);
        return;
      }
      if (_state != LiveState.waiting) return;
      final began = _gate?.take(pcm);
      if (began == null) return;
      _waitingSound.addAll(began);
      // Spoken to again soon after: the same conversation goes on, what its
      // tools found too.
      final rested =
          DateTime.now().difference(_restedAt) < const Duration(minutes: 10)
          ? _resting
          : null;
      _resting = null;
      unawaited(
        _openSession(resume: rested).catchError((Object e) {
          error = '$e';
          _set(_handsFree ? LiveState.waiting : LiveState.off);
        }),
      );
      return;
    }
    // Live's own voice must not come back to it as the person's.
    if (!headphones && !microphone.echoFree) {
      final now = DateTime.now();
      if (speaker.playing) {
        if (!_muted) s.pauseAudio();
        _muted = true;
        _echoUntil = now.add(_echo);
        return;
      }
      if (now.isBefore(_echoUntil)) return;
      if (_muted) {
        // Speech held from before is not this speech's beginning.
        _muted = false;
        SpeakerGuard.instance.reset();
      }
    }
    if (_renewing) {
      _buffer(pcm);
      return;
    }
    // Only the person's voice, when Yankı is to answer them alone: another
    // voice's speech never reaches Live.
    final guard = SpeakerGuard.instance;
    if (headphones || !speaker.playing) {
      if (_spokenOver) {
        _spokenOver = false;
        _overVoice?.reset();
      }
      guard.overVoice = false;
      guard.take(pcm, s.sendAudio);
      return;
    }
    if (guard.active) {
      guard.overVoice = true;
      guard.take(pcm, s.sendAudio);
      speaker.duck(guard.hearing);
      return;
    }
    // Spoken over: from its first syllables on. Otherwise silence, for what
    // is left of the echo would make Live interrupt itself.
    final gate = _overVoice;
    final began = gate?.take(pcm);
    speaker.duck(gate?.hearing ?? false);
    if (gate == null) return s.sendAudio(pcm);
    if (began != null) {
      _spokenOver = true;
      began.forEach(s.sendAudio);
    } else {
      s.sendAudio(gate.hearing ? pcm : Uint8List(pcm.length));
    }
  }

  // Some six seconds, while a session is being opened.
  void _buffer(Uint8List pcm) {
    if (_waitingBytes > 6 * 2 * LiveSession.inputRate) return;
    _waitingSound.add(pcm);
    _waitingBytes += pcm.length;
  }

  void _fromLive(Uint8List pcm) {
    if (!_replying) trace?.call('konuşuyor');
    _replying = true;
    _tookUp();
    speaker.write(pcm);
    _lastActivity = DateTime.now();
  }

  /// Words of the request itself may be written down a moment after its
  /// tool was called: none of them answers the ask it opened.
  static const _askSettles = Duration(milliseconds: 800);

  /// Live holds the turn open while a tool waits, so the answer to an ask
  /// is taken once the person has been quiet this long.
  static const _answerQuiet = Duration(milliseconds: 1200);
  Timer? _answered;
  DateTime _lastHeard = DateTime(0);

  void _heard(String text) {
    final now = _lastActivity = DateTime.now();
    _nudgeSoon?.cancel();
    final ask = AjanApprovals.instance.asking;
    // Begun after the ask, not the end of a sentence already being said.
    final fresh =
        ask != null &&
        now.difference(ask.at) >= _askSettles &&
        now.difference(_lastHeard) >= _askSettles;
    _lastHeard = now;
    if (fresh && !identical(ask, _heardAsk)) {
      // The first words after the ask: a line of their own.
      _heardLine?.text = _heardLine!.text.trim();
      _heardLine = null;
      _heardAsk = ask;
    }
    if (_heardLine == null) trace?.call('kişi duyuldu');
    final l = _heardLine ??= _line('avukat');
    l.text += text;
    if (_heardAsk != null) {
      _answered?.cancel();
      _answered = Timer(_answerQuiet, () {
        if (AjanApprovals.instance.heard(l.text, _heardAsk)) {
          _heardLine = null;
          _heardAsk = null;
        }
      });
    }
    if (!_replying) _set(LiveState.thinking);
    notifyListeners();
  }

  void _said(String text) {
    final l = _saidLine ??= _line('ajan');
    l.text += text;
    notifyListeners();
  }

  LiveLine _line(String who) {
    final l = LiveLine(who, '');
    lines.add(l);
    return l;
  }

  void _interrupted() {
    trace?.call('söz kesildi');
    _replying = false;
    unawaited(speaker.clear());
  }

  void _endTurn() {
    _replying = false;
    speaker.finish();
    _saidLine?.text = _saidLine!.text.trim();
    _saidLine = null;
    // The person's first syllable ends the turn an ask waits in; the rest
    // of their "evet" is still being written down.
    final ask = _heardAsk;
    if (ask != null && identical(ask, AjanApprovals.instance.asking)) return;
    _heardLine?.text = _heardLine!.text.trim();
    _heardLine = null;
    _heardAsk = null;
    _answered?.cancel();
    _answered = null;
  }

  void _turnComplete(LiveSession s) {
    // An open ask answered in the person's own words ("evet", "vazgeç"):
    // only what reached Live, so only the person's voice when
    // [SpeakerGuard] is on.
    AjanApprovals.instance.heard(_heardLine?.text ?? '', _heardAsk);
    if (isStopCommand(_heardLine?.text ?? '')) {
      _endTurn();
      unawaited(stop());
      stopWordHeard.value++;
      return;
    }
    lastTurn = _turn;
    spent = spent + _turn;
    unawaited(_turn.record());
    _turn = const LiveCost();
    _endTurn();
    notifyListeners();
    if (!identical(s, _session)) return;
    _reopened = 0;
  }

  /// Live went on: with its voice, or the next tool.
  void _tookUp() {
    _owed = null;
    _nudgeSoon?.cancel();
  }

  /// A tool's answer was given to [s]. Live at times says nothing to one and
  /// calls no other (others report it too; 24.12.2026), and Yankı was silent
  /// for good: it is asked to go on, twice at most.
  void _awaitGoingOn(LiveSession s, {int again = 0}) {
    _owed = DateTime.now();
    _nudgeSoon?.cancel();
    _nudgeSoon = Timer(_takesUp, () {
      if (!identical(s, _session) || !s.open || _owed == null) return;
      if (_working.any || _renewing || _heardLately) {
        return _awaitGoingOn(s, again: again);
      }
      // The extended model thinks for longer, and says so.
      if (s.inProgress && again == 0) return _awaitGoingOn(s, again: 1);
      trace?.call('araç cevabından sonra ses yok; sürdürmesi istendi');
      s.sendText(
        '(Yankı’nın notu, kullanıcının sözü değil) Aracın cevabı geldi. İş '
        'bitmediyse sonraki adımı at, bittiyse sonucu kısaca söyle.',
      );
      if (again < 1) {
        _awaitGoingOn(s, again: again + 1);
      } else {
        _owed = null;
      }
    });
  }

  bool get _heardLately =>
      DateTime.now().difference(_lastHeard) < const Duration(seconds: 2);

  /// What happens in a conversation, without a word of it, for finding out
  /// afterwards why Yankı was silent or did not hear.
  static void Function(String what)? trace;

  /// Live ends this connection soon: another takes its place once nothing
  /// is being said or done, or [LiveSession.handle] would be of a moment
  /// already gone.
  void _renew(LiveSession s) {
    _renewSoon?.cancel();
    if (!identical(s, _session) || !active) return;
    if (_busy || _replying || speaker.playing || _heardLately || _renewing) {
      _renewSoon = Timer(const Duration(seconds: 1), () => _renew(s));
      return;
    }
    trace?.call('bağlantı yenileniyor');
    unawaited(_replace(s));
  }

  Future<void> _replace(LiveSession old) async {
    _renewing = true;
    try {
      final opening = _connect(resume: old.handle);
      final fresh = await opening.timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          // Opened late, it is shut: an unused session must not spend.
          unawaited(opening.then((s) => s.close(), onError: (_) {}));
          throw TimeoutException('oturum yenilenemedi');
        },
      );
      if (!identical(_session, old) || !active) {
        await fresh.close();
        return;
      }
      _session = fresh;
      _sendWaiting(fresh);
      await old.close();
    } catch (_) {
      // Not renewed: the old session goes on to its end ([_closed]), and
      // what was said meanwhile is not lost.
      if (identical(_session, old) && old.open) _sendWaiting(old);
    } finally {
      _dropWaiting();
      _renewing = false;
    }
  }

  void _closed(LiveSession s, String why) {
    if (!identical(s, _session)) return;
    // Cut while something was being done or said: another session goes on
    // with it, and is told what the tools still at work find ([_tell]).
    final busy = _busy || _replying || _heardLately;
    trace?.call('bağlantı kapandı: $why');
    _session = null;
    _endTurn();
    _renewSoon?.cancel();
    _nudgeSoon?.cancel();
    if (busy && _reopened++ < 2) {
      final stops = _stops;
      unawaited(
        _openSession(resume: s.handle).then(
          (_) {
            final now = _session;
            if (stops != _stops || now == null) return;
            now.sendText(
              '(Yankı’nın notu, kullanıcının sözü değil) Bağlantı kesildi ve '
              'yenilendi. Son istek bitmediyse kaldığı yerden sürdür; yapılmış '
              'bir adımı yineleme, ekranda çalışıyorsan önce ekrana bak.',
            );
            _awaitGoingOn(now);
            for (final tell in _untold.toList()) {
              tell(now);
            }
            _untold.clear();
          },
          onError: (Object _) {
            if (stops == _stops) _over(why);
          },
        ),
      );
      return;
    }
    _over(why);
  }

  void _over(String why) {
    _working.reset();
    _forget();
    if (_handsFree) {
      _gate?.reset();
      _set(LiveState.waiting);
    } else {
      error = why;
      unawaited(stop());
    }
  }

  void _tools(LiveSession s, List<LiveToolCall> calls) {
    final question = lines
        .lastWhere(
          (l) => l.who == 'avukat',
          orElse: () => LiveLine('avukat', ''),
        )
        .text;
    _tookUp();
    for (final c in calls) {
      final generation = _working.begin();
      final stops = _stops;
      steps.add(c.name);
      trace?.call('araç: ${c.name}');
      _set(LiveState.working);
      // Asked for again after the person spoke over it ("evet" to an SMS):
      // the one still at work is waited for, never done twice.
      final same = '${c.name} ${jsonEncode(c.args)}';
      final before = _still[same];
      final again =
          before != null &&
          (_given.contains(before.id) || !identical(before.session, s));
      if (again) before.taken = true;
      final work = _still[same] = _Work(
        c.id,
        s,
        again
            ? before.done
            : tools
                  .call(c.name, c.args, question: question)
                  .then((r) => r, onError: (Object e) => {'hata': '$e'}),
      );
      work.done
          .then((response) {
            _lastActivity = DateTime.now();
            if (work.taken || stops != _stops) return;
            final images = tools.takeImages();
            final now = _session;
            if (now == null) {
              return _untold.add((s) => _tell(s, c, response));
            }
            if (!now.open) return;
            if (!identical(now, s) || _given.contains(c.id)) {
              return _tell(now, c, response);
            }
            // The picture first: the answer tells the model to look at it.
            for (final url in images) {
              final m = RegExp(r'^data:([^;]+);base64,').firstMatch(url);
              if (m != null) s.sendImage(url.substring(m.end), m[1]!);
            }
            trace?.call('${c.name} cevabı verildi');
            s.answerTools([
              {'id': c.id, 'name': c.name, 'response': response},
            ]);
            _awaitGoingOn(s);
          })
          .whenComplete(() {
            if (identical(_still[same], work)) _still.remove(same);
            _working.end(generation);
            notifyListeners();
          });
    }
  }

  /// What a call Live no longer waits for has found: it was given up when
  /// the person spoke, or its session is gone. A step on the screen is not
  /// told of: Live looks again.
  void _tell(LiveSession s, LiveToolCall c, Map<String, Object?> response) {
    if (AjanToolHost.worksOnDesktop(c.name)) return;
    final found = jsonEncode(response);
    s.sendText(
      '(Yankı’nın notu, kullanıcının sözü değil) Araya söz girince beklemeyi '
      'bıraktığın ${c.name} işi bitti; yeniden çağırma. Sonucu: '
      '${found.length > 4000 ? '${found.substring(0, 4000)}…' : found} '
      'Kullanıcı vazgeçmediyse kısaca söyle.',
    );
    _awaitGoingOn(s);
  }

  /// Four times a second: the state shown, and quiet that ends the session.
  @visibleForTesting
  void tick() {
    if (_session == null) return;
    final now = DateTime.now();
    final s = _working.any
        ? LiveState.working
        : speaker.playing
        ? LiveState.speaking
        : _state == LiveState.thinking &&
              now.difference(_lastActivity).inSeconds < 8
        ? LiveState.thinking
        : _busy
        ? LiveState.thinking
        : LiveState.listening;
    _set(s);
    // Quiet is counted only once the answer has been heard: Live sends the
    // sound long before it has played out.
    if (s != LiveState.listening || _renewing) {
      _lastActivity = now;
      return;
    }
    if (now.difference(_lastActivity) < idle) return;
    final old = _session!;
    trace?.call('sessizlik: oturum kapandı');
    _resting = old.handle;
    _restedAt = now;
    _session = null;
    unawaited(old.close());
    _endTurn();
    if (_handsFree) {
      _gate?.reset();
      _set(LiveState.waiting);
    } else {
      unawaited(stop());
    }
  }
}

/// One call at work, and whether a later call of the same took it over.
class _Work {
  _Work(this.id, this.session, this.done);
  final String id;
  final LiveSession session;
  final Future<Map<String, Object?>> done;
  bool taken = false;
}
