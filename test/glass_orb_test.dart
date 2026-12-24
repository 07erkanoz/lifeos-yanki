import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/ui/desktop/ajan_skins.dart';
import 'package:lifeos_yanki/ui/desktop/yanki_glass.dart';

/// The small Yankı in each mood: clear outside its glow, solid within
/// (`YANKI_SHOTS=<folder>` keeps it as a picture).
void main() {
  testWidgets('the glass orb', (tester) async {
    await tester.runAsync(GlassOrbPainter.load);
    final clock = ValueNotifier<double>(3.2);
    final key = GlobalKey();
    const side = 88.0;
    await tester.binding.setSurfaceSize(const Size(side * 5, side));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    AjanMotion at(AjanMood mood, double sound) {
      final m = AjanMotion();
      for (var i = 0; i < 90; i++) {
        m.step(3.2 + i / 60, 1, mood, sound);
      }
      return m;
    }

    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: Row(
          textDirection: TextDirection.ltr,
          children: [
            for (final m in [
              at(AjanMood.idle, 0),
              at(AjanMood.listening, .1),
              at(AjanMood.listening, .7),
              at(AjanMood.speaking, .5),
              at(AjanMood.working, 0),
            ])
              CustomPaint(
                size: const Size.square(side),
                painter: GlassOrbPainter(clock, m, pixel: .5),
              ),
          ],
        ),
      ),
    );
    await tester.runAsync(() async {
      final box =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await box.toImage(pixelRatio: 2);
      final raw = (await image.toByteData())!.buffer.asUint8List();
      int alpha(double x, double y) =>
          raw[((y * 2).round() * image.width + (x * 2).round()) * 4 + 3];
      for (var i = 0; i < 5; i++) {
        expect(alpha(side * i + side / 2, side / 2), 255);
        expect(alpha(side * i + 1, 1), 0, reason: 'nothing in the corner');
        // The glow is gone by the edge: no square is seen around it.
        expect(alpha(side * i + side / 2, 0), lessThan(4));
      }
      if (Platform.environment['YANKI_SHOTS'] case final shots?) {
        final png = await (await box.toImage(
          pixelRatio: 4,
        )).toByteData(format: ui.ImageByteFormat.png);
        await File(
          '$shots/cam-kure.png',
        ).writeAsBytes(png!.buffer.asUint8List());
      }
    });
  });
}
