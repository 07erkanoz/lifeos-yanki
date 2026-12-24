import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../l10n/dil.dart';
import 'mcp_servers.dart';

/// One MCP server's tools for Yankı's voice, run over standard input and
/// output. A tool that can change anything runs only after the person's
/// yes ([approve]), when the server asks for it ([McpServerConfig.approve]).
class McpClient {
  McpClient(this.server, {this.approve});

  final McpServerConfig server;

  /// The person's yes to [title] with [detail] for [tool] (its own name)
  /// of this server; null when it cannot be asked. Without it nothing that
  /// changes anything runs.
  final Future<bool?> Function(
    String title,
    String detail, {
    String? server,
    String? tool,
  })?
  approve;

  /// Whether [tool] (as the server lists it) can change anything: not
  /// marked read-only, or marked destructive. A reading tool never asks.
  /// A server not built in that runs any command it is given (`*_exec`)
  /// is not taken at its word; LifeOS's own `*_exec` tools refuse every
  /// command that is not on its reading list (`readonly.check`), so
  /// they read ([trusted]).
  static bool changes(Map tool, {bool trusted = false}) {
    final a = tool['annotations'];
    final name = '${tool['name']}';
    if (!trusted && name.endsWith('_exec')) return true;
    if (a is! Map) return true;
    return a['readOnlyHint'] != true || a['destructiveHint'] == true;
  }

  /// The changing tools of this server, by their own names (for Claude's
  /// `--disallowedTools`).
  Set<String> get changing => {..._changing};

  final _changing = <String>{};
  final _destructive = <String>{};
  final _titles = <String, String>{};

  /// Whether "hep izin ver" is offered for [tool] of [server]. Never for
  /// what cannot be taken back or reaches someone else (22.12.2026): a
  /// deletion, LifeOS's `lifeos` tool (any command at all), its support
  /// tools on another's computer, a call or a message, and the screen,
  /// whose one yes is the conversation's.
  static bool mayAllowAlways(
    McpServerConfig server,
    String tool, {
    bool destructive = false,
  }) {
    if (destructive || screenControl(tool)) return false;
    if (server.id != McpServers.lifeosId) return true;
    return tool != 'lifeos' &&
        tool != 'nearby_send' &&
        !tool.startsWith('support_') &&
        !tool.startsWith('phone_') &&
        !tool.startsWith('chat_');
  }

  /// Every change is asked about (Settings › Onay › Her değişiklikte);
  /// otherwise only what [asks] names.
  static bool everyChange = false;

  /// LifeOS's changing tools that run without asking: what they do is seen
  /// at once and undone as easily, and the screen's are run only where the
  /// person turned the computer's control on. A tool not named here (a
  /// deletion, an installation, a setting, a server, a message, a call…,
  /// or one a later LifeOS adds) asks.
  static const _lifeosFree = {
    'app_open',
    'brightness_set',
    'session_lock',
    'agenda_add',
    'agenda_edit',
    'phone_call_control',
    'nearby_ring',
    'cast_start',
    'cast_stop',
    'tv_play',
  };

  /// Whether [tool] of [server], a changing one, waits for the person's yes:
  /// what cannot be taken back or reaches someone else (24.12.2026: "her
  /// şeyde onay almamalı"; Yankı asked before opening a web site).
  static bool asks(
    McpServerConfig server,
    String tool, {
    bool destructive = false,
    bool marked = true,
  }) {
    if (!server.approve) return false;
    if (everyChange) return true;
    if (server.id == McpServers.lifeosId) {
      return !_lifeosFree.contains(tool) && !tool.startsWith('screen_');
    }
    if (server.id == McpServers.folioId) return destructive;
    // Another server: only what it says itself can be undone runs unasked.
    return destructive || !marked;
  }

  bool _asks(String tool) => asks(
    server,
    tool,
    destructive: _destructive.contains(tool),
    marked: _marked.contains(tool),
  );

  /// The tools that say of themselves that they destroy nothing.
  final _marked = <String>{};

  bool _always(String tool) =>
      mayAllowAlways(server, tool, destructive: _destructive.contains(tool));

  /// Runs without asking: allowed for good, and still a tool that may be.
  bool _free(String tool) =>
      _always(tool) && McpServers.instance.isAllowed(server, tool);

  /// The tools that only read, by their own names: Claude may run them
  /// without asking.
  Set<String> get readOnly => {
    for (final n in _titles.keys)
      if (!_changing.contains(n)) n,
  };

  _Link? _link;

  /// Every server started and not yet ended, to end them all when Yankı
  /// does ([endAll]).
  static final _running = <Process>{};

  static void endAll() {
    for (final p in _running) {
      p.kill();
    }
    _running.clear();
  }

  var _next = 0;
  List<Map<String, Object?>>? _tools;
  String? lastError;

  /// How long an answer is waited for. A change that takes longer (an app
  /// being installed) goes on by itself; see [call].
  @visibleForTesting
  static Duration patience = const Duration(seconds: 90);

  /// Told when a change that outlasted [patience] ended: a desktop
  /// notification, as the conversation may be over by then.
  @visibleForTesting
  static Future<void> Function(String title, bool ok, String said) finished =
      _notifyFinished;

  static Future<void> _notifyFinished(
    String title,
    bool ok,
    String said,
  ) async {
    try {
      await Process.run('notify-send', [
        '--app-name=LifeOS Yankı',
        '--icon=tr.com.lifeos.Yanki',
        ok ? l('Bitti: {0}', [title]) : l('Tamamlanamadı: {0}', [title]),
        if (!ok) said.length > 300 ? '${said.substring(0, 300)}…' : said,
      ]);
    } catch (_) {}
  }

  Completer<Map<String, Object?>> _ask(
    _Link link,
    String method,
    Map<String, Object?> params, {
    bool changing = false,
  }) {
    final id = ++_next;
    final done = Completer<Map<String, Object?>>();
    link.waiting[id] = (done, changing);
    done.future.whenComplete(() => link.waiting.remove(id)).ignore();
    link.process.stdin.writeln(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      }),
    );
    return done;
  }

  Future<_Link>? _starting;

  Future<_Link> _started() async {
    if (_link case final l?) return l;
    return _starting ??= () async {
      try {
        final p = await Process.start(
          server.command,
          server.args,
          environment: server.env.isEmpty ? null : server.env,
        );
        final link = _Link(p);
        _running.add(p);
        // Written to a server that has just ended: its end is told below.
        p.stdin.done.ignore();
        final err = StringBuffer();
        p.stderr.transform(utf8.decoder).listen((s) {
          if (err.length < 4000) err.write(s);
        });
        p.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(
          (line) {
            try {
              final m = jsonDecode(line);
              if (m is! Map) return;
              if (m.containsKey('method')) {
                // The server asks something of Yankı (ping, roots…):
                // never taken for the answer to one of Yankı's calls.
                if (m['id'] case final Object id) _answer(p, id, m['method']);
                return;
              }
              if (m['id'] is int) {
                final w = link.waiting[m['id']]?.$1;
                if (w != null && !w.isCompleted) {
                  w.complete(m.cast<String, Object?>());
                }
              }
            } catch (_) {}
          },
        );
        unawaited(
          p.exitCode.then((code) {
            _running.remove(p);
            if (identical(_link, link) || _link == null) {
              final said = err.toString().trim();
              lastError = said.isEmpty ? l('çıktı ({0})', [code]) : said;
            }
            _drop(link);
          }),
        );
        try {
          await _ask(link, 'initialize', {
            'protocolVersion': '2025-06-18',
            'capabilities': {},
            'clientInfo': {'name': 'lifeos-yanki', 'version': '1'},
          }).future.timeout(const Duration(seconds: 20));
        } catch (_) {
          // Not answering its first question: never used half started.
          p.kill();
          rethrow;
        }
        p.stdin.writeln(
          jsonEncode({'jsonrpc': '2.0', 'method': 'notifications/initialized'}),
        );
        return _link = link;
      } finally {
        _starting = null;
      }
    }();
  }

  /// [link] ended: what waited on it is told so.
  void _drop(_Link link) {
    if (identical(_link, link)) _link = null;
    for (final (w, _) in link.waiting.values.toList()) {
      if (!w.isCompleted) w.completeError(StateError('${server.id} ended'));
    }
  }

  /// [link] is given to the change still running on it: later calls start
  /// a fresh server (LifeOS's answers one call at a time), and the reading
  /// ones queued behind that change are asked again there. Out of
  /// [_running], so that Yankı quitting does not cut the change off; its
  /// server ends by itself once its input closes.
  void _setAside(_Link link) {
    if (identical(_link, link)) _link = null;
    _running.remove(link.process);
    for (final (w, changing) in link.waiting.values.toList()) {
      if (!changing && !w.isCompleted) w.completeError(const _Moved());
    }
  }

  Future<void> _finishLater(
    _Link link,
    Future<Map<String, Object?>> answer,
    String title,
  ) async {
    var ok = false;
    var said = '';
    try {
      final r = await answer;
      final result = (r['result'] as Map?) ?? const {};
      ok = r['error'] == null && result['isError'] != true;
      said = r['error'] is Map
          ? '${(r['error'] as Map)['message']}'
          : _textOf(result);
    } catch (e) {
      said = '$e';
    }
    _retire(link);
    await finished(title, ok, said);
  }

  /// A server set aside ends with the last call it was kept for.
  void _retire(_Link link) {
    if (!identical(_link, link) &&
        link.waiting.values.every((w) => w.$1.isCompleted)) {
      link.process.kill();
    }
  }

  static String _textOf(Map result) => [
    for (final c in (result['content'] as List?) ?? const [])
      if (c is Map && c['type'] == 'text') '${c['text']}',
  ].join('\n');

  /// A request of the server's: `ping` answered, anything else told it
  /// is not offered (Yankı gives no roots, sampling or elicitation).
  static void _answer(Process p, Object id, Object? method) {
    try {
      p.stdin.writeln(
        jsonEncode(
          method == 'ping'
              ? {'jsonrpc': '2.0', 'id': id, 'result': {}}
              : {
                  'jsonrpc': '2.0',
                  'id': id,
                  'error': {'code': -32601, 'message': 'not supported'},
                },
        ),
      );
    } catch (_) {}
  }

  /// The tools given, as Yankı declares them (with the server's prefix);
  /// none when the server does not answer.
  Future<List<Map<String, Object?>>> declarations() async {
    if (_tools case final t?) return t;
    try {
      final link = await _started();
      final r = await _ask(
        link,
        'tools/list',
        {},
      ).future.timeout(const Duration(seconds: 20));
      final listed = (r['result'] as Map?)?['tools'];
      _changing.clear();
      _destructive.clear();
      _marked.clear();
      _titles.clear();
      final tools = <Map<String, Object?>>[];
      for (final t in listed is List ? listed : const []) {
        if (t is! Map || t['name'] is! String) continue;
        final name = t['name'] as String;
        final changing = changes(t, trusted: server.builtIn);
        if (changing) _changing.add(name);
        final destructive = (t['annotations'] as Map?)?['destructiveHint'];
        if (destructive == true) _destructive.add(name);
        if (destructive == false) _marked.add(name);
        _titles[name] = '${t['title'] ?? name}';
        final said = '${t['description'] ?? ''}';
        tools.add({
          'name': '${server.prefix}$name',
          'title': t['title'] ?? name,
          'description': server.prefix.isEmpty
              ? said
              : changing && _asks(name) && !_free(name)
              ? '${server.name}: $said Onay ister: ne yapacağını tek '
                    'cümleyle söyle ve aracı hemen çağır; araç '
                    'kullanıcının "evet" demesini ya da onaylamasını bekler. '
                    'Onaylanmazsa yeniden deneme.'
              : '${server.name}: $said',
          'inputSchema':
              t['inputSchema'] ?? {'type': 'object', 'properties': {}},
          'annotations': {
            'readOnlyHint': !changing,
            'destructiveHint':
                (t['annotations'] as Map?)?['destructiveHint'] == true,
            'idempotentHint': !changing,
            'openWorldHint':
                (t['annotations'] as Map?)?['openWorldHint'] == true,
          },
        });
      }
      lastError = null;
      return _tools = tools;
    } catch (e) {
      lastError ??= '$e';
      return const [];
    }
  }

  /// Whether [name] (with the prefix) is one of this server's.
  bool owns(String name) {
    if (!name.startsWith(server.prefix)) return false;
    return _titles.containsKey(name.substring(server.prefix.length));
  }

  /// [name] (with the prefix) asked of the server with [args]: its
  /// answer's text.
  Future<String> call(String name, Map<String, Object?> args) async {
    final bare = name.startsWith(server.prefix)
        ? name.substring(server.prefix.length)
        : name;
    if (_tools == null) await declarations();
    if (!_titles.containsKey(bare)) {
      return jsonEncode({
        'durum': 'yok',
        'aciklama': '${server.name} içinde bu adla bir araç yok.',
      });
    }
    if (_changing.contains(bare) &&
        _asks(bare) &&
        !_free(bare) &&
        !(_screenYes && screenControl(bare))) {
      final yes = await approve?.call(
        '${server.name} · ${_titles[bare]!}',
        detail(args),
        server: _always(bare) ? server.id : null,
        tool: bare,
      );
      if (yes == null) {
        return jsonEncode({
          'durum': 'onay_sorulamadi',
          'aciklama':
              'Bu araç değişiklik yapar ve kullanıcının onayı alınamadı. '
              'Kullanıcıya ne yapacağını söyle ve yeniden iste.',
        });
      }
      if (!yes) {
        return jsonEncode({
          'durum': 'onaylanmadi',
          'aciklama': 'Kullanıcı onaylamadı; hiçbir şey yapılmadı.',
        });
      }
      // One yes for the screen is for the whole conversation: a task on
      // the screen is tens of clicks and keys, each asked it was unusable.
      if (screenControl(bare)) _screenYes = true;
    }
    try {
      final r = await _run(bare, args);
      if (r == null) {
        return jsonEncode({
          'durum': 'suruyor',
          'aciklama':
              'İş başladı ve arka planda sürüyor; hata değil. Kullanıcıya '
              'uzun sürdüğünü ve bitince masaüstü bildirimi geleceğini söyle; '
              'aracı yeniden çağırma.',
        });
      }
      if (r['error'] case final Map e) {
        return jsonEncode({'durum': 'hata', 'aciklama': '${e['message']}'});
      }
      final result = (r['result'] as Map?) ?? const {};
      for (final c in (result['content'] as List?) ?? const []) {
        if (c is Map && c['type'] == 'image' && c['data'] is String) {
          _images.add(
            'data:${c['mimeType'] ?? 'image/png'};base64,${c['data']}',
          );
        }
      }
      var text = _textOf(result);
      if (_images.isNotEmpty) text = '$text\n(Ekran görüntüsü ekte.)';
      return result['isError'] == true
          ? jsonEncode({'durum': 'hata', 'aciklama': text})
          : text;
    } catch (e) {
      return jsonEncode({
        'durum': 'hata',
        'aciklama': '${server.name} yanıt vermedi.',
      });
    }
  }

  /// The server's answer; null when a change outlasts [patience] and goes
  /// on by itself (22.12.2026: a long install was reported as "yanıt
  /// vermedi" while it went on and finished).
  Future<Map<String, Object?>?> _run(
    String tool,
    Map<String, Object?> args, {
    bool again = true,
  }) async {
    final changing = _changing.contains(tool);
    final link = await _started();
    final answer = _ask(link, 'tools/call', {
      'name': tool,
      'arguments': args,
    }, changing: changing).future;
    try {
      final got = await answer.timeout(patience);
      _retire(link);
      return got;
    } on _Moved {
      if (!again) rethrow;
      return _run(tool, args, again: false);
    } on TimeoutException {
      _setAside(link);
      if (changing) {
        unawaited(_finishLater(link, answer, _titles[tool] ?? tool));
        return null;
      }
      // A reading call that hangs: its server goes, unless a change is
      // still at work there.
      answer.ignore();
      if (!link.waiting.values.any((w) => w.$2)) link.process.kill();
      rethrow;
    }
  }

  /// The conversation is over: its yes to the screen with it.
  void conversationEnded() => _screenYes = false;

  /// LifeOS's tools that drive the screen (`lifeos ekran denetim`): one
  /// yes covers them for the rest of the conversation.
  static bool screenControl(String tool) =>
      tool.startsWith('screen_') || tool == 'app_open';
  bool _screenYes = false;

  /// Pictures the last calls gave (a screenshot), as data URLs, taken once.
  final _images = <String>[];
  List<String> takeImages() {
    final out = [..._images];
    _images.clear();
    return out;
  }

  /// [args] as the person reads them: one "key: value" a line.
  static String detail(Map<String, Object?> args) {
    final lines = [
      for (final MapEntry(:key, :value) in args.entries)
        if (value != null && '$value'.isNotEmpty)
          '$key: ${value is String ? value : jsonEncode(value)}',
    ];
    return lines.isEmpty ? l('Ek bilgi yok.') : lines.join('\n');
  }

  /// Started and asked for its tools once: whether it answers, and how
  /// many tools it has (for the settings page).
  static Future<(int, String?)> probe(McpServerConfig server) async {
    final c = McpClient(server);
    try {
      final t = await c.declarations();
      return (t.length, t.isEmpty ? c.lastError : null);
    } finally {
      c.close();
    }
  }

  /// Not of the conversations any more (turned off in the settings): a
  /// change still running is let finish, and its server ends with it.
  void leave() {
    final link = _link;
    if (link != null && link.waiting.values.any((w) => w.$2)) {
      _link = null;
    } else {
      close();
    }
  }

  void close() {
    final link = _link;
    if (link == null) return;
    link.process.kill();
    _drop(link);
  }
}

/// One running server, and what is waited for from it: each call's answer,
/// and whether the call changes something.
class _Link {
  _Link(this.process);
  final Process process;
  final waiting = <int, (Completer<Map<String, Object?>>, bool)>{};
}

/// Asked of a server a long change has taken over: to be asked again.
class _Moved implements Exception {
  const _Moved();
}
