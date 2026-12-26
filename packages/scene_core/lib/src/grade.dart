import 'dart:math';

/// The simple colour controls. All start at 0, which changes nothing.
enum GradeProp {
  exposure(-4, 4, 'In stops: 1 doubles the light'),
  temperature(-1, 1, 'Below 0 is cooler, above is warmer'),
  tint(-1, 1, 'Below 0 is greener, above is more magenta'),
  brightness(-1, 1, 'Mostly the middle tones; black and white stay'),
  contrast(-1, 1, 'Difference between dark and light'),
  highlights(-1, 1, 'Light parts, without white itself'),
  shadows(-1, 1, 'Dark parts, without black itself'),
  whites(-1, 1, 'The lightest parts'),
  blacks(-1, 1, 'The darkest parts'),
  saturation(-1, 1, 'Strength of all colours. -1 is black and white'),
  vibrance(-1, 1, 'Strength of weak colours, sparing strong ones'),
  fade(0, 1, 'Washed-out look with lifted blacks'),
  sharpen(0, 1, 'Crisper detail'),
  denoise(0, 1, 'Smooths grain while keeping edges'),
  vignette(0, 1, 'Darker corners');

  const GradeProp(this.min, this.max, this.description);
  final double min;
  final double max;
  final String description;
}

/// Flat recordings of cameras that keep more light and dark for grading. They
/// need turning into normal colours before anything else.
enum CameraLog {
  oLog('O-Log (OPPO, OnePlus)'),
  oLog2('O-Log2 (OPPO)'),
  appleLog('Apple Log'),
  sLog3('S-Log3 (Sony)'),
  vLog('V-Log (Panasonic)'),
  cLog3('C-Log3 (Canon)'),
  fLog('F-Log (Fujifilm)'),
  fLog2('F-Log2 (Fujifilm)'),
  nLog('N-Log (Nikon)'),
  logC3('LogC3 (ARRI)'),
  logC4('LogC4 (ARRI)');

  const CameraLog(this.label);
  final String label;
}

/// Groups of colours, by the hue in degrees at their middle.
enum HueBand {
  red(0),
  orange(30),
  yellow(60),
  green(120),
  aqua(180),
  blue(240),
  purple(280),
  magenta(320);

  const HueBand(this.degrees);
  final int degrees;
}

/// Changes to one [HueBand], each from -1 to 1.
class Hsl {
  const Hsl([this.hue = 0, this.saturation = 0, this.luminance = 0]);
  final double hue;
  final double saturation;
  final double luminance;

  bool get isNone => hue == 0 && saturation == 0 && luminance == 0;
}

enum Wheel {
  lift('mostly the shadows'),
  gamma('mostly the middle tones'),
  gain('mostly the highlights'),
  offset('everything equally');

  const Wheel(this.description);
  final String description;
}

/// A change for each colour channel, from -1 to 1.
class Rgb {
  const Rgb([this.red = 0, this.green = 0, this.blue = 0]);
  final double red;
  final double green;
  final double blue;

  bool get isNone => red == 0 && green == 0 && blue == 0;
  List<double> get values => [red, green, blue];
}

enum CurveChannel { master, red, green, blue }

/// The use of a colour table from the project's list.
class LutUse {
  const LutUse(this.lutId, {this.strength = 1, this.first = false});
  final String lutId;
  final double strength;

  /// Before all other changes, as needed for tables that turn log footage into
  /// normal colours. Otherwise after them.
  final bool first;
}

/// How the colours of a clip are changed.
/// The colours a grade changes, judged before the grade. The rest of the
/// picture stays as it is.
class ColorRange {
  const ColorRange({
    this.hue = 0,
    this.hueWidth = 180,
    this.saturationFrom = 0,
    this.lightFrom = 0,
    this.lightTo = 1,
    this.softness = 0.3,
    this.invert = false,
  });

  /// The range around a colour of the picture, each part from 0 to 1.
  factory ColorRange.around(double red, double green, double blue) {
    final high = max(red, max(green, blue));
    final chroma = high - min(red, min(green, blue));
    // Greys have no hue, so only their brightness tells them apart.
    if (chroma < 0.06) {
      final light = 0.2126 * red + 0.7152 * green + 0.0722 * blue;
      return ColorRange(
        lightFrom: max(0, light - 0.15),
        lightTo: min(1, light + 0.15),
      );
    }
    final sixth = high == red
        ? (green - blue) / chroma
        : high == green
        ? 2 + (blue - red) / chroma
        : 4 + (red - green) / chroma;
    return ColorRange(
      hue: sixth * 60 % 360,
      hueWidth: 25,
      saturationFrom: min(0.3, chroma * 0.4),
    );
  }

  /// In degrees: 0 is red, 120 green, 240 blue.
  final double hue;

  /// Degrees to each side of [hue]. 180 takes every hue, and greys too.
  final double hueWidth;

  /// Weaker colours are left out.
  final double saturationFrom;
  final double lightFrom;
  final double lightTo;

  /// How gradually the range ends.
  final double softness;
  final bool invert;

  String? get problem {
    bool part(double v) => v >= 0 && v <= 1;
    if (hue < 0 || hue > 360) return 'hue must be from 0 to 360';
    if (hueWidth < 1 || hueWidth > 180) return 'hueWidth must be from 1 to 180';
    if (![saturationFrom, lightFrom, lightTo, softness].every(part)) {
      return 'saturation, light and softness must be from 0 to 1';
    }
    return lightFrom >= lightTo ? 'lightFrom must be below lightTo' : null;
  }

  Map<String, Object?> toJson() => {
    'hue': hue,
    'hueWidth': hueWidth,
    'saturationFrom': saturationFrom,
    'lightFrom': lightFrom,
    'lightTo': lightTo,
    'softness': softness,
    'invert': invert,
  };

  /// Values that are missing in [j] come from [old].
  factory ColorRange.fromJson(
    Map<String, Object?> j, [
    ColorRange old = const ColorRange(),
  ]) {
    double value(String key, double old) => (j[key] as num?)?.toDouble() ?? old;
    return ColorRange(
      hue: value('hue', old.hue),
      hueWidth: value('hueWidth', old.hueWidth),
      saturationFrom: value('saturationFrom', old.saturationFrom),
      lightFrom: value('lightFrom', old.lightFrom),
      lightTo: value('lightTo', old.lightTo),
      softness: value('softness', old.softness),
      invert: j['invert'] as bool? ?? old.invert,
    );
  }
}

class Grade {
  const Grade({
    this.props = const {},
    this.hsl = const {},
    this.wheels = const {},
    this.curves = const {},
    this.lut,
    this.range,
    this.strength = 1,
  });

  static const none = Grade();

  /// Only values that are not 0.
  final Map<GradeProp, double> props;
  final Map<HueBand, Hsl> hsl;
  final Map<Wheel, Rgb> wheels;

  /// Points from (0, 0) to (1, 1), in order. Missing curves change nothing.
  final Map<CurveChannel, List<(double, double)>> curves;

  final LutUse? lut;

  /// Null changes all colours.
  final ColorRange? range;

  /// 0 shows the original picture, 1 the whole grade.
  final double strength;

  /// Whether the picture stays as it is, whatever the strength.
  bool get isNone =>
      props.isEmpty &&
      hsl.isEmpty &&
      wheels.isEmpty &&
      curves.isEmpty &&
      lut == null;

  double operator [](GradeProp p) => props[p] ?? 0;

  Grade withProp(GradeProp p, double value) =>
      _copy(props: _with(props, p, value == 0 ? null : value));
  Grade withHsl(HueBand band, Hsl value) =>
      _copy(hsl: _with(hsl, band, value.isNone ? null : value));
  Grade withWheel(Wheel wheel, Rgb value) =>
      _copy(wheels: _with(wheels, wheel, value.isNone ? null : value));

  /// Null or an empty list removes the curve.
  Grade withCurve(CurveChannel channel, List<(double, double)>? points) =>
      _copy(
        curves: _with(
          curves,
          channel,
          points == null || points.isEmpty ? null : points,
        ),
      );
  Grade withLut(LutUse? value) => _copy(lut: () => value);
  Grade withRange(ColorRange? value) => _copy(range: () => value);
  Grade withStrength(double value) => _copy(strength: value);

  static Map<K, V> _with<K, V>(Map<K, V> map, K key, V? value) => {
    for (final e in map.entries)
      if (e.key != key) e.key: e.value,
    key: ?value,
  };

  Grade _copy({
    Map<GradeProp, double>? props,
    Map<HueBand, Hsl>? hsl,
    Map<Wheel, Rgb>? wheels,
    Map<CurveChannel, List<(double, double)>>? curves,
    LutUse? Function()? lut,
    ColorRange? Function()? range,
    double? strength,
  }) => Grade(
    props: props ?? this.props,
    hsl: hsl ?? this.hsl,
    wheels: wheels ?? this.wheels,
    curves: curves ?? this.curves,
    lut: lut == null ? this.lut : lut(),
    range: range == null ? this.range : range(),
    strength: strength ?? this.strength,
  );

  /// The first rule that is broken, or null.
  String? get problem {
    bool within(double v, double low, double high) => v >= low && v <= high;
    for (final MapEntry(key: p, :value) in props.entries) {
      if (!within(value, p.min, p.max)) {
        return '${p.name} must be from ${p.min} to ${p.max}';
      }
    }
    final small = [
      for (final b in hsl.values) ...[b.hue, b.saturation, b.luminance],
      for (final w in wheels.values) ...w.values,
    ];
    if (!small.every((v) => within(v, -1, 1))) {
      return 'colour changes must be from -1 to 1';
    }
    if (!within(strength, 0, 1) || !within(lut?.strength ?? 1, 0, 1)) {
      return 'strength must be from 0 to 1';
    }
    for (final points in curves.values) {
      if (points.length < 2) return 'a curve needs at least two points';
      for (final (i, (x, y)) in points.indexed) {
        if (!within(x, 0, 1) || !within(y, 0, 1)) {
          return 'curve points must be from 0 to 1';
        }
        if (i > 0 && x <= points[i - 1].$1) {
          return 'curve points must go from left to right';
        }
      }
    }
    return range?.problem;
  }

  /// Leaves out everything that changes nothing.
  Map<String, Object?> toJson() => {
    for (final MapEntry(:key, :value) in props.entries) key.name: value,
    if (hsl.isNotEmpty)
      'hsl': {
        for (final MapEntry(:key, value: v) in hsl.entries)
          key.name: [v.hue, v.saturation, v.luminance],
      },
    if (wheels.isNotEmpty)
      'wheels': {
        for (final MapEntry(:key, :value) in wheels.entries)
          key.name: value.values,
      },
    if (curves.isNotEmpty)
      'curves': {
        for (final MapEntry(:key, :value) in curves.entries)
          key.name: [
            for (final (x, y) in value) [x, y],
          ],
      },
    if (lut case final lut?)
      'lut': {'id': lut.lutId, 'strength': lut.strength, 'first': lut.first},
    if (range case final range?) 'range': range.toJson(),
    if (strength != 1) 'strength': strength,
  };

  factory Grade.fromJson(Map<String, Object?> j) {
    Map<K, V> read<K extends Enum, V>(
      String key,
      List<K> keys,
      V Function(List<Object?>) value,
    ) => {
      for (final e in ((j[key] ?? const {}) as Map).entries)
        keys.byName(e.key as String): value(e.value as List),
    };
    double at(List<Object?> list, int i) => (list[i]! as num).toDouble();
    return Grade(
      props: {
        for (final p in GradeProp.values)
          if (j[p.name] case final num value) p: value.toDouble(),
      },
      hsl: read(
        'hsl',
        HueBand.values,
        (v) => Hsl(at(v, 0), at(v, 1), at(v, 2)),
      ),
      wheels: read(
        'wheels',
        Wheel.values,
        (v) => Rgb(at(v, 0), at(v, 1), at(v, 2)),
      ),
      curves: read(
        'curves',
        CurveChannel.values,
        (v) => [for (final p in v.cast<List<Object?>>()) (at(p, 0), at(p, 1))],
      ),
      range: switch (j['range']) {
        final Map<Object?, Object?> range => ColorRange.fromJson(range.cast()),
        _ => null,
      },
      lut: switch (j['lut']) {
        final Map<Object?, Object?> lut => LutUse(
          lut['id']! as String,
          strength: (lut['strength']! as num).toDouble(),
          first: lut['first']! as bool,
        ),
        _ => null,
      },
      strength: (j['strength'] as num? ?? 1).toDouble(),
    );
  }
}

/// The height of a curve at [x]. It passes smoothly through its points and
/// never overshoots them (Fritsch and Carlson's monotone cubic).
double curveAt(List<(double, double)> points, double x) {
  if (x <= points.first.$1) return points.first.$2;
  if (x >= points.last.$1) return points.last.$2;
  final i = points.indexWhere((p) => p.$1 > x) - 1;
  double slope(int k) =>
      (points[k + 1].$2 - points[k].$2) / (points[k + 1].$1 - points[k].$1);
  double tangent(int k) {
    if (k == 0) return slope(0);
    if (k == points.length - 1) return slope(k - 1);
    final a = slope(k - 1);
    final b = slope(k);
    if (a * b <= 0) return 0;
    // The harmonic mean stays below three times either slope.
    return 2 * a * b / (a + b);
  }

  final (x0, y0) = points[i];
  final (x1, y1) = points[i + 1];
  final h = x1 - x0;
  final t = (x - x0) / h;
  final y =
      y0 * (1 + 2 * t) * pow(1 - t, 2) +
      tangent(i) * h * t * pow(1 - t, 2) +
      y1 * t * t * (3 - 2 * t) +
      tangent(i + 1) * h * t * t * (t - 1);
  return y.clamp(min(y0, y1), max(y0, y1));
}
