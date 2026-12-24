import 'dart:async';
import 'dart:convert';

import '../mcp/mcp_client.dart';
import '../mcp/mcp_servers.dart';
import 'ajan_approval.dart';
import 'ajan_bridge.dart';
import 'general_tools.dart';

/// Tools as the voice's model sees them: declared, called, closed.
abstract class ToolHost {
  Future<List<Map<String, Object?>>> tools();

  /// The tool's answer as text, as the model reads it.
  Future<String> call(String name, Map<String, Object?> args);

  /// Pictures the last calls gave (a screenshot), as data URLs: for a
  /// voice that can look at them.
  List<String> takeImages();

  /// The conversation is over; the servers stay for the next one, but a
  /// yes given for the whole conversation (the screen) goes.
  void conversationEnded();
  Future<void> close();
}

/// Yankı's tools in a spoken conversation: what is not any program's
/// ([AjanGeneralTools]: the rates, the weather, the news, music) and every
/// MCP server turned on ([McpServers]): LifeOS Folio's, LifeOS Linux's and
/// those the person added. One that changes anything asks first, on
/// Yankı's screen ([AjanApprovals]).
class AjanToolHost implements ToolHost {
  AjanToolHost(
    List<McpClient> clients, {
    AjanGeneralTools? general,
    Future<List<McpServerConfig>> Function()? servers,
  }) : _clients = [...clients],
       _servers = servers,
       _general = general ?? AjanGeneralTools();

  static Future<AjanToolHost> open() async => AjanToolHost(
    const [],
    servers: () => McpServers.instance.load(again: true),
  );

  /// The servers as the settings have them now; none in most tests.
  final Future<List<McpServerConfig>> Function()? _servers;

  /// A server added, changed or turned off in the settings holds in the
  /// next conversation. The servers were read once, and one turned on was
  /// not known until Yankı was started again (24.12.2026).
  Future<void> _follow() async {
    if (_servers == null) return;
    final wanted = [
      for (final s in await _servers())
        if (s.on && s.command.isNotEmpty) s,
    ];
    String as(McpServerConfig s) => jsonEncode(s.toJson()..remove('izinli'));
    final had = {for (final c in _clients) as(c.server): c};
    _clients
      ..clear()
      ..addAll([
        for (final s in wanted)
          had.remove(as(s)) ??
              McpClient(s, approve: AjanApprovals.instance.request),
      ]);
    for (final c in had.values) {
      _late.remove(c);
      c.leave();
    }
  }

  /// Servers that did not list their tools in time: asked again each
  /// conversation, without holding it up.
  final _late = <McpClient>{};

  /// Kept with a tool for [FolioLiveTools]: whose it is, and whether the
  /// person added that server. Not sent to any model.
  static const server = '_sunucu', added = '_eklenen';

  /// What is asked of UYAP: done by the open Folio, started for it.
  static const _uyap = {'uyap_guncelle', 'evrak_indir'};

  final List<McpClient> _clients;
  final AjanGeneralTools _general;

  @override
  Future<List<Map<String, Object?>>> tools() async {
    await _follow();
    final asked = [..._clients];
    final listed = await Future.wait([
      for (final c in asked)
        c.declarations().timeout(
          _late.contains(c)
              ? const Duration(milliseconds: 400)
              : const Duration(seconds: 25),
          onTimeout: () => const [],
        ),
    ]);
    for (final (i, c) in asked.indexed) {
      listed[i].isEmpty ? _late.add(c) : _late.remove(c);
    }
    return [
      ...AjanGeneralTools.declarations,
      for (final (i, c) in asked.indexed)
        for (final t in listed[i])
          {...t, server: c.server.name, if (!c.server.builtIn) added: true},
    ];
  }

  /// Before Yankı works on the desktop itself: its own full screen goes out
  /// of the way (main.dart), or it would be all there is to see and click.
  static Future<void> Function()? beforeDesktop;

  static bool worksOnDesktop(String name) =>
      name == 'site_ac' ||
      name == 'lifeos_app_open' ||
      name.startsWith('lifeos_screen_');

  @override
  Future<String> call(String name, Map<String, Object?> args) async {
    if (worksOnDesktop(name)) await beforeDesktop?.call();
    if (AjanGeneralTools.names.contains(name)) {
      return jsonEncode(await _general.call(name, args));
    }
    for (final c in _clients) {
      if (!c.owns(name)) continue;
      if (c.server.id == McpServers.folioId && _uyap.contains(name)) {
        // The request waits in Folio's folder; Folio does it once open.
        unawaited(AjanBridge.wakeFolio());
      }
      return c.call(name, args);
    }
    return jsonEncode({'durum': 'yok', 'aciklama': 'Bu adla bir araç yok.'});
  }

  @override
  List<String> takeImages() => [for (final c in _clients) ...c.takeImages()];

  @override
  void conversationEnded() {
    for (final c in _clients) {
      c.conversationEnded();
    }
  }

  @override
  Future<void> close() async {
    for (final c in _clients) {
      c.close();
    }
  }
}
