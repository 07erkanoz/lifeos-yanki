import 'dart:async';

import '../../l10n/dil.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// One Gemini Live conversation over its WebSocket: Folio Ajan's voice.
///
/// Taken from AvukatOS Asistan (`canli.dart`), where it has been used in the
/// field. The lawyer's own Gemini key is sent in a header, never in the
/// address. Live re-bills the whole context every turn and has no cache:
/// one session is a whole conversation, its old turns let go of early
/// ([_letGoAt]).
class LiveSession {
  LiveSession(
    this.events, {
    Future<WebSocket> Function(String, Map<String, String>)? connect,
  }) : _connect = connect ?? _socket;

  static const standard = 'gemini-3.8-live',
      thinker = 'gemini-3.8-live-extended-thinking';

  /// The Live models the settings offer, and what they are called there.
  static const models = {
    standard: 'Gemini 3.8 Live',
    thinker: 'Gemini 3.8 Live · Extended Thinking',
  };

  /// Gemini's ready voices (Google's list, 24.12.2026).
  static const voices = [
    'Achernar', 'Achird', 'Algenib', 'Algieba', 'Alnilam', 'Aoede', //
    'Autonoe', 'Callirrhoe', 'Charon', 'Despina', 'Enceladus', 'Erinome',
    'Fenrir', 'Gacrux', 'Iapetus', 'Kore', 'Laomedeia', 'Leda', 'Orus',
    'Puck', 'Pulcherrima', 'Rasalgethi', 'Sadachbia', 'Sadaltager',
    'Schedar', 'Sulafat', 'Umbriel', 'Vindemiatrix', 'Zephyr',
    'Zubenelgenubi',
  ];

  static const address =
      'wss://generativelanguage.googleapis.com/ws/'
      'google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent';

  /// The microphone's rate, the only one Live takes.
  static const inputRate = 16000;

  /// The rate of the sound Live sends back.
  static const outputRate = 24000;

  static Future<WebSocket> _socket(String url, Map<String, String> headers) =>
      WebSocket.connect(url, headers: headers);

  final LiveEvents events;
  final Future<WebSocket> Function(String, Map<String, String>) _connect;
  WebSocket? _ws;
  final _ready = Completer<void>();
  bool _closed = false;

  bool get open => _ws != null && !_closed;

  /// The last turn told of its end while the model still works behind it
  /// (Extended Thinking); not believed for longer than three minutes.
  bool get inProgress =>
      _progress != null &&
      DateTime.now().difference(_progress!) < const Duration(minutes: 3);
  DateTime? _progress;

  /// The context a session may grow to, and what is left of it then, in
  /// tokens. The rules and the tools alone are about ten thousand; a minute
  /// of speech is fifteen hundred.
  static const _letGoAt = 26000, _keeps = 16000;

  /// What takes this session up again after its connection is gone; null
  /// before Live has given it, or while it cannot be (at work).
  String? handle;

  /// The setup message, apart for the tests. [resume]: an earlier session's
  /// [handle]. [plain]: without what a model
  /// may not know (the language, words to listen for). [compress]: old
  /// turns are let go of rather than the session ended for its length.
  static Map<String, Object?> setup({
    required String instruction,
    required List<Map<String, Object?>> tools,
    bool webSearch = false,
    String voice = '',
    String model = standard,
    String thinking = 'low',
    bool eager = false,
    String language = '',
    List<String> words = const [],
    bool plain = false,
    bool compress = true,
    String? resume,
  }) => {
    'setup': {
      'model': 'models/$model',
      'generationConfig': {
        'responseModalities': ['AUDIO'],
        // Only the extended model takes a thinking level; the other thinks
        // as it sees fit and refuses the setting.
        if (model == thinker)
          'thinkingConfig': {
            'thinkingLevel': const {'low', 'medium', 'high'}.contains(thinking)
                ? thinking
                : 'low',
          },
        if (voice.isNotEmpty || (language.isNotEmpty && !plain))
          'speechConfig': {
            if (voice.isNotEmpty)
              'voiceConfig': {
                'prebuiltVoiceConfig': {'voiceName': voice},
              },
            // Without it a ready voice reads as an English speaker would.
            if (language.isNotEmpty && !plain) 'languageCode': language,
          },
      },
      'systemInstruction': {
        'parts': [
          {'text': instruction},
        ],
      },
      'tools': [
        if (webSearch) {'googleSearch': <String, Object?>{}},
        if (tools.isNotEmpty) {'functionDeclarations': tools},
      ],
      // Low: a television or a talk across the room is not a question.
      // High: a quiet voice or a far microphone is heard.
      'realtimeInputConfig': {
        'automaticActivityDetection': {
          'startOfSpeechSensitivity': eager
              ? 'START_SENSITIVITY_HIGH'
              : 'START_SENSITIVITY_LOW',
        },
      },
      'inputAudioTranscription': <String, Object?>{
        if (language.isNotEmpty && !plain) 'languageCodes': [language],
        if (words.isNotEmpty && !plain) 'customVocabulary': words,
      },
      'outputAudioTranscription': <String, Object?>{},
      // Without it a session that was sent pictures ends after two minutes
      // (Google's list of limits, 24.12.2026): work on the screen was cut.
      if (compress && !plain)
        'contextWindowCompression': {
          'triggerTokens': _letGoAt,
          'slidingWindow': {'targetTokens': _keeps},
        },
      // A connection lasts some ten minutes: the next goes on with it.
      if (compress && !plain)
        'sessionResumption': <String, Object?>{'handle': ?resume},
    },
  };

  Future<void> connect({
    required String key,
    required String instruction,
    List<Map<String, Object?>> tools = const [],
    bool webSearch = false,
    String voice = '',
    String model = standard,
    String thinking = 'low',
    bool eager = false,
    String language = '',
    List<String> words = const [],
    bool plain = false,
    bool compress = true,
    String? resume,
  }) async {
    const patience = Duration(seconds: 20);
    final connecting = _connect(address, {'x-goog-api-key': key});
    final ws = _ws = await connecting.timeout(
      patience,
      onTimeout: () {
        // A socket that opens after it was given up on is shut at once.
        unawaited(connecting.then((w) => w.close(), onError: (_) {}));
        throw TimeoutException(null, patience);
      },
    );
    ws.listen(
      _take,
      onDone: () => _end(
        l('bağlantı kapandı ({0})', [
          '${ws.closeCode ?? ''} ${ws.closeReason ?? ''}'.trim(),
        ]),
        code: ws.closeCode,
      ),
      onError: (Object e) => _end(l('bağlantı hatası: {0}', [e])),
      cancelOnError: true,
    );
    _send(
      setup(
        instruction: instruction,
        tools: tools,
        webSearch: webSearch,
        voice: voice,
        model: model,
        thinking: thinking,
        eager: eager,
        language: language,
        words: words,
        plain: plain,
        compress: compress,
        resume: resume,
      ),
    );
    try {
      await _ready.future.timeout(const Duration(seconds: 20));
    } catch (_) {
      // Setup never answered (or the socket ended first): the socket is
      // shut here, as no one else holds this session to close it.
      await close();
      rethrow;
    }
  }

  void _send(Map<String, Object?> message) {
    if (!open) return;
    _ws!.add(jsonEncode(message));
  }

  /// 16-bit little-endian mono PCM at [inputRate].
  void sendAudio(Uint8List pcm) => _send({
    'realtimeInput': {
      'audio': {
        'data': base64Encode(pcm),
        'mimeType': 'audio/pcm;rate=$inputRate',
      },
    },
  });

  /// The microphone is shut for a while: what was heard so far is taken as
  /// it is, not waited on. Sound sent again opens it.
  void pauseAudio() => _send({
    'realtimeInput': {'audioStreamEnd': true},
  });

  /// A picture for the model to look at (a screenshot), [mime] as it is.
  void sendImage(String base64, String mime) => _send({
    'realtimeInput': {
      'video': {'data': base64, 'mimeType': mime},
    },
  });

  void sendText(String text) => _send({
    'realtimeInput': {'text': text},
  });

  void answerTools(List<Map<String, Object?>> answers) => _send({
    'toolResponse': {'functionResponses': answers},
  });

  /// One message from Live, apart for the tests.
  void take(Object? raw) => _take(raw);

  void _take(Object? raw) {
    final Map m;
    try {
      final text = raw is String ? raw : utf8.decode(raw as List<int>);
      m = jsonDecode(text) as Map;
    } catch (_) {
      return;
    }
    if (m.containsKey('setupComplete')) {
      if (!_ready.isCompleted) _ready.complete();
      return;
    }
    final call = m['toolCall'];
    if (call is Map) {
      final calls = [
        for (final f
            in (call['functionCalls'] as List? ?? const []).whereType<Map>())
          LiveToolCall(
            '${f['id'] ?? ''}',
            '${f['name']}',
            ((f['args'] as Map?) ?? const {}).cast<String, Object?>(),
          ),
      ];
      if (calls.isNotEmpty) events.tools?.call(calls);
    }
    final cancelled = m['toolCallCancellation'];
    if (cancelled is Map) {
      events.toolsCancelled?.call([
        for (final id in (cancelled['ids'] as List? ?? const [])) '$id',
      ]);
    }
    if (m['goAway'] != null) events.goingAway?.call();
    final again = m['sessionResumptionUpdate'];
    if (again is Map) {
      handle = again['resumable'] == true && '${again['newHandle'] ?? ''}' != ''
          ? '${again['newHandle']}'
          : null;
    }
    final usage = m['usageMetadata'];
    if (usage is Map) events.usage?.call(usage);
    final content = m['serverContent'];
    if (content is! Map) return;
    final turn = content['modelTurn'];
    if (turn is Map) {
      for (final p in (turn['parts'] as List? ?? const []).whereType<Map>()) {
        final data = p['inlineData'];
        if (data is Map && data['data'] is String) {
          events.audio?.call(base64Decode(data['data'] as String));
        }
      }
    }
    final heard = content['inputTranscription'];
    if (heard is Map && '${heard['text'] ?? ''}'.isNotEmpty) {
      events.heard?.call('${heard['text']}');
    }
    final said = content['outputTranscription'];
    if (said is Map && '${said['text'] ?? ''}'.isNotEmpty) {
      events.said?.call('${said['text']}');
    }
    final status = content['interactionStatus'];
    if (status != null) {
      _progress = '$status'.endsWith('IN_PROGRESS') ? DateTime.now() : null;
    }
    if (content['interrupted'] == true) events.interrupted?.call();
    if (content['turnComplete'] == true) events.turnComplete?.call();
  }

  void _end(String why, {int? code}) {
    if (_closed) return;
    _closed = true;
    if (!_ready.isCompleted) {
      _ready.completeError(LiveFailure(why, code: code));
    }
    events.closed?.call(why);
  }

  Future<void> close() async {
    _closed = true;
    try {
      await _ws?.close();
    } catch (_) {}
    _ws = null;
  }
}

class LiveToolCall {
  const LiveToolCall(this.id, this.name, this.args);
  final String id, name;
  final Map<String, Object?> args;
}

class LiveFailure implements Exception {
  const LiveFailure(this.message, {this.code});
  final String message;

  /// The socket's close code; 1007, the setup held something the model does
  /// not take.
  final int? code;
  @override
  String toString() => message;
}

/// What a [LiveSession] hears from Live.
class LiveEvents {
  void Function(Uint8List pcm)? audio;
  void Function(List<LiveToolCall> calls)? tools;
  void Function(List<String> ids)? toolsCancelled;

  /// The lawyer's words, written down as they come.
  void Function(String text)? heard;

  /// Live's words, written down as they come.
  void Function(String text)? said;
  void Function()? interrupted;
  void Function()? turnComplete;
  void Function()? goingAway;
  void Function(Map usage)? usage;
  void Function(String why)? closed;
}
