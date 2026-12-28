import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../widgets/setting_slider.dart';

const _angles = [0.0, 2 * pi / 3, 4 * pi / 3];

/// Splits a wheel's values into a place on the disc and an overall level.
(Offset, double) wheelToPoint(Rgb v) {
  final level = (v.red + v.green + v.blue) / 3;
  var point = Offset.zero;
  for (final (i, value) in v.values.indexed) {
    point += Offset(cos(_angles[i]), sin(_angles[i])) * value * (2 / 3);
  }
  return (point, level);
}

Rgb pointToWheel(Offset point, double level) {
  final reach = point.distance > 1 ? point / point.distance : point;
  final [r, g, b] = [
    for (final angle in _angles)
      (reach.dx * cos(angle) + reach.dy * sin(angle) + level)
          .clamp(-1, 1)
          .toDouble(),
  ];
  return Rgb(r, g, b);
}

/// A disc of colours: drag to push the picture towards one. Dragging moves the
/// point less than the finger, for precision. Double-tap the name to reset.
class ColorWheel extends StatelessWidget {
  const ColorWheel({
    super.key,
    required this.label,
    required this.value,
    required this.onStart,
    required this.onChanged,
  });

  final String label;
  final Rgb value;
  final VoidCallback onStart;
  final ValueChanged<Rgb> onChanged;

  @override
  Widget build(BuildContext context) {
    final (point, level) = wheelToPoint(value);
    return Column(
      children: [
        GestureDetector(
          onDoubleTap: () {
            onStart();
            onChanged(const Rgb());
          },
          child: Text(label),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: AspectRatio(
            aspectRatio: 1,
            child: LayoutBuilder(
              builder: (context, box) => Semantics(
                label: '$label wheel',
                child: RawGestureDetector(
                  gestures: {
                    _EagerPan: GestureRecognizerFactoryWithHandlers<_EagerPan>(
                      _EagerPan.new,
                      (pan) => pan
                        ..onStart = ((_) => onStart())
                        ..onUpdate = (d) => onChanged(
                          pointToWheel(
                            point + d.delta.scale(1, -1) / box.maxWidth,
                            level,
                          ),
                        ),
                    ),
                  },
                  child: CustomPaint(painter: _Disc(point)),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: SettingSlider.height,
          width: 150,
          child: SettingSlider(
            label: 'Level',
            value: level,
            min: -1,
            max: 1,
            normal: 0,
            format: (v) => '${(v * 100).round()}',
            onStart: onStart,
            onChanged: (v) => onChanged(pointToWheel(point, v)),
          ),
        ),
      ],
    );
  }
}

/// Takes every drag that starts on it, or the row around it would scroll.
class _EagerPan extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _Disc extends CustomPainter {
  _Disc(this.point);
  final Offset point;

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final circle = Rect.fromCircle(center: middle, radius: radius);
    canvas
      ..drawCircle(
        middle,
        radius,
        Paint()
          // Red is on the right and hues go anticlockwise, as on a scope.
          ..shader = SweepGradient(
            colors: [
              for (var i = 0; i <= 6; i++)
                HSVColor.fromAHSV(1, (360 - i * 60) % 360, 0.75, 0.8).toColor(),
            ],
          ).createShader(circle),
      )
      ..drawCircle(
        middle,
        radius,
        Paint()
          ..shader = const RadialGradient(
            colors: [Color(0xFF606060), Color(0x00606060)],
          ).createShader(circle),
      )
      ..drawCircle(
        middle + Offset(point.dx, -point.dy) * radius,
        8,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
  }

  @override
  bool shouldRepaint(_Disc old) => old.point != point;
}
