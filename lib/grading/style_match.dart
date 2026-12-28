import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:scene_core/scene_core.dart';

import 'scopes.dart';

/// Reads a picture file at a size that is enough to judge its colours.
Future<ScopePixels> smallPixels(Uint8List file, {int longest = 160}) async {
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(file),
    getTargetSize: (width, height) {
      final shrink = min(1, longest / max(width, height));
      return ui.TargetImageSize(
        width: max(1, (width * shrink).round()),
        height: max(1, (height * shrink).round()),
      );
    },
  );
  final image = (await codec.getNextFrame()).image;
  final (width, height) = (image.width, image.height);
  final data = await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  );
  image.dispose();
  codec.dispose();
  return ScopePixels(width, height, Uint8List.sublistView(data!));
}

/// A photo whose light and colours clips can get.
class StylePhoto {
  const StylePhoto(this.pixels, this.picture);

  /// Throws if [file] is not a picture that the phone can read.
  static Future<StylePhoto> read(Uint8List file) async => StylePhoto(
    await smallPixels(file),
    await _png(await smallPixels(file, longest: 320)),
  );

  final ScopePixels pixels;

  /// For a card, as a small file.
  final Uint8List picture;

  static Future<Uint8List> _png(ScopePixels p) async {
    final raw = ui.ImageDescriptor.raw(
      await ui.ImmutableBuffer.fromUint8List(p.bytes),
      width: p.width,
      height: p.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final codec = await raw.instantiateCodec();
    final image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    codec.dispose();
    raw.dispose();
    return Uint8List.sublistView(data!);
  }
}

/// Sliders and wheels that give the clip seen in [frames] the light and the
/// colours of [photo], or null if one of them is too plain to go by.
///
/// It first decides what each colour of the clip should become: its light has
/// the same rank as in the photo, and its shadows, middle tones and highlights
/// each lean to the same side. Then it looks for the controls that come
/// nearest to that. What is in the pictures should matter little, so the lean
/// is taken more from weak colours than from strong ones.
Grade? matchStyle(ScopePixels photo, List<ScopePixels> frames) {
  final from = _Colours.of(frames);
  final to = _Colours.of([photo]);
  if (from == null || to == null) return null;

  final lively = pow(to.strength / max(from.strength, 0.004), 0.8);
  final colourful = to.strength < 0.006 ? 0.0 : lively.clamp(0.3, 1.8);
  final targets = <_Lab>[];
  for (final (i, c) in from.colours.indexed) {
    final rank = from.ranks[i];
    // Not all of the way: a day should not become as dark as a night.
    final light = c.l + (0.75 * (to.lightAt(rank) - c.l)).clamp(-0.2, 0.2);
    final (a0, b0) = from.leanAt(rank);
    final (a1, b1) = to.leanAt(rank);
    var da = a1 - a0;
    var db = b1 - b0;
    // More than this is what the photo shows, not how it is graded.
    final far = sqrt(da * da + db * db) / 0.1;
    // Skin looks wrong sooner than anything else.
    final careful = colourful > 0 && c.isLikeSkin;
    final less = (careful ? 0.5 : 1) / max(1, far);
    final more = careful ? (1 + colourful) / 2 : colourful;
    da *= less;
    db *= less;
    targets.add(
      _Lab(light, a0 + (c.a - a0) * more + da, b0 + (c.b - b0) * more + db),
    );
  }
  return _fit(from.rgb, targets);
}

/// A colour by how people see it (Oklab): light, green to red, blue to yellow.
class _Lab {
  const _Lab(this.l, this.a, this.b);

  factory _Lab.of(double red, double green, double blue) {
    double light(double v) =>
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4).toDouble();
    double root(double v) => v <= 0 ? 0 : pow(v, 1 / 3).toDouble();
    final r = light(red);
    final g = light(green);
    final b = light(blue);
    final l = root(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    final m = root(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    final s = root(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    return _Lab(
      0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
      1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
      0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
    );
  }

  final double l;
  final double a;
  final double b;

  double get strength => sqrt(a * a + b * b);
  bool get isLikeSkin {
    final hue = atan2(b, a) * 180 / pi;
    return hue > 25 && hue < 85 && strength > 0.03 && strength < 0.16;
  }
}

/// What matters about the colours of one or more pictures.
class _Colours {
  _Colours._(this.rgb, this.colours) {
    final order = List.generate(colours.length, (i) => i)
      ..sort((i, j) => colours[i].l.compareTo(colours[j].l));
    _lights = [for (final i in order) colours[i].l];
    ranks = List.filled(colours.length, 0);
    for (final (place, i) in order.indexed) {
      ranks[i] = place / (order.length - 1);
    }
    _leans = [for (final middle in _zones) _leanAround(middle)];
    var sum = 0.0;
    for (final (i, c) in colours.indexed) {
      final (a, b) = leanAt(ranks[i]);
      sum += sqrt(pow(c.a - a, 2) + pow(c.b - b, 2));
    }
    strength = sum / colours.length;
  }

  static const _count = 1200;

  /// Shadows, middle tones and highlights, by rank.
  static const _zones = [0.12, 0.5, 0.88];

  static _Colours? of(List<ScopePixels> pictures) {
    final rgb = <(double, double, double)>[];
    final all = pictures.fold(0, (n, p) => n + p.width * p.height);
    final step = max(1.0, all / _count);
    for (final p in pictures) {
      for (var at = step / 2; at < p.width * p.height; at += step) {
        final i = at.floor() * 4;
        if (p.bytes[i + 3] < 128) continue;
        rgb.add((p.bytes[i] / 255, p.bytes[i + 1] / 255, p.bytes[i + 2] / 255));
      }
    }
    if (rgb.length < 50) return null;
    final found = _Colours._(rgb, [
      for (final (r, g, b) in rgb) _Lab.of(r, g, b),
    ]);
    // A black screen or a plain colour says nothing.
    return found.lightAt(0.98) - found.lightAt(0.02) < 0.05 ? null : found;
  }

  final List<(double, double, double)> rgb;
  final List<_Lab> colours;

  /// How each compares to the others: 0 is the darkest, 1 the lightest.
  late final List<double> ranks;
  late final List<double> _lights;
  late final List<(double, double)> _leans;

  /// How far colours are from the lean, on average.
  late final double strength;

  double lightAt(double rank) {
    final at = rank * (_lights.length - 1);
    final i = min(at.floor(), _lights.length - 2);
    return _lights[i] + (_lights[i + 1] - _lights[i]) * (at - i);
  }

  (double, double) _leanAround(double middle) {
    var a = 0.0;
    var b = 0.0;
    var total = 0.0;
    for (final (i, c) in colours.indexed) {
      // Strong colours often belong to things; weak ones show the light's
      // colour. But warm light also makes a blue sky weak, so all count.
      final w =
          exp(-pow((ranks[i] - middle) / 0.2, 2)) *
          (exp(-pow(c.strength / 0.12, 2)) + 0.4);
      a += c.a * w;
      b += c.b * w;
      total += w;
    }
    return (a / total, b / total);
  }

  (double, double) leanAt(double rank) {
    final i = rank < _zones[1] ? 0 : 1;
    final t = ((rank - _zones[i]) / (_zones[i + 1] - _zones[i])).clamp(
      0.0,
      1.0,
    );
    final (a0, b0) = _leans[i];
    final (a1, b1) = _leans[i + 1];
    return (a0 + (a1 - a0) * t, b0 + (b1 - b0) * t);
  }
}

/// The controls that are used, with their limits and how reluctantly.
const _controls = [
  (GradeProp.exposure, -2.0, 2.0, 0.3),
  (GradeProp.brightness, -0.8, 0.8, 0.5),
  (GradeProp.contrast, -0.8, 0.8, 0.5),
  (GradeProp.highlights, -0.8, 0.8, 1.0),
  (GradeProp.shadows, -0.8, 0.8, 1.0),
  (GradeProp.whites, -0.8, 0.8, 1.0),
  (GradeProp.blacks, -0.8, 0.8, 1.0),
  (GradeProp.fade, 0.0, 0.8, 1.0),
  (GradeProp.saturation, -1.0, 0.8, 0.5),
  (GradeProp.vibrance, -0.6, 0.6, 1.0),
  (GradeProp.temperature, -1.0, 1.0, 0.3),
  (GradeProp.tint, -1.0, 1.0, 0.3),
];
const _wheels = [Wheel.lift, Wheel.gamma, Wheel.gain];

/// Levenberg and Marquardt's way to the least squares.
Grade _fit(List<(double, double, double)> colours, List<_Lab> targets) {
  final count = _controls.length + _wheels.length * 2;
  double low(int i) => i < _controls.length ? _controls[i].$2 : -0.4;
  double high(int i) => i < _controls.length ? _controls[i].$3 : 0.4;
  double cost(int i) => i < _controls.length ? _controls[i].$4 : 1.0;

  // Light, two colours, and at the end the wish to change little.
  Float64List errors(List<double> v) {
    final grade = GradeMath(_gradeOf(v));
    final out = Float64List(colours.length * 3 + count);
    for (final (i, (r, g, b)) in colours.indexed) {
      final (r1, g1, b1) = grade.apply(r, g, b);
      final c = _Lab.of(r1.clamp(0, 1), g1.clamp(0, 1), b1.clamp(0, 1));
      out[i * 3] = c.l - targets[i].l;
      out[i * 3 + 1] = 2 * (c.a - targets[i].a);
      out[i * 3 + 2] = 2 * (c.b - targets[i].b);
    }
    final weight = 0.02 * sqrt(colours.length);
    for (var i = 0; i < count; i++) {
      out[colours.length * 3 + i] = weight * cost(i) * v[i];
    }
    return out;
  }

  double size(Float64List e) => e.fold(0, (s, v) => s + v * v);

  var values = List.filled(count, 0.0);
  var now = errors(values);
  var best = size(now);
  var care = 0.01;
  for (var round = 0; round < 25; round++) {
    const step = 0.01;
    final slopes = [
      for (var i = 0; i < count; i++)
        () {
          final back = values[i] + step > high(i);
          final moved = [...values]..[i] += back ? -step : step;
          final e = errors(moved);
          for (var k = 0; k < e.length; k++) {
            e[k] = (e[k] - now[k]) / (back ? -step : step);
          }
          return e;
        }(),
    ];
    double dot(Float64List a, Float64List b) {
      var sum = 0.0;
      for (var k = 0; k < a.length; k++) {
        sum += a[k] * b[k];
      }
      return sum;
    }

    final square = [
      for (final a in slopes) [for (final b in slopes) dot(a, b)],
    ];
    final towards = [for (final a in slopes) -dot(a, now)];
    var better = false;
    while (!better && care < 1e4) {
      final change = _solve([
        for (var i = 0; i < count; i++)
          [
            for (var j = 0; j < count; j++)
              square[i][j] * (i == j ? 1 + care : 1),
            towards[i],
          ],
      ]);
      final next = [
        for (var i = 0; i < count; i++)
          (values[i] + change[i]).clamp(low(i), high(i)),
      ];
      final e = errors(next);
      final sum = size(e);
      better = sum < best;
      if (better) {
        final little = best - sum < best * 1e-4;
        (values, now, best) = (next, e, sum);
        care = max(care / 5, 1e-6);
        if (little) return _gradeOf(values, tidy: true);
      } else {
        care *= 5;
      }
    }
    if (!better) break;
  }
  return _gradeOf(values, tidy: true);
}

/// Gauss's elimination. Each row ends with its result.
List<double> _solve(List<List<double>> rows) {
  final n = rows.length;
  for (var i = 0; i < n; i++) {
    var top = i;
    for (var r = i + 1; r < n; r++) {
      if (rows[r][i].abs() > rows[top][i].abs()) top = r;
    }
    final row = rows[top];
    rows[top] = rows[i];
    rows[i] = row;
    if (rows[i][i].abs() < 1e-12) continue;
    for (var r = i + 1; r < n; r++) {
      final f = rows[r][i] / rows[i][i];
      for (var c = i; c <= n; c++) {
        rows[r][c] -= f * rows[i][c];
      }
    }
  }
  final out = List.filled(n, 0.0);
  for (var i = n - 1; i >= 0; i--) {
    var rest = rows[i][n];
    for (var c = i + 1; c < n; c++) {
      rest -= rows[i][c] * out[c];
    }
    out[i] = rows[i][i].abs() < 1e-12 ? 0 : rest / rows[i][i];
  }
  return out;
}

Grade _gradeOf(List<double> values, {bool tidy = false}) {
  double round(double v) =>
      !tidy ? v : (v.abs() < 0.015 ? 0 : (v * 100).round() / 100);
  var grade = Grade.none;
  for (final (i, (prop, _, _, _)) in _controls.indexed) {
    grade = grade.withProp(prop, round(values[i]));
  }
  for (final (i, wheel) in _wheels.indexed) {
    final red = round(values[_controls.length + i * 2]);
    final blue = round(values[_controls.length + i * 2 + 1]);
    // Without a change of light, which the sliders are for.
    grade = grade.withWheel(wheel, Rgb(red, round(-red - blue), blue));
  }
  return grade;
}

/// What the engine does to single colours, as far as it is needed here:
/// without hues, curves, tables and what depends on the place. It follows
/// `graded` in Compositor.kt and `gradeOf` in media_engine.dart; a test on
/// each side holds both to the same numbers.
class GradeMath {
  GradeMath(Grade g)
    : _brightness = pow(2, -g[GradeProp.brightness]).toDouble(),
      _contrast = g[GradeProp.contrast],
      _highlights = g[GradeProp.highlights],
      _shadows = g[GradeProp.shadows],
      _whites = g[GradeProp.whites],
      _blacks = g[GradeProp.blacks],
      _saturation = g[GradeProp.saturation],
      _vibrance = g[GradeProp.vibrance],
      _fade = g[GradeProp.fade] {
    final warmth = g[GradeProp.temperature];
    final tint = g[GradeProp.tint];
    final balance = [
      pow(2, 0.5 * warmth + 0.15 * tint),
      pow(2, -0.3 * tint),
      pow(2, -0.5 * warmth + 0.15 * tint),
    ];
    final light = pow(2, g[GradeProp.exposure]) / _luma(balance);
    // The shader changes light, whose signal has a power of 2.4.
    _light = [for (final b in balance) _power(b * light, 1 / 2.4)];
    List<double> wheel(Wheel w, num Function(double) convert) => [
      for (final v in (g.wheels[w] ?? const Rgb()).values)
        convert(v).toDouble(),
    ];
    _lift = wheel(Wheel.lift, (v) => v * 0.25);
    _gamma = wheel(Wheel.gamma, (v) => pow(2, -v));
    _gain = wheel(Wheel.gain, (v) => pow(2, v));
    _offset = wheel(Wheel.offset, (v) => v * 0.25);
  }

  final double _brightness;
  final double _contrast;
  final double _highlights;
  final double _shadows;
  final double _whites;
  final double _blacks;
  final double _saturation;
  final double _vibrance;
  final double _fade;
  late final List<double> _light;
  late final List<double> _lift;
  late final List<double> _gamma;
  late final List<double> _gain;
  late final List<double> _offset;

  static double _luma(List<num> c) =>
      0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
  static double _power(num v, double e) =>
      v < 0 ? -pow(-v, e).toDouble() : pow(v, e).toDouble();

  (double, double, double) apply(double red, double green, double blue) {
    final c = [red, green, blue];
    for (var i = 0; i < 3; i++) {
      var v = _power(c[i] * _light[i], _brightness);
      if (_contrast > 0) {
        final x = v.clamp(0.0, 1.0);
        v += (x * x * (3 - 2 * x) - v) * _contrast;
      } else {
        v += (0.5 + (v - 0.5) * 0.4 - v) * -_contrast;
      }
      c[i] = v;
    }
    final y = _luma(c).clamp(0.0, 1.0);
    final d = 1 - y;
    final factor =
        1 +
        _highlights * (_highlights > 0 ? 0.9 : 2) * d * y * y +
        _shadows * (_shadows > 0 ? 2 : 0.9) * d * d * d +
        _whites * 0.3 * y;
    for (var i = 0; i < 3; i++) {
      final v = c[i] * factor + _blacks * 0.15 * d * d;
      c[i] = _power(v * _gain[i] + _lift[i] * (1 - v) + _offset[i], _gamma[i]);
    }
    final chroma = c.reduce(max) - c.reduce(min);
    final vivid =
        (1 + _saturation) * (1 + _vibrance * (1 - chroma).clamp(0.0, 1.0));
    final grey = _luma(c);
    double end(double v) =>
        (grey + (v - grey) * vivid) * (1 - 0.25 * _fade) + 0.12 * _fade;
    return (end(c[0]), end(c[1]), end(c[2]));
  }
}
