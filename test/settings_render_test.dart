import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/l10n/dil.dart';
import 'package:lifeos_yanki/services/voice/codex_conversation.dart';
import 'package:lifeos_yanki/services/voice/folio_ajan.dart';
import 'package:lifeos_yanki/services/voice/voice_settings.dart';
import 'package:lifeos_yanki/ui/desktop/yanki_glass.dart';
import 'package:lifeos_yanki/ui/settings/voice_print_dialog.dart';
import 'package:lifeos_yanki/ui/settings/yanki_settings.dart';

/// The settings page and the voice teaching dialog, drawn in both
/// languages: nothing may run over its room. With YANKI_SHOTS set, each is
/// written there as a PNG.
void main() {
  setUp(() {
    // Neither the person's keyring nor their programs are asked.
    YankiSettingsPage.aroundForTest = (
      key: false,
      autostart: true,
      screen: true,
      programs: const [],
    );
    CodexConversation.catalogForTest = const CodexCatalog(
      [
        CodexModel('m', 'GPT-6.2 Sol', ['low', 'medium'], isDefault: true),
      ],
      [CodexVoice('juniper', 'Juniper')],
      voice: 'juniper',
    );
  });
  tearDown(() {
    YankiSettingsPage.aroundForTest = null;
    CodexConversation.catalogForTest = null;
  });
  final shots = Platform.environment['YANKI_SHOTS'];

  Future<void> shoot(WidgetTester tester, String name) async {
    if (shots == null) return;
    final box = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('resim')),
    );
    await tester.runAsync(() async {
      final image = await box.toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$shots/$name.png').writeAsBytes(png!.buffer.asUint8List());
    });
  }

  Future<void> show(WidgetTester tester, Widget child, Size size) async {
    if (shots != null) {
      await tester.runAsync(() async {
        const inter = '/usr/share/fonts/inter/InterVariable.ttf';
        if (!File(inter).existsSync()) return;
        final bytes = File(inter).readAsBytesSync();
        final icons = File(
          '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
          'material_fonts/MaterialIcons-Regular.otf',
        );
        if (icons.existsSync()) {
          final font = ByteData.sublistView(icons.readAsBytesSync());
          await (FontLoader(
            'MaterialIcons',
          )..addFont(Future.value(font))).load();
        }
        for (final family in ['Inter', 'Roboto']) {
          await (FontLoader(
            family,
          )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
        }
      });
    }
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('resim'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData.dark(),
          home: child,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  for (final lang in ['tr', 'en']) {
    for (final part in SettingsPart.values) {
      // The settings' own window, and the narrowest it is made.
      for (final width in [980.0, 520.0]) {
        testWidgets('the settings fit ($lang, ${part.name}, $width)', (
          tester,
        ) async {
          Dil.set(lang);
          addTearDown(() => Dil.set('sistem'));
          final ajan = FolioAjan()
            ..settings = const VoiceSettings(
              geminiModel: 'gemini-3.8-live-extended-thinking',
              onlyMe: true,
              wake: true,
              on: true,
            );
          await tester.runAsync(GlassOrbPainter.load);
          await show(
            tester,
            YankiSettingsPage(ajan: ajan, part: part, onClose: () {}),
            Size(width, part == SettingsPart.zeka ? 1500 : 760),
          );
          expect(tester.takeException(), isNull);
          expect(find.text(part.label), findsWidgets);
          await shoot(tester, 'ayar-${part.name}-${width.round()}-$lang');
        });
      }
    }

    testWidgets('the teaching dialog fits ($lang)', (tester) async {
      Dil.set(lang);
      addTearDown(() => Dil.set('sistem'));
      await show(
        tester,
        const Scaffold(body: Center(child: VoicePrintDialog())),
        const Size(700, 420),
      );
      expect(tester.takeException(), isNull);
      await shoot(tester, 'tanit-$lang');
    });
  }
}
