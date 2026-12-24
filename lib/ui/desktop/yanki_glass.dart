import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'ajan_skins.dart';
import 'yanki_figures.dart';

/// The small Yankı: a drop of glass with slow light inside
/// (shaders/yanki_kure.frag). The full screen's core, a mesh of lines and
/// points, was drawn here until 0.2.2: at this size it was a grey smudge
/// that shimmered as it turned (24.12.2026).
class GlassOrbPainter extends CustomPainter {
  GlassOrbPainter(this.clock, this.m, {this.pixel = 1}) : super(repaint: clock);
  final ValueListenable<double> clock;
  final AjanMotion m;

  /// One screen pixel in logical ones, for the edge.
  final double pixel;

  static ui.FragmentProgram? _program;
  ui.FragmentShader? _shader;

  /// The sphere's width in a square of [size].
  static double sphereIn(double size) => size * .74;

  static Future<void> load() async {
    if (_program != null) return;
    try {
      _program = await ui.FragmentProgram.fromAsset('shaders/yanki_kure.frag');
    } catch (_) {}
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final program = _program;
    if (program == null) {
      return OrbPainter(clock, m).paint(canvas, size);
    }
    final shader = _shader ??= program.fragmentShader();
    final numbers = [
      size.width,
      size.height,
      clock.value,
      pixel,
      m.level.clamp(0.0, 1.0),
      m.listen,
      m.speak,
      m.work,
      m.spin,
    ];
    for (var i = 0; i < numbers.length; i++) {
      shader.setFloat(i, numbers[i]);
    }
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(GlassOrbPainter old) => old.m != m || old.pixel != pixel;
}
