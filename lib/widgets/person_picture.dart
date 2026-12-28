import 'package:flutter/material.dart';

/// A drawn person in which only [part] is bright: 'People', 'Background',
/// 'Hair', 'Skin' or 'Clothes'.
class PersonPicture extends StatelessWidget {
  const PersonPicture(this.part, {super.key});
  final String part;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.infinite, painter: _Person(part));
}

class _Person extends CustomPainter {
  const _Person(this.part);
  final String part;

  @override
  void paint(Canvas canvas, Size size) {
    Paint paint(String of) =>
        Paint()
          ..color = part == of || part == 'People' && of != 'Background'
              ? Colors.white
              : switch (of) {
                  'Background' => const Color(0xFF23282F),
                  'Hair' => const Color(0xFF3A414A),
                  'Skin' => const Color(0xFF59616C),
                  _ => const Color(0xFF484F59),
                };
    canvas.drawRect(Offset.zero & size, paint('Background'));
    // Drawn on 100 by 100, in the middle.
    canvas
      ..translate(size.width / 2, 0)
      ..scale(size.height / 100)
      ..drawOval(const Rect.fromLTRB(-23, 13, 23, 70), paint('Hair'))
      ..drawRRect(
        RRect.fromLTRBAndCorners(
          -38,
          73,
          38,
          110,
          topLeft: const Radius.circular(24),
          topRight: const Radius.circular(24),
        ),
        paint('Clothes'),
      )
      ..drawPath(
        Path()
          ..addRRect(RRect.fromLTRBR(-8, 55, 8, 82, const Radius.circular(8)))
          ..addOval(const Rect.fromLTRB(-16, 24, 16, 65)),
        paint('Skin'),
      )
      ..drawPath(
        Path()
          ..moveTo(-18, 42)
          ..quadraticBezierTo(-14, 28, 6, 26)
          ..quadraticBezierTo(16, 30, 18, 42)
          ..lineTo(20, 24)
          ..lineTo(0, 14)
          ..lineTo(-20, 24)
          ..close(),
        paint('Hair'),
      );
  }

  @override
  bool shouldRepaint(_Person old) => old.part != part;
}
