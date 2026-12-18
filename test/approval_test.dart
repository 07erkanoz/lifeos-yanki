import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/services/desktop/kwin_placement.dart';
import 'package:lifeos_yanki/services/mcp/mcp_client.dart';
import 'package:lifeos_yanki/services/mcp/mcp_servers.dart';
import 'package:lifeos_yanki/services/voice/ajan_approval.dart';
import 'package:lifeos_yanki/services/voice/voice_settings.dart';

void main() {
  group('a spoken answer', () {
    test('yes and no, Turkish and English', () {
      for (final yes in [
        'Evet',
        'evet, onaylıyorum',
        'Tamam yap',
        'Yes.',
        'OK',
      ]) {
        expect(AjanApprovals.answerIn(yes), isTrue, reason: yes);
      }
      for (final no in ['Hayır', 'vazgeç', 'İPTAL', 'no thanks', 'Yapma!']) {
        expect(AjanApprovals.answerIn(no), isFalse, reason: no);
      }
    });

    test('neither, both, or too long is no answer', () {
      expect(AjanApprovals.answerIn('bugün hava nasıl'), isNull);
      expect(AjanApprovals.answerIn('evet ama yapma'), isNull);
      expect(
        AjanApprovals.answerIn(
          'evet dediğimde ne olacağını bana bir anlat önce',
        ),
        isNull,
      );
    });
  });

  group('which tools ask', () {
    Map tool(String name, {bool? readOnly, bool destructive = false}) => {
      'name': name,
      if (readOnly != null)
        'annotations': {
          'readOnlyHint': readOnly,
          'destructiveHint': destructive,
        },
    };

    test('reading tools never ask', () {
      expect(McpClient.changes(tool('doctor', readOnly: true)), isFalse);
      expect(McpClient.changes(tool('lifeos_read', readOnly: true)), isFalse);
    });

    test('changing, unmarked or destructive tools ask', () {
      expect(McpClient.changes(tool('app_install', readOnly: false)), isTrue);
      expect(McpClient.changes(tool('mystery')), isTrue);
      expect(
        McpClient.changes(tool('x', readOnly: true, destructive: true)),
        isTrue,
      );
    });

    test("LifeOS's reading *_exec is trusted, a stranger's is not", () {
      final exec = tool('server_exec', readOnly: true);
      expect(McpClient.changes(exec, trusted: true), isFalse);
      expect(McpClient.changes(exec), isTrue);
    });
  });

  test('allowed tools are kept with a server', () {
    const s = McpServerConfig(
      id: 'dosyalar',
      name: 'Dosyalar',
      command: 'npx',
      allowed: {'write_file'},
    );
    final back = McpServerConfig.fromJson(s.toJson())!;
    expect(back.allowed, {'write_file'});
    expect(back.copyWith(on: false).allowed, {'write_file'});
  });

  test('the opening and the voice settings survive a save', () {
    const v = VoiceSettings(opening: 'sessiz', onlyMe: true, heardLog: true);
    final back = VoiceSettings.fromJson(v.toJson());
    expect(back.opening, 'sessiz');
    expect(back.onlyMe, isTrue);
    expect(back.heardLog, isTrue);
    expect(VoiceSettings.fromJson({'acilis': 'bozuk'}).opening, 'kure');
    expect(VoiceSettings.fromJson({}).heardLog, isFalse);
  });

  test("the KWin script names Yankı's window and undoes itself", () {
    expect(KwinPlacement.script(true), contains('"tr.com.lifeos.yanki"'));
    expect(KwinPlacement.script(true), contains('const on = true;'));
    expect(KwinPlacement.script(false), contains('const on = false;'));
  });
}
