import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../l10n/dil.dart';
import '../mcp/mcp_client.dart';
import '../mcp/mcp_servers.dart';

/// The AI programs on this computer Yankı hands work to.
enum AiProvider {
  claude('claude', 'Claude'),
  codex('codex', 'Codex (ChatGPT)');

  const AiProvider(this.command, this.label);
  final String command, label;
}

class AiStatus {
  const AiStatus(this.provider, {this.path, this.signedIn = false});
  final AiProvider provider;
  final String? path;
  final bool signedIn;
  bool get usable => path != null && signedIn;
}

/// How hard the program thinks.
enum AiTier {
  normal('medium'),
  strong('high');

  const AiTier(this.effort);
  final String effort;
}

class AiFailure implements Exception {
  const AiFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// What the program shows while it works.
sealed class AiEvent {
  const AiEvent();
}

/// A tool it calls.
class AiStep extends AiEvent {
  const AiStep(this.id, this.tool, {this.args = const {}, this.done = false});
  final String id, tool;
  final Map<String, Object?> args;
  final bool done;

  String get label {
    final name = tool.replaceAll('_', ' ');
    return done ? l('{0} tamam', [name]) : l('{0} çalışıyor', [name]);
  }
}

/// Claude's conversation for one voice session, gone on with.
class AiThread {
  AiThread(this.place);
  final String place;
  final ids = <AiProvider, String>{};

  /// Where Claude runs for this thread: one private folder for all its
  /// questions, as `--resume` finds a conversation by the folder it was
  /// held in.
  Future<Directory>? _folder;
  Future<Directory> folder() =>
      _folder ??= AiAssistant.privateTemp('lifeos-yanki-$place-');

  /// The thread is over: its folder goes.
  void close() {
    final f = _folder;
    _folder = null;
    if (f != null) unawaited(f.then(AiAssistant.removeTemp, onError: (_) {}));
  }
}

/// Yankı's AI switches. The voice is turned on in its own settings
/// ([VoiceSettings.on]); there is no further consent to give here: Yankı
/// is the person's own program, asking their own subscriptions.
class AiSettings {
  const AiSettings();

  static final on = ValueNotifier<bool>(true);

  bool get enabled => true;
  bool get consented => true;
  bool get lifeosMcp => true;

  static Future<AiSettings> load() async => const AiSettings();
  static Future<AiSettings> reload() async => const AiSettings();
}

/// Claude Code and Codex, as Yankı runs them.
abstract final class AiAssistant {
  static bool get shown => Platform.isLinux;

  static List<String> _searchPath(Map<String, String> env) {
    final home = env['HOME'] ?? '';
    return {
      ...(env['PATH'] ?? '').split(':').where((d) => d.isNotEmpty),
      if (home.isNotEmpty) ...[
        p.join(home, '.local', 'bin'),
        p.join(home, '.npm-global', 'bin'),
        p.join(home, '.claude', 'local'),
        p.join(home, '.bun', 'bin'),
        p.join(home, '.local', 'share', 'pnpm'),
      ],
      '/usr/local/bin',
      '/usr/bin',
    }.toList();
  }

  static String? find(String command) {
    for (final dir in _searchPath(Platform.environment)) {
      final f = File(p.join(dir, command));
      if (f.existsSync()) return f.path;
    }
    return null;
  }

  /// The program's environment: the PATH it is found under made whole.
  static Map<String, String> environment() {
    final env = Map<String, String>.of(Platform.environment);
    env['PATH'] = _searchPath(env).join(':');
    env['NO_COLOR'] = '1';
    return env;
  }

  static void stop(Process process) => process.kill();

  /// A temporary folder only this user can enter (createTemp already makes
  /// it so on Linux; said again, not trusted to the platform).
  static Future<Directory> privateTemp(String prefix) async {
    final dir = await Directory.systemTemp.createTemp(prefix);
    if (!Platform.isWindows) await Process.run('chmod', ['700', dir.path]);
    return dir;
  }

  static Future<void> removeTemp(Directory dir) async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  }

  static Future<AiStatus> status(AiProvider provider) async {
    final path = find(provider.command);
    if (path == null) return AiStatus(provider);
    try {
      switch (provider) {
        case AiProvider.claude:
          final r = await Process.run(path, [
            'auth',
            'status',
            '--json',
          ], environment: environment()).timeout(const Duration(seconds: 20));
          final json = jsonDecode('${r.stdout}');
          return AiStatus(
            provider,
            path: path,
            signedIn: json is Map && json['loggedIn'] == true,
          );
        case AiProvider.codex:
          final r = await Process.run(path, [
            'login',
            'status',
          ], environment: environment()).timeout(const Duration(seconds: 20));
          final said = '${r.stdout}\n${r.stderr}'.toLowerCase();
          return AiStatus(
            provider,
            path: path,
            signedIn:
                said.contains('logged in') && !said.contains('not logged'),
          );
      }
    } catch (_) {
      return AiStatus(provider, path: path);
    }
  }

  static Future<List<AiStatus>> statuses() =>
      Future.wait([for (final p in AiProvider.values) status(p)]);

  static const _system =
      'Sen LifeOS Yankı’nın arka plandaki yardımcısısın: kullanıcı sesli '
      'konuşuyor, sesli ajan ağır işleri sana devrediyor. Türkçe, kısa ve '
      'doğru cevap ver; cevabın sesli okunacak. Elindeki MCP araçlarını '
      '(LifeOS Folio, LifeOS Linux ve kullanıcının eklediği sunucular) '
      'gerektiğinde kullan; bilmediğini uydurma, bulamadığını söyle.';

  /// The tools Claude may run without asking: those that only read, of
  /// every server on; and those it may never run: every changing one, and
  /// every tool of a server that did not say what it has. Listed once a
  /// session; changes need the voice, which asks the person on screen.
  static Future<({List<String> allowed, List<String> denied})>
  _toolRules() async {
    final servers = await McpServers.instance.load();
    final allowed = <String>[], denied = <String>[];
    await Future.wait([
      for (final s in servers)
        if (s.on)
          () async {
            final c = McpClient(s);
            try {
              await c.declarations().timeout(const Duration(seconds: 25));
              final reading = c.readOnly, changing = c.changing;
              if (reading.isEmpty && changing.isEmpty) {
                // Not answering (or nothing listed): none of its tools is
                // known to only read, so the whole server is denied.
                denied.add('mcp__${s.id}');
              }
              for (final t in reading) {
                allowed.add('mcp__${s.id}__$t');
              }
              for (final t in changing) {
                denied.add('mcp__${s.id}__$t');
              }
            } catch (_) {
              denied.add('mcp__${s.id}');
            } finally {
              c.close();
            }
          }(),
    ]);
    return (allowed: allowed, denied: denied);
  }

  static ({List<String> allowed, List<String> denied})? _rulesCache;
  static DateTime? _rulesAt;

  /// The flags that keep `claude -p` to reading, whatever the person's own
  /// Claude settings say: `--restricted` ignores the user, project and
  /// local settings files (their allow rules, defaultMode and hooks; the
  /// sign-in is not in them), `dontAsk` denies every tool not allowed
  /// here, nobody is there to answer a prompt, and every changing tool is
  /// denied by name besides (a deny rule wins over any allow rule).
  @visibleForTesting
  static List<String> permissionArgs(
    List<String> allowed,
    List<String> denied,
  ) => [
    '--restricted',
    '--permission-mode',
    'dontAsk',
    '--permission-prompts',
    'none',
    if (allowed.isNotEmpty) ...['--allowedTools', allowed.join(',')],
    if (denied.isNotEmpty) ...['--disallowedTools', denied.join(',')],
    '--tools',
    '',
  ];

  /// [prompt] asked of Claude Code (`claude -p`), with the MCP servers on;
  /// its answer's text.
  /// Claude Code's model and effort, as Yankı's settings say (empty: the
  /// program's own, and the asked tier's).
  static String claudeModel = '', claudeEffort = '';

  static Future<String> ask(
    AiProvider provider,
    String prompt, {
    AiTier? tier,
    void Function(AiEvent event)? onEvent,
    AiThread? thread,
    Future<void>? cancel,
  }) async {
    if (provider != AiProvider.claude) {
      throw AiFailure(
        l('{0} burada yalnız sesle kullanılır.', [provider.label]),
      );
    }
    final path = find(provider.command);
    if (path == null) throw AiFailure(l('Claude Code kurulu değil.'));
    var cancelled = false;
    unawaited(cancel?.then((_) => cancelled = true));
    final at = _rulesAt;
    if (_rulesCache == null ||
        at == null ||
        DateTime.now().difference(at) > const Duration(minutes: 10)) {
      _rulesCache = await _toolRules();
      _rulesAt = DateTime.now();
    }
    final rules = _rulesCache!;
    if (cancelled) throw AiFailure(l('Claude cevap vermedi.'));
    // The MCP servers' settings may hold their secrets (`env`): in a file
    // only this user can read, not on a command line every user can see.
    final run = await privateTemp('lifeos-yanki-run-');
    try {
      final config = File(p.join(run.path, 'mcp.json'));
      await config.writeAsString('');
      if (!Platform.isWindows) await Process.run('chmod', ['600', config.path]);
      await config.writeAsString(jsonEncode(McpServers.instance.claudeConfig()));
      final folder = thread == null ? run : await thread.folder();
      return await _run(
        path,
        provider,
        prompt,
        config: config.path,
        folder: folder.path,
        rules: rules,
        tier: tier,
        onEvent: onEvent,
        thread: thread,
        cancel: cancel,
      );
    } finally {
      await removeTemp(run);
    }
  }

  static Future<String> _run(
    String path,
    AiProvider provider,
    String prompt, {
    required String config,
    required String folder,
    required ({List<String> allowed, List<String> denied}) rules,
    AiTier? tier,
    void Function(AiEvent event)? onEvent,
    AiThread? thread,
    Future<void>? cancel,
  }) async {
    final resume = thread?.ids[provider];
    final process = await Process.start(
      path,
      [
        '-p',
        '--system-prompt',
        _system,
        if (claudeModel.isNotEmpty) ...['--model', claudeModel],
        if (claudeEffort.isNotEmpty) ...[
          '--effort',
          claudeEffort,
        ] else if (tier != null) ...[
          '--effort',
          tier.effort,
        ],
        '--mcp-config',
        config,
        '--strict-mcp-config',
        ...permissionArgs(rules.allowed, rules.denied),
        '--output-format',
        'stream-json',
        '--verbose',
        if (resume != null) ...['--resume', resume],
        if (thread == null) '--no-session-persistence',
        '--disable-slash-commands',
      ],
      workingDirectory: folder,
      environment: environment(),
    );
    // Stopped from the screen: the program and its MCP servers end. A
    // cancel that came before the start kills it at once.
    unawaited(cancel?.then((_) => process.kill()));
    String? result;
    String? failure;
    final err = StringBuffer();
    final reading = Future.wait([
      process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .forEach((line) {
            Object? e;
            try {
              e = jsonDecode(line);
            } catch (_) {
              return;
            }
            if (e is! Map) return;
            if (e['session_id'] case final String id when thread != null) {
              thread.ids[provider] = id;
            }
            switch (e['type']) {
              case 'assistant':
                for (final c
                    in ((e['message'] as Map?)?['content'] as List?) ??
                        const []) {
                  if (c is Map && c['type'] == 'tool_use') {
                    final name = '${c['name']}'.replaceFirst(
                      RegExp(r'^mcp__[a-z0-9_]+?__'),
                      '',
                    );
                    onEvent?.call(
                      AiStep(
                        '${c['id']}',
                        name,
                        args:
                            (c['input'] as Map?)?.cast<String, Object?>() ??
                            const {},
                      ),
                    );
                  }
                }
              case 'user':
                for (final c
                    in ((e['message'] as Map?)?['content'] as List?) ??
                        const []) {
                  if (c is Map && c['type'] == 'tool_result') {
                    onEvent?.call(
                      AiStep('${c['tool_use_id']}', '', done: true),
                    );
                  }
                }
              case 'result':
                if (e['is_error'] == true) {
                  failure = '${e['result'] ?? e['subtype'] ?? 'hata'}';
                } else {
                  result = '${e['result'] ?? ''}';
                }
            }
          }),
      process.stderr.transform(utf8.decoder).forEach(err.write),
    ]);
    process.stdin.write(prompt);
    await process.stdin.close();
    final code = await process.exitCode.timeout(
      const Duration(minutes: 10),
      onTimeout: () {
        process.kill();
        return -1;
      },
    );
    await reading;
    if (result case final r? when r.trim().isNotEmpty) return r.trim();
    if (failure case final f?) throw AiFailure(f);
    final said = err.toString().trim().split('\n').last;
    throw AiFailure(
      code == -1
          ? l('Claude 10 dakikada bitiremedi.')
          : said.isEmpty
          ? l('Claude cevap vermedi.')
          : said,
    );
  }
}

/// Which program answers a written or handed-on question.
abstract final class AiRelay {
  static Future<AiProvider?> usable(AiSettings settings) async {
    final s = await AiAssistant.status(AiProvider.claude);
    return s.usable ? AiProvider.claude : null;
  }
}
