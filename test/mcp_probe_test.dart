import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/services/mcp/mcp_client.dart';
import 'package:lifeos_yanki/services/mcp/mcp_servers.dart';
import 'package:lifeos_yanki/services/voice/live_tools.dart';

/// Talks to the MCP servers on this computer, where they are installed
/// (`YANKI_MCP=1 flutter test test/mcp_probe_test.dart`).
void main() {
  final live = Platform.environment['YANKI_MCP'] == '1';
  test('LifeOS Linux answers', () async {
    final lifeos = McpServers.which('lifeos');
    if (!live || lifeos == null) return;
    final (n, err) = await McpClient.probe(
      McpServerConfig(
        id: 'lifeos',
        name: 'LifeOS',
        command: lifeos,
        args: const ['mcp', 'sun'],
      ),
    );
    // ignore: avoid_print
    print('lifeos: $n araç ${err ?? ''}');
    expect(n, greaterThan(0));
  });
  test('LifeOS Folio answers', () async {
    final folio = McpServers.folioProgram;
    if (!live || folio == null) return;
    final c = McpClient(
      McpServerConfig(
        id: 'folio',
        name: 'Folio',
        command: folio,
        args: const ['--mcp', '--dis'],
        approve: false,
      ),
    );
    final tools = await c.declarations();
    // ignore: avoid_print
    print('folio: ${tools.length} araç ${c.lastError ?? ''}');
    // ignore: avoid_print
    print([for (final t in tools.take(12)) t['name']]);
    if (tools.any((t) => t['name'] == 'ajanda')) {
      final a = await c.call('ajanda', const {});
      // ignore: avoid_print
      print('ajanda: ${a.length > 200 ? a.substring(0, 200) : a}');
    }
    c.close();
  });
  // YANKI_LIFEOS=<a lifeos program> (the installed one by default): its
  // reading tools run without an ask, its changing ones ask first.
  test('LifeOS reads without asking and asks before a change', () async {
    final lifeos =
        Platform.environment['YANKI_LIFEOS'] ?? McpServers.which('lifeos');
    if (!live || lifeos == null) return;
    final asked = <String>[];
    final c = McpClient(
      McpServerConfig(
        id: 'lifeos',
        name: 'LifeOS Linux',
        command: lifeos,
        args: const ['mcp', 'sun'],
        builtIn: true,
      ),
      approve: (title, detail, {server, tool}) async {
        asked.add(tool ?? title);
        return false;
      },
    );
    final tools = await c.declarations();
    final names = {for (final t in tools) '${t['name']}'};
    // ignore: avoid_print
    print('lifeos: ${tools.length} araç, değiştiren: ${c.changing.length}');
    for (final t in tools) {
      final name = '${t['name']}';
      // Codex and Gemini take these names only.
      expect(
        RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(name),
        isTrue,
        reason: name,
      );
      expect((t['inputSchema'] as Map)['type'], 'object', reason: name);
    }
    for (final reading in [
      'lifeos_doctor',
      'lifeos_services',
      'lifeos_server_exec',
      'lifeos_settings',
    ]) {
      if (names.contains(reading)) {
        expect(
          c.changing.contains(reading.substring(7)),
          isFalse,
          reason: reading,
        );
      }
    }
    if (names.contains('lifeos_lifeos_read')) {
      final out = await c.call('lifeos_lifeos_read', {
        'command': ['sürümler', '--json'],
      });
      // ignore: avoid_print
      print('lifeos_read: ${out.length > 160 ? out.substring(0, 160) : out}');
      expect(out, isNot(contains('onay')));
      final refused = await c.call('lifeos_lifeos_read', {
        'command': ['mağaza', 'kur', 'vlc'],
      });
      expect(refused, contains('hata'));
    }
    expect(asked, isEmpty);
    final change = await c.call('lifeos_app_install', {'id': 'arch:vlc'});
    expect(asked, ['app_install']);
    expect(change, contains('onaylanmadi'));
    c.close();
  });
  // LifeOS's own apps (lifeos 21.12.2026): the voice's core names are the
  // server's, a reading one runs without an ask, a send asks first and,
  // refused, sends nothing.
  test('LifeOS apps: core names exist, a send asks first', () async {
    final lifeos =
        Platform.environment['YANKI_LIFEOS'] ?? McpServers.which('lifeos');
    if (!live || lifeos == null) return;
    final asked = <String>[];
    final c = McpClient(
      McpServerConfig(
        id: 'lifeos',
        name: 'LifeOS Linux',
        command: lifeos,
        args: const ['mcp', 'sun'],
        builtIn: true,
      ),
      approve: (title, detail, {server, tool}) async {
        asked.add('$tool|$title');
        return false;
      },
    );
    final names = {for (final t in await c.declarations()) '${t['name']}'};
    if (!names.contains('lifeos_agenda')) {
      c.close();
      return; // a lifeos before its apps' tools
    }
    for (final name in FolioLiveTools.lifeosCore) {
      final gated = name.contains('_phone_') || name.contains('_chat_');
      if (!gated) expect(names, contains(name));
    }
    final agenda = await c.call('lifeos_agenda', {'days': 1});
    expect(asked, isEmpty);
    expect(agenda, isNot(contains('onay')));
    if (names.contains('lifeos_phone_sms')) {
      final sent = await c.call('lifeos_phone_sms', {
        'number': '000',
        'text': 'deneme',
      });
      expect(asked, ['phone_sms|LifeOS Linux · SMS gönder']);
      expect(sent, contains('onaylanmadi'));
    }
    c.close();
  });
  test('an added server (a command that is not MCP) fails cleanly', () async {
    final (n, err) = await McpClient.probe(
      const McpServerConfig(id: 'yok', name: 'Yok', command: '/bin/false'),
    );
    expect(n, 0);
    expect(err, isNotNull);
  });
}
