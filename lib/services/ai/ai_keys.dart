import 'dart:io';

/// The API services Yankı asks itself, with the person's own key.
enum ApiService { gemini }

/// What the service said of a key.
enum KeyCheck { works, refused, unreachable }

/// Keys kept in the desktop's keyring (libsecret, `secret-tool`), never in
/// a file; `GEMINI_API_KEY` in the environment stands in for one.
abstract final class GroqChat {
  static const _service = 'lifeos-yanki';

  static Future<String?> key(ApiService service) async {
    final env = Platform.environment['${service.name.toUpperCase()}_API_KEY'];
    if (env != null && env.trim().isNotEmpty) return env.trim();
    try {
      final r = await Process.run('secret-tool', [
        'lookup',
        'service',
        _service,
        'anahtar',
        service.name,
      ]).timeout(const Duration(seconds: 5));
      final k = '${r.stdout}'.trim();
      return r.exitCode == 0 && k.isNotEmpty ? k : null;
    } catch (_) {
      return null;
    }
  }

  /// Whether Google takes [key]: its list of models asked for, which costs
  /// nothing.
  static Future<KeyCheck> check(String key) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(
        Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models?pageSize=1',
        ),
      );
      request.headers.set('x-goog-api-key', key.trim());
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      await response.drain<void>();
      return switch (response.statusCode) {
        200 => KeyCheck.works,
        400 || 401 || 403 => KeyCheck.refused,
        _ => KeyCheck.unreachable,
      };
    } catch (_) {
      return KeyCheck.unreachable;
    } finally {
      client.close(force: true);
    }
  }

  /// [value] kept for [service]; empty, forgotten.
  static Future<bool> setKey(ApiService service, String value) async {
    try {
      if (value.trim().isEmpty) {
        final r = await Process.run('secret-tool', [
          'clear',
          'service',
          _service,
          'anahtar',
          service.name,
        ]);
        return r.exitCode == 0;
      }
      final p = await Process.start('secret-tool', [
        'store',
        '--label=LifeOS Yankı · ${service.name}',
        'service',
        _service,
        'anahtar',
        service.name,
      ]);
      p.stdin.write(value.trim());
      await p.stdin.close();
      // Read back: a keyring that is shut can say it was kept.
      return await p.exitCode == 0 && await key(service) != null;
    } catch (_) {
      return false;
    }
  }
}

/// What the voice spent; Yankı keeps no account of it.
abstract final class AiUsage {
  static Future<void> add(
    ApiService service, {
    int input = 0,
    int output = 0,
  }) async {}
}
