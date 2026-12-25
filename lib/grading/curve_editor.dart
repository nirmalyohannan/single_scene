import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

typedef CurvePoints = List<(double, double)>;

const straightCurve = [(0.0, 0.0), (1.0, 1.0)];

/// Moves point [i] to [to], keeping the points in order.
CurvePoints movePoint(CurvePoints points, int i, Offset to) {
  const gap = 0.02;
  final low = i == 0 ? 0.0 : points[i - 1].$1 + gap;
  final high = i == points.length - 1 ? 1.0 : points[i + 1].$1 - gap;
  return [...points]
    ..[i] = (to.dx.clamp(low, high < low ? low : high), to.dy.clamp(0, 1));
}

/// Drag to move the nearest point or add one. Double-tap a point to remove it.
class CurveEditor extends StatefulWidget {
  const CurveEditor({
    super.key,
    required this.points,
    required this.color,
    required this.onStart,
    required this.onChanged,
  });

  final CurvePoints points;
  final Color color;
  final VoidCallback onStart;
  final ValueChanged<CurvePoints> onChanged;

  @override
  State<CurveEditor> createState() => _CurveEditorState();
}

class _CurveEditorState extends State<CurveEditor> {
  int? _held;
  Offset _tapped = Offset.zero;

  Offset _value(Offset at, Size size) => Offset(
    (at.dx / size.width).clamp(0, 1),
    (1 - at.dy / size.height).clamp(0, 1),
  );

  int? _near(Offset at, Size size) {
    int? best;
    var distance = 28.0;
    for (final (i, (x, y)) in widget.points.indexed) {
      final d = (Offset(x * size.width, (1 - y) * size.height) - at).distance;
      if (d < distance) {
        best = i;
        distance = d;
      }
    }
    return best;
  }

  void _start(Offset at, Size size) {
    widget.onStart();
    _held = _near(at, size);
    if (_held != null || widget.points.length >= 12) return;
    final value = _value(at, size);
    final i = widget.points.indexWhere((p) => p.$1 > value.dx);
    // Not right next to a point, where the curve would become a step.
    if (i <= 0) return;
    _held = i;
    widget.onChanged(
      movePoint([...widget.points]..insert(i, (value.dx, value.dy)), i, value),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final size = box.biggest;
      return GestureDetector(
        onPanDown: (d) => _start(d.localPosition, size),
        onPanUpdate: (d) {
          final i = _held;
          if (i == null || i >= widget.points.length) return;
          widget.onChanged(
            movePoint(widget.points, i, _value(d.localPosition, size)),
          );
        },
        onDoubleTapDown: (d) => _tapped = d.localPosition,
        onDoubleTap: () {
          final i = _near(_tapped, size);
          if (i == null || i == 0 || i == widget.points.length - 1) return;
          widget.onStart();
          widget.onChanged([...widget.points]..removeAt(i));
        },
        child: CustomPaint(
          size: size,
          painter: _CurvePainter(widget.points, widget.color),
        ),
      );
    },
  );
}

class _CurvePainter extends CustomPainter {
  _CurvePainter(this.points, this.color);
  final CurvePoints points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()..color = Colors.white24;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black38);
    for (var i = 0; i <= 4; i++) {
      final x = size.width * i / 4;
      final y = size.height * i / 4;
      canvas
        ..drawLine(Offset(x, 0), Offset(x, size.height), grid)
        ..drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final path = Path();
    for (var x = 0.0; x <= size.width; x += 2) {
      final y = (1 - curveAt(points, x / size.width)) * size.height;
      x == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    for (final (x, y) in points) {
      canvas.drawCircle(
        Offset(x * size.width, (1 - y) * size.height),
        6,
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_CurvePainter old) =>
      old.points != points || old.color != color;
}
