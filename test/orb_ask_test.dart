import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/services/voice/ajan_approval.dart';
import 'package:lifeos_yanki/services/voice/folio_ajan.dart';
import 'package:lifeos_yanki/ui/desktop/yanki_orb.dart';

/// The orb's approval card says whom and what, and fits
/// (`YANKI_SHOTS=<folder>` keeps it as a picture).
void main() {
  testWidgets('the orb shows the ask with its details', (tester) async {
    final shots = Platform.environment['YANKI_SHOTS'];
    await tester.runAsync(() async {
      final inter = FontLoader('Inter');
      for (final f in ['Regular', 'Medium', 'SemiBold']) {
        inter.addFont(rootBundle.load('fonts/ui/Inter-$f.ttf'));
      }
      await inter.load();
    });
    await tester.binding.setSurfaceSize(YankiOrb.size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final approvals = AjanApprovals.instance..shown = 1;
    bool? answer;
    approvals
        .request(
          'LifeOS Linux · SMS gönder',
          'number: 0555 111 22 33\ntext: Duruşma yarın saat 10.30’da, '
              'adliyenin önünde buluşalım; vekâletnameyi de getirin lütfen.',
          server: 'lifeos',
          tool: 'app_install',
        )
        .then((yes) => answer = yes);
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: 'Inter', brightness: Brightness.dark),
        home: RepaintBoundary(
          key: key,
          child: YankiOrb(ajan: FolioAjan(), onFull: () {}, onClose: () {}),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('0555 111 22 33'), findsOneWidget);
    expect(find.text('Hep izin ver'), findsOneWidget);
    if (shots != null) {
      await tester.runAsync(() async {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final png = await (await box.toImage(pixelRatio: 2))
            .toByteData(format: ui.ImageByteFormat.png);
        await File('$shots/kure-onay.png')
            .writeAsBytes(png!.buffer.asUint8List());
      });
    }
    await tester.tap(find.text('Onayla'));
    // A double tap on the orb opens the full screen: a tap waits for it.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(answer, isTrue);
    approvals.shown = 0;
    await tester.pumpWidget(const SizedBox());
  });
}
