import 'dart:math';

enum MaskShape {
  /// Shows what is above a line.
  line,

  /// Shows what is between two lines.
  band,
  circle,
  rectangle,
}

/// Shows only a part of a clip. Its place, size, turn, corners and soft edge
/// are clip properties, so they can move.
class Mask {
  const Mask(this.shape, {this.inverted = false});
  final MaskShape shape;

  /// Shows what is outside the shape instead.
  final bool inverted;

  List<Object> toJson() => [shape.name, inverted];

  factory Mask.fromJson(List<Object?> j) =>
      Mask(MaskShape.values.byName(j[0]! as String), inverted: j[1]! as bool);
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
