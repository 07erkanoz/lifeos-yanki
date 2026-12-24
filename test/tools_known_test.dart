import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/services/mcp/mcp_client.dart';
import 'package:lifeos_yanki/services/mcp/mcp_servers.dart';
import 'package:lifeos_yanki/services/voice/ajan_tools.dart';
import 'package:lifeos_yanki/services/voice/computer_state.dart';
import 'package:lifeos_yanki/services/voice/general_tools.dart';
import 'package:lifeos_yanki/services/voice/live_conversation.dart';
import 'package:lifeos_yanki/services/voice/live_tools.dart';
import 'package:lifeos_yanki/services/voice/tool_search.dart';

/// LifeOS's and Folio's tools as they listed them on 24.12.2026.
List<Map<String, Object?>> _real() {
  final j =
      jsonDecode(File('test/fixtures/araclar.json').readAsStringSync()) as Map;
  List<Map<String, Object?>> of(String id, String prefix, String name) => [
    for (final t in j[id] as List)
      {
        ...(t as Map).cast<String, Object?>(),
        'name': '$prefix${t['name']}',
        AjanToolHost.server: name,
      },
  ];
  return [
    ...AjanGeneralTools.declarations,
    ...of('folio', '', 'LifeOS Folio'),
    ...of('lifeos', 'lifeos_', 'LifeOS Linux'),
  ];
}

class _Host implements ToolHost {
  _Host(this.all);
  List<Map<String, Object?>> all;
  @override
  Future<List<Map<String, Object?>>> tools() async => all;
  @override
  Future<String> call(String name, Map<String, Object?> args) async => name;
  @override
  List<String> takeImages() => const [];
  @override
  void conversationEnded() {}
  @override
  Future<void> close() async {}
}

/// A server with one tool, `selam`, that answers after [wait] seconds.
Future<McpServerConfig> _server(
  Directory dir,
  String id, {
  int tools = 1,
  double wait = 0,
}) async {
  final f = File('${dir.path}/$id.py');
  await f.writeAsString('''
import json, sys, time
for line in sys.stdin:
    m = json.loads(line)
    if "id" not in m: continue
    if m["method"] == "tools/list": time.sleep($wait)
    r = {"tools": [{"name": "selam%d" % i, "description": "selam verir", "inputSchema": {"type": "object"}} for i in range($tools)]} if m["method"] == "tools/list" else {}
    print(json.dumps({"jsonrpc": "2.0", "id": m["id"], "result": r}), flush=True)
''');
  return McpServerConfig(
    id: id,
    name: 'Deneme $id',
    command: 'python3',
    args: [f.path],
  );
}

void main() {
  group('the tools are found by what is asked', () {
    final all = _real();
    for (final (need, tool) in [
      ('bilgisayarın durumu', 'bilgisayar_durumu'),
      ('PC nin durumunu kontrol et', 'bilgisayar_durumu'),
      ('pc durumu', 'bilgisayar_durumu'),
      ('BİLGİSAYARIN DURUMU', 'bilgisayar_durumu'),
      ('computer status', 'bilgisayar_durumu'),
      ('RAM kullanımı', 'bilgisayar_durumu'),
      ('işlemci ve bellek kullanımı', 'lifeos_processes'),
      ('diskte ne kadar yer var', 'bilgisayar_durumu'),
      ('pil durumu', 'bilgisayar_durumu'),
      ('bilgisayardaki sorunları bul', 'lifeos_doctor'),
      ('yazıcı durumu', 'lifeos_printers'),
      ('sunucu durumu', 'lifeos_server_status'),
      ('bilgisayarı güncelle', 'lifeos_updates_apply'),
      ('çevredeki wifi ağları', 'lifeos_wifi_scan'),
      ('ekran parlaklığını değiştir', 'lifeos_brightness_set'),
      ('açık pencereler', 'lifeos_windows'),
      ('uygulama kur', 'lifeos_app_install'),
      ('televizyonda film aç', 'lifeos_tv_play'),
      ('son depremler', 'lifeos_earthquakes'),
      ('eksik sürücüler', 'lifeos_drivers'),
      ('telefon rehberinde ara', 'lifeos_phone_contacts'),
      ('fotoğraflarım', 'lifeos_photos'),
      ('hava nasıl', 'hava_durumu'),
      ('dolar kuru', 'doviz_kuru'),
      ('dosyanın evrakları', 'dosya_evraklari'),
      ('tebligatı oku', 'tebligat_oku'),
    ]) {
      test(need, () {
        final names = [for (final t in ToolSearch.best(need, all)) t['name']];
        expect(names, contains(tool), reason: '$names');
      });
    }

    test('nothing fitting: every name, by whose it is', () {
      final out = FolioLiveTools.found('zzzz', {
        for (final t in all) '${t['name']}': t,
      });
      expect('${out['araclar']}', contains('LifeOS Linux: '));
      expect('${out['araclar']}', contains('LifeOS Folio: '));
    });
  });

  test('Gemini is shown the computer’s tools, and told it has them', () async {
    final box = FolioLiveTools(
      brain: (_) async => '',
      host: () async => _Host(_real()),
    );
    final d = await box.declarations();
    final names = {for (final t in d) t['name']};
    expect(
      names,
      containsAll([
        'bilgisayar_durumu',
        'lifeos_doctor',
        'lifeos_processes',
        'lifeos_printers',
        'lifeos_lifeos_read',
      ]),
    );
    // Live bills every declaration every turn: the rest are found.
    expect(names.length, lessThan(52));
    for (final t in d) {
      expect(t.keys, {'name', 'description', 'parametersJsonSchema'});
    }
    final find = d.firstWhere((t) => t['name'] == FolioLiveTools.findTool);
    expect('${find['description']}', contains('lifeos_wifi_scan'));
    expect(ajanFinds(), contains(FolioLiveTools.runTool));
  });

  test('a server the person added is at hand; a large one is found', () async {
    List<Map<String, Object?>> added(int n) => [
      ..._real(),
      for (var i = 0; i < n; i++)
        {
          'name': 'kira_arac$i',
          'description': 'x',
          AjanToolHost.server: 'Kira',
          AjanToolHost.added: true,
        },
    ];
    final host = _Host(added(3));
    final box = FolioLiveTools(brain: (_) async => '', host: () async => host);
    Future<int> shown() async => [
      for (final t in await box.declarations())
        if ('${t['name']}'.startsWith('kira_')) t,
    ].length;
    expect(await shown(), 3);
    host.all = added(40);
    expect(await shown(), 0);
    final find = (await box.declarations()).firstWhere(
      (t) => t['name'] == FolioLiveTools.findTool,
    );
    expect('${find['description']}', contains('Kira: kira_arac0'));
  });

  group('the servers follow the settings', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('yanki-'));
    tearDown(() async {
      McpClient.endAll();
      await dir.delete(recursive: true);
    });
    Future<List<String>> names(AjanToolHost h) async => [
      for (final t in await h.tools())
        if (t[AjanToolHost.added] == true) '${t['name']}',
    ];

    test('one added or turned off holds in the next conversation', () async {
      final a = await _server(dir, 'bir1'), b = await _server(dir, 'iki2');
      var on = [a];
      final host = AjanToolHost([], servers: () async => on);
      expect(await names(host), ['bir1_selam0']);
      on = [a, b];
      expect(await names(host), ['bir1_selam0', 'iki2_selam0']);
      on = [b, a.copyWith(on: false)];
      expect(await names(host), ['iki2_selam0']);
      expect(
        await host.call('bir1_selam0', {}),
        contains('Bu adla bir araç yok'),
      );
      await host.close();
    });

    test('one that did not start is asked again, without holding up', () async {
      final late = File('${dir.path}/gec');
      final good = await _server(dir, 'gec3');
      final f = File('${dir.path}/ac.sh');
      await f.writeAsString(
        '[ -e ${late.path} ] || exit 1\nexec python3 ${good.args.single}\n',
      );
      final s = McpServerConfig(
        id: 'gec3',
        name: 'Geç',
        command: 'sh',
        args: [f.path],
      );
      final host = AjanToolHost([], servers: () async => [s]);
      expect(await names(host), isEmpty);
      await late.create();
      final clock = Stopwatch()..start();
      await host.tools();
      expect(clock.elapsedMilliseconds, lessThan(1500));
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(await names(host), ['gec3_selam0']);
      await host.close();
    });
  });

  test('the computer’s state from the system’s own files', () {
    final s = ComputerState.from(
      before: 'cpu  100 0 100 800 0 0 0 0 0 0\n',
      after: 'cpu  150 0 150 900 0 0 0 0 0 0\n',
      memory:
          'MemTotal: 32000000 kB\nMemAvailable: 24000000 kB\n'
          'SwapTotal: 1000 kB\nSwapFree: 250 kB\n',
      disks:
          'Filesystem Mounted 1B-blocks Avail Use%\n'
          '/dev/sda2 / 100000000000 40000000000 60%\n'
          '/dev/sda2 /home 100000000000 40000000000 60%\n'
          '/dev/sda1 /boot 1000000000 900000000 10%\n'
          '/dev/sdb1 /mnt/Ortak Alan 200000000000 20000000000 90%\n',
      programs: ' 2000000 claude\n 1000000 claude\n 500000 kwin_wayland\n',
      uptime: '7500.10 1000.00\n',
      battery: '80 Discharging',
    );
    expect(s['islemci_yuzde'], 50);
    expect((s['bellek'] as Map)['dolu_yuzde'], 25);
    expect(s['takas_dolu_yuzde'], 75);
    expect(s['diskler'], [
      {'yer': '/', 'dolu_yuzde': 60, 'bos_gb': 40.0},
      {'yer': '/mnt/Ortak Alan', 'dolu_yuzde': 90, 'bos_gb': 20.0},
    ]);
    expect(s['pil'], {'yuzde': 80, 'sarj_oluyor': false});
    expect(s['acik_kaldigi_sure'], '2 saat 5 dakika');
    expect((s['en_cok_bellek_kullanan'] as List).first, 'claude: 2.9 GB');
  });

  test('here: read quickly, short enough to be said as it is', () async {
    final clock = Stopwatch()..start();
    final s = await ComputerState.read();
    printOnFailure('$s');
    expect(clock.elapsedMilliseconds, lessThan(4000));
    expect(s['bellek'], isNotNull);
    expect(jsonEncode(s).length, lessThan(900));
  }, skip: !Platform.isLinux);
}
