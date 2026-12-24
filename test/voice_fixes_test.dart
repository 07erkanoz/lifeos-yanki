import 'dart:async';
import 'dart:typed_data';

import 'package:lifeos_yanki/services/voice/live_audio.dart';
import 'package:lifeos_yanki/services/voice/speaker_guard.dart';
import 'package:lifeos_yanki/services/voice/speech_gate.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/services/ai/ai_assistant.dart';
import 'package:lifeos_yanki/services/voice/ajan_voice.dart';
import 'package:lifeos_yanki/services/voice/live_conversation.dart';
import 'package:lifeos_yanki/services/voice/live_session.dart';
import 'package:lifeos_yanki/services/voice/live_tools.dart';

/// Tools that answer only when the test says so.
class _HeldTools implements LiveToolBox {
  final held = <Completer<Map<String, Object?>>>[];

  @override
  Future<List<Map<String, Object?>>> declarations() async => const [];

  @override
  Future<Map<String, Object?>> call(
    String name,
    Map<String, Object?> args, {
    String question = '',
  }) {
    final c = Completer<Map<String, Object?>>();
    held.add(c);
    return c.future;
  }

  @override
  String get remembered => '';

  @override
  double get spent => 0;

  @override
  List<String> takeImages() => const [];
  @override
  void conversationEnded() {}
}

class _Mic extends LiveMicrophone {
  @override
  Future<void> open(void Function(Uint8List) take) async {}
}

class _Vad implements SpeechDetector {
  int calls = 0;
  @override
  bool hears(Float32List samples) {
    calls++;
    return false;
  }

  @override
  void reset() {}
  @override
  void dispose() {}
}

void main() {
  test('Live can enable only-me after microphone startup', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final guard = SpeakerGuard.instance;
    guard.wanted = false;
    final detectors = <_Vad>[];
    final live = LiveConversation(
      tools: _HeldTools(),
      prepare: () async {},
      microphone: _Mic(),
      detector: () async {
        final vad = _Vad();
        detectors.add(vad);
        return vad;
      },
    );
    addTearDown(() async {
      guard.wanted = false;
      await live.stop();
      live.dispose();
    });
    await live.start(handsFree: true);
    expect(live.active, isTrue);
    guard.wanted = true;
    final sent = <Uint8List>[];
    guard.take(Uint8List(640)..first = 1, sent.add);
    expect(detectors.last.calls, 1);
    expect(sent.single.first, 0);
  });

  group('WorkCount', () {
    test('a call from before a reset does not count down', () {
      final w = WorkCount();
      final old = w.begin();
      w.reset();
      final now = w.begin();
      w.end(old);
      expect(w.value, 1);
      w.end(now);
      expect(w.value, 0);
      w.end(now);
      expect(w.value, 0, reason: 'never below zero');
    });
  });

  test('LiveConversation: a tool ending after stop leaves the count at 0',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final tools = _HeldTools();
    final live = LiveConversation(tools: tools, key: () async => 'x');
    live.toolsForTest(LiveSession(LiveEvents()), const [
      LiveToolCall('1', 'a', {}),
    ]);
    expect(live.workingForTest, 1);
    await live.stop();
    expect(live.workingForTest, 0);
    live.toolsForTest(LiveSession(LiveEvents()), const [
      LiveToolCall('2', 'b', {}),
    ]);
    tools.held.first.complete(const {});
    await pumpEventQueue();
    expect(live.workingForTest, 1, reason: 'the new call still counts');
    tools.held.last.complete(const {});
    await pumpEventQueue();
    expect(live.workingForTest, 0);
  });

  test('a long answer without its summary is cut only past 4000', () {
    for (final n in [2501, 3999, 4000]) {
      expect(FolioLiveTools.unsummarized('a' * n), 'a' * n);
    }
    final cut = FolioLiveTools.unsummarized('a' * 5000);
    expect(cut, startsWith('a' * 4000));
    expect(cut, endsWith('[kısaltıldı]'));
  });

  test('claude -p is kept to reading whatever the user settings say', () {
    final args = AiAssistant.permissionArgs(
      ['mcp__s__read'],
      ['mcp__s__write', 'mcp__dead'],
    );
    expect(args, contains('--restricted'));
    expect(args.join(' '), contains('--permission-mode dontAsk'));
    expect(args.join(' '), contains('--allowedTools mcp__s__read'));
    expect(
      args.join(' '),
      contains('--disallowedTools mcp__s__write,mcp__dead'),
    );
    expect(args.sublist(args.length - 2), ['--tools', '']);
  });
}
