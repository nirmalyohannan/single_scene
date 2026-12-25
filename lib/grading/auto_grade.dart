import 'dart:math';

import 'package:scene_core/scene_core.dart';

import 'scopes.dart';

/// The average red, green and blue around a place, given from 0 to 1.
(int, int, int) averageAt(ScopePixels pixels, double x, double y) {
  final sum = [0, 0, 0];
  var count = 0;
  final column = (x * pixels.width).floor();
  final row = (y * pixels.height).floor();
  for (var dy = -1; dy <= 1; dy++) {
    for (var dx = -1; dx <= 1; dx++) {
      final at =
          (row + dy).clamp(0, pixels.height - 1) * pixels.width +
          (column + dx).clamp(0, pixels.width - 1);
      for (var i = 0; i < 3; i++) {
        sum[i] += pixels.bytes[at * 4 + i];
      }
      count++;
    }
  }
  final [r, g, b] = [for (final s in sum) (s / count).round()];
  return (r, g, b);
}

/// Suggests careful corrections from a few frames of a clip: light, contrast
/// and white balance. Good footage is left almost alone.
Map<GradeProp, double> autoGrade(List<ScopePixels> frames) {
  final lumas = <double>[];
  var red = 0.0;
  var green = 0.0;
  var blue = 0.0;
  var greys = 0;
  for (final f in frames) {
    for (var i = 0; i < f.width * f.height; i++) {
      final r = f.bytes[i * 4] / 255;
      final g = f.bytes[i * 4 + 1] / 255;
      final b = f.bytes[i * 4 + 2] / 255;
      final luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      lumas.add(luma);
      // Strong colours belong to things; weak ones show the light's colour.
      final strength = max(r, max(g, b)) - min(r, min(g, b));
      if (luma > 0.15 && luma < 0.9 && strength < 0.25) {
        red += r;
        green += g;
        blue += b;
        greys++;
      }
    }
  }
  if (lumas.isEmpty) return const {};
  lumas.sort();
  double at(double part) => lumas[((lumas.length - 1) * part).round()];
  double log2(double v) => log(v) / ln2;

  final low = at(0.01);
  final middle = at(0.5);
  final high = at(0.99);
  // A black screen or a plain colour says nothing about the light.
  if (high < 0.05 || high - low < 0.05) return const {};

  // The highlights should reach 95%. Formulas are the inverse of the shader's.
  final exposure = (2.4 * log2(0.95 / high)).clamp(-0.3, 1.5);
  final factor = pow(2, exposure / 2.4);
  final newLow = low * factor;
  final newMiddle = (middle * factor).clamp(0.02, 0.98);
  final blacks = newLow > 0.03
      ? ((0.02 - newLow) / (0.15 * pow(1 - newLow, 2))).clamp(-0.6, 0.0)
      : 0.0;
  // Only half of the way: dark scenes should stay darker than bright ones.
  final brightness = (-log2(log(0.45) / log(newMiddle)) / -2).clamp(
    -0.35,
    0.35,
  );
  var temperature = 0.0;
  var tint = 0.0;
  if (greys > lumas.length * 0.05) {
    temperature = (0.6 * 2.4 * log2(blue / red)).clamp(-0.3, 0.3);
    tint = (0.6 * 2.4 / 0.45 * log2(green / ((red + blue) / 2))).clamp(
      -0.3,
      0.3,
    );
  }
  double tidy(num v) => v.abs() < 0.02 ? 0 : (v * 100).round() / 100;
  return {
    GradeProp.exposure: tidy(exposure),
    GradeProp.blacks: tidy(blacks),
    GradeProp.brightness: tidy(brightness),
    GradeProp.temperature: tidy(temperature),
    GradeProp.tint: tidy(tint),
  };
}
