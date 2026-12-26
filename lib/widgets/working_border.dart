import 'dart:math';

import 'package:flutter/material.dart';

import '../theme.dart';

/// Colours that run around [child] while the AI works on it.
class WorkingBorder extends StatefulWidget {
  const WorkingBorder({
    super.key,
    required this.working,
    required this.child,
    this.radius = 8,
  });
  final bool working;
  final double radius;
  final Widget child;

  @override
  State<WorkingBorder> createState() => _WorkingBorderState();
}

class _WorkingBorderState extends State<WorkingBorder>
    with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(WorkingBorder old) {
    super.didUpdateWidget(old);
    _update();
  }

  void _update() {
    // Some people turn animations off. The border then stands still.
    if (!widget.working || MediaQuery.disableAnimationsOf(context)) {
      _turn.stop();
    } else if (!_turn.isAnimating) {
      _turn.repeat();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: widget.working
        ? _BorderPainter(_turn, widget.radius)
        : null,
    child: widget.child,
  );
}

class _BorderPainter extends CustomPainter {
  _BorderPainter(this.turn, this.radius) : super(repaint: turn);
  final Animation<double> turn;
  final double radius;

  static const _width = 2.5;
  static const _colors = [
    SceneColors.text,
    Color(0xFF2F80FF),
    SceneColors.text,
    SceneColors.sound,
    Color(0xFFFF8A3D),
    SceneColors.sound,
    SceneColors.text,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    // One and a half lengths of the gradient lie across the box and slide by.
    final length = max(size.width, size.height) * 1.5;
    final from = -length * turn.value;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        box.deflate(_width / 2),
        Radius.circular(radius - _width / 2),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _width
        ..shader = LinearGradient(
          colors: _colors,
          tileMode: TileMode.repeated,
        ).createShader(Rect.fromLTWH(from, 0, length, length)),
    );
  }

  @override
  bool shouldRepaint(_BorderPainter old) => radius != old.radius;
}

/// Says that the AI is at work here.
class WorkingBadge extends StatelessWidget {
  const WorkingBadge({super.key});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [SceneColors.text, SceneColors.sound],
      ),
      borderRadius: BorderRadius.circular(10),
    ),
    child: const Text(
      'AI editing',
      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
    ),
  );
}
