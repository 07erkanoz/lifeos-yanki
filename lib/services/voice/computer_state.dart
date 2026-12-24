import 'dart:io';

/// How this computer is now, in a few numbers a voice can say: the
/// processor, the memory, the disks, the battery and what uses the most
/// memory. Read from the system itself in a third of a second; what is
/// wrong and how to put it right is LifeOS's doctor's (twenty seconds).
abstract final class ComputerState {
  static Future<Map<String, Object?>> read() async {
    if (!Platform.isLinux) return {'hata': 'yalnız Linux’ta okunur'};
    Future<String> file(String path) async {
      try {
        return await File(path).readAsString();
      } catch (_) {
        return '';
      }
    }

    Future<String> run(String program, List<String> args) async {
      try {
        final r = await Process.run(
          program,
          args,
          environment: {'LC_ALL': 'C.UTF-8'},
        ).timeout(const Duration(seconds: 5));
        return '${r.stdout}';
      } catch (_) {
        return '';
      }
    }

    final before = await file('/proc/stat');
    final [disks, programs, _] = await Future.wait([
      run('df', [
        '-B1',
        '--output=source,target,size,avail,pcent',
        for (final t in ['tmpfs', 'devtmpfs', 'efivarfs', 'overlay']) ...[
          '-x',
          t,
        ],
      ]),
      run('ps', ['-eo', 'rss=,comm=']),
      Future<String>.delayed(const Duration(milliseconds: 300), () => ''),
    ]);
    return from(
      before: before,
      after: await file('/proc/stat'),
      memory: await file('/proc/meminfo'),
      disks: disks,
      programs: programs,
      uptime: await file('/proc/uptime'),
      battery: await _battery(file),
    );
  }

  /// "87 Charging" of the computer's own battery; empty without one (a
  /// mouse's or a headset's is not the computer's).
  static Future<String> _battery(Future<String> Function(String) file) async {
    try {
      final all = Directory('/sys/class/power_supply').listSync();
      for (final d in all) {
        if ((await file('${d.path}/type')).trim() != 'Battery') continue;
        if ((await file('${d.path}/scope')).trim() == 'Device') continue;
        final full = (await file('${d.path}/capacity')).trim();
        if (full.isEmpty) continue;
        return '$full ${(await file('${d.path}/status')).trim()}';
      }
    } catch (_) {}
    return '';
  }

  /// From the system's own files, apart for the tests.
  static Map<String, Object?> from({
    String before = '',
    String after = '',
    String memory = '',
    String disks = '',
    String programs = '',
    String uptime = '',
    String battery = '',
  }) {
    double gb(num bytes) => (bytes / 1e8).round() / 10;
    // Memory is sold and spoken of by 1024s: 32 GB, not 34.
    double ram(num bytes) => (bytes / (1 << 30) * 10).round() / 10;
    final kb = {
      for (final m in RegExp(
        r'^(\w+):\s+(\d+)',
        multiLine: true,
      ).allMatches(memory))
        m[1]!: int.parse(m[2]!) * 1024,
    };
    final total = kb['MemTotal'] ?? 0;
    final used = total - (kb['MemAvailable'] ?? 0);
    final swap = kb['SwapTotal'] ?? 0;
    final minutes =
        (double.tryParse(uptime.trim().split(' ').first) ?? 0) ~/ 60;
    final power = battery.split(' ');
    final charge = int.tryParse(power.first);
    return {
      if (_busy(before, after) case final cpu?) 'islemci_yuzde': cpu,
      if (total > 0)
        'bellek': {
          'toplam_gb': ram(total),
          'dolu_gb': ram(used),
          'dolu_yuzde': (used * 100 / total).round(),
        },
      if (swap > 0)
        'takas_dolu_yuzde': ((swap - (kb['SwapFree'] ?? swap)) * 100 / swap)
            .round(),
      'diskler': _disks(disks, gb),
      if (charge != null)
        'pil': {
          'yuzde': charge,
          'sarj_oluyor': power.length > 1 && power[1] == 'Charging',
        },
      if (minutes > 0)
        'acik_kaldigi_sure': minutes < 60
            ? '$minutes dakika'
            : '${minutes ~/ 60} saat ${minutes % 60} dakika',
      'en_cok_bellek_kullanan': _programs(programs, ram),
    };
  }

  static int? _busy(String before, String after) {
    List<int>? line(String s) {
      final first = s.split('\n').first.split(RegExp(r'\s+'));
      if (first.first != 'cpu' || first.length < 9) return null;
      // user nice system idle iowait irq softirq steal; the guests' time
      // is in the user's already.
      return [for (final n in first.sublist(1, 9)) int.tryParse(n) ?? 0];
    }

    final a = line(before), b = line(after);
    if (a == null || b == null) return null;
    int all(List<int> l) => l.fold(0, (s, n) => s + n);
    final passed = all(b) - all(a);
    if (passed <= 0) return null;
    final idle = b[3] + b[4] - a[3] - a[4];
    return ((passed - idle) * 100 / passed).round().clamp(0, 100);
  }

  /// One line a disk: btrfs shows one disk at several places.
  static List<Map<String, Object?>> _disks(String df, double Function(num) gb) {
    final seen = <String>{};
    final out = <Map<String, Object?>>[];
    for (final line in df.split('\n').skip(1)) {
      final m = RegExp(r'^(\S+)\s+(.+?)\s+(\d+)\s+(\d+)\s+(\d+)%$')
          .firstMatch(line.trim());
      if (m == null || !m[1]!.startsWith('/dev/')) continue;
      if (m[1]!.startsWith('/dev/loop')) continue;
      final place = m[2]!;
      if (place.startsWith('/boot') || place.startsWith('/efi')) continue;
      if (!seen.add(m[1]!)) continue;
      out.add({
        'yer': place,
        'dolu_yuzde': int.parse(m[5]!),
        'bos_gb': gb(int.parse(m[4]!)),
      });
      if (out.length == 5) break;
    }
    return out;
  }

  static List<String> _programs(String ps, double Function(num) gb) {
    final sum = <String, int>{};
    for (final m in RegExp(
      r'^\s*(\d+)\s+(.+?)\s*$',
      multiLine: true,
    ).allMatches(ps)) {
      sum[m[2]!] = (sum[m[2]!] ?? 0) + int.parse(m[1]!) * 1024;
    }
    final most = sum.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in most.take(3)) '${e.key}: ${gb(e.value)} GB'];
  }
}
