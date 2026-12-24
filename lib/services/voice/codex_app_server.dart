import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../ai/ai_assistant.dart';

/// `codex app-server` over stdio: JSON-RPC, one message per line.
///
/// The official binary, the user's own `codex login`; no token is read,
/// stored or forwarded here.
class CodexAppServer {
  CodexAppServer._(this._process);

  final Process _process;
  final _waiting = <int, Completer<Map<String, Object?>>>{};
  final _notifications = StreamController<Map<String, Object?>>.broadcast();
  int _next = 0;

  /// Requests the server makes of this client (`item/tool/call`): answer
  /// with the result, or throw for an error.
  Future<Map<String, Object?>> Function(
    String method,
    Map<String, Object?> params,
  )?
  onRequest;

  Stream<Map<String, Object?>> get notifications => _notifications.stream;

  final _exited = Completer<int>();

  /// Completes with the exit code once the process has ended, by itself
  /// or killed; every request then fails at once instead of timing out.
  Future<int> get exited => _exited.future;
  bool get hasExited => _exited.isCompleted;

  /// What the lawyer's own Codex loads that Folio's voice never uses:
  /// their MCP servers and plugins, each a program of its own (a node, a
  /// Python…). Folio gives its tools itself. Turned off for Folio's Codex
  /// only, their `config.toml` untouched: one Codex took 567 MB, now 192
  /// (23 Kasım 2026). Only its section names are read.
  static List<String> leanConfig([String? config]) {
    final env = Platform.environment;
    final home =
        env['CODEX_HOME'] ??
        '${env['HOME'] ?? env['USERPROFILE'] ?? ''}/.codex';
    String text;
    try {
      text = config ?? File('$home/config.toml').readAsStringSync();
    } catch (_) {
      text = '';
    }
    final servers = {
      for (final m in RegExp(
        r'^\[mcp_servers\.([A-Za-z0-9_-]+)\]',
        multiLine: true,
      ).allMatches(text))
        m.group(1)!,
    };
    final plugins = {
      for (final m in RegExp(
        r'^\[plugins\."([^"\]]+)"\]',
        multiLine: true,
      ).allMatches(text))
        m.group(1)!,
    };
    return [
      for (final s in servers) ...['-c', 'mcp_servers.$s.enabled=false'],
      for (final p in plugins) ...['-c', 'plugins."$p".enabled=false'],
      ...['-c', 'features.plugins=false', '-c', 'features.code_mode=false'],
    ];
  }

  /// [log]: where Codex's own log goes (no conversation text in it).
  static Future<CodexAppServer> start({
    String? cwd,
    String? log,
    String? program,
  }) async {
    // Found as Folio's questions find it: on Windows `codex.exe` itself,
    // not npm's `codex.cmd` (cmd.exe in between, and stopped apart).
    final process = await Process.start(
      program ?? AiAssistant.find('codex') ?? 'codex',
      [...leanConfig(), 'app-server'],
      workingDirectory: cwd,
      environment: {
        ...AiAssistant.environment(),
        if (log != null) 'RUST_LOG': 'info,codex_core=debug',
      },
    );
    final server = CodexAppServer._(process);
    // Writing to a process that has ended fails on stdin's own future;
    // unheard, that error would take the app down.
    process.stdin.done.then((_) {}, onError: (Object _) {});
    unawaited(process.exitCode.then(server._ended));
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(server._take);
    final sink = log == null ? null : File(log).openWrite();
    process.stderr.listen((b) => sink?.add(b));
    try {
      await server.request('initialize', {
        'clientInfo': {'name': 'lifeos-folio', 'version': '0'},
        'capabilities': {'experimentalApi': true},
      });
    } catch (_) {
      // Not left running behind a start that failed.
      await server.close();
      rethrow;
    }
    server._send({'method': 'initialized'});
    return server;
  }

  void _ended(int code) {
    if (_exited.isCompleted) return;
    _exited.complete(code);
    final waiting = [..._waiting.values];
    _waiting.clear();
    for (final done in waiting) {
      done.completeError(CodexError('Codex kapandı (çıkış kodu $code)'));
    }
  }

  void _send(Map<String, Object?> message) {
    if (hasExited) return;
    try {
      _process.stdin.writeln(jsonEncode(message));
    } catch (_) {
      // The pipe closed under it: [_ended] fails what waits.
    }
  }

  Future<Map<String, Object?>> request(
    String method,
    Map<String, Object?> params, {
    Duration timeout = const Duration(seconds: 60),
  }) {
    if (_exited.isCompleted) {
      return Future.error(CodexError('Codex kapalı: $method'));
    }
    final id = ++_next;
    final done = Completer<Map<String, Object?>>();
    _waiting[id] = done;
    _send({'id': id, 'method': method, 'params': params});
    return done.future.timeout(
      timeout,
      onTimeout: () {
        _waiting.remove(id);
        throw TimeoutException('$method cevap vermedi', timeout);
      },
    );
  }

  Future<void> _take(String line) async {
    final Map<String, Object?> m;
    try {
      m = (jsonDecode(line) as Map).cast<String, Object?>();
    } catch (_) {
      return;
    }
    final id = m['id'];
    final method = m['method'] as String?;
    if (method == null && id is int) {
      final done = _waiting.remove(id);
      if (done == null) return;
      if (m['error'] case final Map error) {
        done.completeError(CodexError('${error['message'] ?? error}'));
      } else {
        done.complete(((m['result'] as Map?) ?? {}).cast<String, Object?>());
      }
      return;
    }
    if (method == null) return;
    final params = ((m['params'] as Map?) ?? {}).cast<String, Object?>();
    if (id != null) {
      // A request of the server's.
      try {
        final handler = onRequest;
        if (handler == null) throw CodexError('desteklenmiyor: $method');
        _send({'id': id, 'result': await handler(method, params)});
      } catch (e) {
        _send({
          'id': id,
          'error': {'code': -32603, 'message': '$e'},
        });
      }
      return;
    }
    // Codex may still be speaking while it is closed.
    if (_notifications.isClosed) return;
    _notifications.add({'method': method, 'params': params});
  }

  Future<void> close() async {
    AiAssistant.stop(_process);
    await _notifications.close();
  }
}

class CodexError implements Exception {
  CodexError(this.message);
  final String message;
  @override
  String toString() => message;
}
