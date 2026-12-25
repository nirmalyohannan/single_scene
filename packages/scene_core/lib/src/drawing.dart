import 'dart:math';

enum DrawTool {
  pen(false),
  marker(false),
  line(false),
  arrow(false),
  check(false),
  rectangle(true),
  ellipse(true),
  star(true),
  heart(true),
  bubble(true);

  const DrawTool(this.isArea);

  /// Whether it can be filled.
  final bool isArea;

  /// Drawn from one corner to the opposite one, not along the finger.
  bool get isShape => this != pen && this != marker;
}

typedef DrawPoint = (double, double);

/// One line or shape. Lengths are parts of the frame's height, and points are
/// counted from the middle of the drawing.
class Stroke {
  const Stroke({
    required this.tool,
    required this.points,
    this.color = '#FFCC00',
    this.width = 0.01,
    this.filled = false,
  });

  final DrawTool tool;
  final List<DrawPoint> points;

  /// "#RRGGBB" or "#AARRGGBB".
  final String color;
  final double width;
  final bool filled;

  bool get isFilled => filled && tool.isArea;

  Stroke copyWith({List<DrawPoint>? points, String? color, double? width}) =>
      Stroke(
        tool: tool,
        points: points ?? this.points,
        color: color ?? this.color,
        width: width ?? this.width,
        filled: filled,
      );

  /// The lines to draw, each through all of its points. The engine draws just
  /// these, so shapes are described only here.
  List<List<DrawPoint>> get lines {
    if (!tool.isShape) return [_smooth(points)];
    final (ax, ay) = points.first;
    final (bx, by) = points.last;
    final (cx, cy) = ((ax + bx) / 2, (ay + by) / 2);
    // Shapes made of points from -1 to 1.
    List<DrawPoint> place(Iterable<DrawPoint> unit) => [
      for (final (x, y) in unit)
        (cx + x * (bx - ax).abs() / 2, cy + y * (by - ay).abs() / 2),
    ];
    List<DrawPoint> round(DrawPoint Function(double) at) =>
        place([for (var i = 0; i <= 180; i++) at(2 * pi * i / 180)]);
    switch (tool) {
      case DrawTool.pen || DrawTool.marker || DrawTool.line:
        return [
          [points.first, points.last],
        ];
      case DrawTool.arrow:
        final length = sqrt(pow(bx - ax, 2) + pow(by - ay, 2));
        final angle = atan2(by - ay, bx - ax);
        final head = min(length * 0.6, width * 4);
        DrawPoint side(double turn) =>
            (bx - head * cos(angle + turn), by - head * sin(angle + turn));
        return [
          [points.first, points.last],
          [side(0.6), points.last, side(-0.6)],
        ];
      case DrawTool.check:
        return [
          place(const [(-1, 0.1), (-0.3, 0.9), (1, -0.9)]),
        ];
      case DrawTool.rectangle:
        return [
          place(const [(-1, -1), (1, -1), (1, 1), (-1, 1), (-1, -1)]),
        ];
      case DrawTool.ellipse:
        return [round((t) => (cos(t), sin(t)))];
      case DrawTool.star:
        return [
          place([
            for (var i = 0; i <= 10; i++)
              if (i.isEven ? 1.0 : 0.42 case final r)
                (
                  r * sin(pi * i / 5) / 0.951,
                  (-r * cos(pi * i / 5) + 0.095) / 0.905,
                ),
          ]),
        ];
      case DrawTool.heart:
        return [
          round((t) {
            final y =
                13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t);
            return (pow(sin(t), 3).toDouble(), -(y + 2.5) / 14.5);
          }),
        ];
      case DrawTool.bubble:
        // A box with round corners and a tail at the lower left.
        final corner = min((bx - ax).abs(), (by - ay).abs()) * 0.2;
        final (l, r) = (min(ax, bx), max(ax, bx));
        final (t, low) = (min(ay, by), max(ay, by));
        final b = low - (low - t) * 0.2;
        List<DrawPoint> arc(double x, double y, double from) => [
          for (var i = 0; i <= 12; i++)
            (
              x + corner * cos(from + pi / 2 * i / 12),
              y + corner * sin(from + pi / 2 * i / 12),
            ),
        ];
        final body = [
          ...arc(l + corner, t + corner, pi),
          ...arc(r - corner, t + corner, -pi / 2),
          ...arc(r - corner, b - corner, 0),
          (l + (r - l) * 0.45, b),
          (l + (r - l) * 0.15, low),
          (l + max(corner, (r - l) * 0.22), b),
          ...arc(l + corner, b - corner, pi / 2),
        ];
        return [
          [...body, body.first],
        ];
    }
  }

  /// Curves through the middle between each two points, as fingers are not
  /// exact.
  static List<DrawPoint> _smooth(List<DrawPoint> p) {
    if (p.length < 3) return [p.first, p.last];
    DrawPoint middle(DrawPoint a, DrawPoint b) =>
        ((a.$1 + b.$1) / 2, (a.$2 + b.$2) / 2);
    final out = [p.first];
    var from = p.first;
    for (var i = 1; i < p.length - 1; i++) {
      final to = middle(p[i], p[i + 1]);
      for (var k = 1; k <= 6; k++) {
        final t = k / 6;
        final (a, b, c) = ((1 - t) * (1 - t), 2 * t * (1 - t), t * t);
        out.add((
          a * from.$1 + b * p[i].$1 + c * to.$1,
          a * from.$2 + b * p[i].$2 + c * to.$2,
        ));
      }
      from = to;
    }
    return out..add(p.last);
  }

  Map<String, Object?> toJson() => {
    'tool': tool.name,
    'color': color,
    'width': width,
    if (filled) 'filled': true,
    'points': [
      for (final (x, y) in points) [x, y],
    ],
  };

  /// Throws a [FormatException] that says what is wrong.
  factory Stroke.fromJson(Map<Object?, Object?> j) {
    Never bad(String what) => throw FormatException('A stroke has $what');
    final points = j['points'];
    if (points is! List || points.isEmpty) bad('no points');
    final tool = DrawTool.values.asNameMap()[j['tool']];
    if (tool == null) bad('an unknown tool');
    final color = j['color'] ?? '#FFCC00';
    if (color is! String) bad('a wrong colour');
    final width = j['width'] ?? 0.01;
    if (width is! num) bad('a wrong width');
    final filled = j['filled'] ?? false;
    if (filled is! bool) bad('a wrong "filled"');
    return Stroke(
      tool: tool,
      color: color,
      width: width.toDouble(),
      filled: filled,
      points: List.unmodifiable([
        for (final p in points)
          if (p case [final num x, final num y])
            (x.toDouble(), y.toDouble())
          else
            bad('a wrong point'),
      ]),
    );
  }

  /// For AI tools. Points are given in parts of the frame there.
  static final jsonSchema = {
    'type': 'object',
    'additionalProperties': false,
    'required': ['tool', 'points'],
    'properties': {
      'tool': {
        'type': 'string',
        'enum': [for (final t in DrawTool.values) t.name],
      },
      'points': {
        'type': 'array',
        'minItems': 1,
        'items': {
          'type': 'array',
          'minItems': 2,
          'maxItems': 2,
          'items': {'type': 'number'},
        },
        'description':
            '[x, y] in parts of the frame: [0, 0] is the top left corner, '
            '[1, 1] the bottom right. The way of the pen or marker, or two '
            'opposite corners of any other tool; an arrow points to the second',
      },
      'color': {'type': 'string', 'description': '#RRGGBB. Default yellow'},
      'width': {
        'type': 'number',
        'description': "Thickness in parts of the frame's height. Default 0.01",
      },
      'filled': {'type': 'boolean', 'description': 'Fill the shape'},
    },
  };
}

/// Lines and shapes shown by a clip, in the order they were drawn.
class Drawing {
  Drawing(List<Stroke> strokes) : strokes = List.unmodifiable(strokes);
  final List<Stroke> strokes;

  /// How far it reaches from its middle, sideways and up or down.
  (double, double) get reach {
    var x = 0.0;
    var y = 0.0;
    for (final stroke in strokes) {
      final half = stroke.width / 2 + 0.002;
      for (final line in stroke.lines) {
        for (final p in line) {
          x = max(x, p.$1.abs() + half);
          y = max(y, p.$2.abs() + half);
        }
      }
    }
    return (x, y);
  }

  /// The same drawing with its points counted from its own middle, and where
  /// that middle was.
  (Drawing, DrawPoint) centred() {
    final all = [
      for (final s in strokes)
        for (final line in s.lines) ...line,
    ];
    final left = all.map((p) => p.$1).reduce(min);
    final right = all.map((p) => p.$1).reduce(max);
    final top = all.map((p) => p.$2).reduce(min);
    final bottom = all.map((p) => p.$2).reduce(max);
    final (x, y) = ((left + right) / 2, (top + bottom) / 2);
    return (
      Drawing([
        for (final s in strokes)
          s.copyWith(
            points: [for (final (px, py) in s.points) (px - x, py - y)],
          ),
      ]),
      (x, y),
    );
  }

  /// The first rule that is broken, or null.
  String? get problem {
    if (strokes.isEmpty) return 'the drawing is empty';
    if (strokes.fold(0, (sum, s) => sum + s.points.length) > 50000) {
      return 'the drawing has too many points';
    }
    final valid = RegExp(r'^#([0-9a-fA-F]{2})?[0-9a-fA-F]{6}$');
    for (final s in strokes) {
      if (s.points.isEmpty) return 'a stroke has no points';
      if (!valid.hasMatch(s.color)) {
        return '"${s.color}" is not a colour like #FFCC00';
      }
      if (!(s.width >= 0.0005 && s.width <= 0.3)) {
        return 'the thickness must be from 0.0005 to 0.3';
      }
      if (s.points.any((p) => !(p.$1.abs() < 10 && p.$2.abs() < 10))) {
        return 'a point is too far away';
      }
    }
    return null;
  }

  List<Object?> toJson() => [for (final s in strokes) s.toJson()];

  factory Drawing.fromJson(List<Object?> j) =>
      Drawing([for (final s in j) Stroke.fromJson(s! as Map)]);
}
