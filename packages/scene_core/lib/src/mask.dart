import 'dart:math';

enum MaskShape {
  /// Shows what is above a line.
  line,

  /// Shows what is between two lines.
  band,
  circle,
  rectangle,

  /// Inside a line that somebody drew.
  free,

  /// The people in the picture. Only for areas: a whole clip has onlyPeople.
  people,

  /// Something that was followed through the footage. See Finding.
  object;

  /// Whether it is where something is in the picture, instead of having a
  /// place and size of its own.
  bool get isFound => this == people || this == object;
}

/// Shows only a part of a clip. Its place, size, turn, corners and soft edge
/// are clip properties, so they can move.
class Mask {
  const Mask(
    this.shape, {
    this.inverted = false,
    this.points = const [],
    this.objectId,
  });
  final MaskShape shape;

  /// The id of the Finding that an [MaskShape.object] is.
  final String? objectId;

  /// The corners of a [MaskShape.free]. The unit is the shorter side of the
  /// clip's picture, and 0 is the middle of the shape. The shape is stretched
  /// to the width and height of the mask.
  final List<(double, double)> points;
  static const maxPoints = 400;

  /// Width and height of [points].
  (double, double) get reach {
    var (x, y) = (0.0, 0.0);
    for (final (px, py) in points) {
      x = max(x, px.abs() * 2);
      y = max(y, py.abs() * 2);
    }
    return (x, y);
  }

  /// The first rule that is broken, or null.
  String? get problem {
    if ((shape == MaskShape.object) != (objectId != null)) {
      return 'an object mask needs the id of an object';
    }
    if (shape != MaskShape.free) {
      return points.isEmpty ? null : 'only a drawn mask has points';
    }
    if (points.length < 3 || points.length > maxPoints) {
      return 'a drawn mask needs 3 to $maxPoints points';
    }
    final (x, y) = reach;
    if (!(x >= 0.01 && y >= 0.01 && x < 100 && y < 100)) {
      return 'the drawn mask is too small';
    }
    return null;
  }

  /// Shows what is outside the shape instead.
  final bool inverted;

  List<Object> toJson() => [
    shape.name,
    inverted,
    if (points.isNotEmpty)
      [
        for (final (x, y) in points) ...[x, y],
      ],
    ?objectId,
  ];

  factory Mask.fromJson(List<Object?> j) {
    final more = j.length > 2 ? j[2] : null;
    final flat = more is List ? more.cast<num>() : const <num>[];
    return Mask(
      MaskShape.values.byName(j[0]! as String),
      inverted: j[1]! as bool,
      objectId: more is String ? more : null,
      points: [
        for (var i = 0; i + 1 < flat.length; i += 2)
          (flat[i].toDouble(), flat[i + 1].toDouble()),
      ],
    );
  }
}

/// Makes one colour of a clip see-through, such as a green screen.
class ChromaKey {
  const ChromaKey(
    this.color, {
    this.strength = 0.5,
    this.edge = 0.3,
    this.spill = 0.5,
  });

  /// "#RRGGBB".
  final String color;

  /// How different a colour may be and still disappear, 0 to 1.
  final double strength;

  /// How gradually colours close to the key disappear, 0 to 1.
  final double edge;

  /// How much of the key colour's reflection is removed, 0 to 1.
  final double spill;

  /// Its red, green and blue, from 0 to 1.
  List<double> get rgb {
    final value = int.parse(color.substring(1), radix: 16);
    return [
      for (final shift in const [16, 8, 0]) (value >> shift & 255) / 255,
    ];
  }

  /// The first rule that is broken, or null.
  String? get problem {
    if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color)) {
      return '"$color" is not a colour like #00B140';
    }
    final parts = rgb;
    if (parts.reduce(max) - parts.reduce(min) < 0.1) {
      return 'the screen colour is too grey';
    }
    for (final v in [strength, edge, spill]) {
      if (!(v >= 0 && v <= 1)) {
        return 'green screen values must be from 0 to 1';
      }
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'color': color,
    'strength': strength,
    'edge': edge,
    'spill': spill,
  };

  factory ChromaKey.fromJson(Map<String, Object?> j) => ChromaKey(
    j['color']! as String,
    strength: (j['strength']! as num).toDouble(),
    edge: (j['edge']! as num).toDouble(),
    spill: (j['spill']! as num).toDouble(),
  );
}
