// Draws the logo and every launcher icon. Run after changing the drawing:
//
//   flutter test tool/brand/generate_test.dart
//
// The mark is the sister of Single Shot's: a half filled with the same colours,
// a rule, and a thin outline. The disc became a film frame, the rule a playhead,
// and the dash a play sign.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

const _ink = Color(0xFF181D24);
const _tile = [Color(0xFFFEFDFB), Color(0xFFF6F4EF)];
const _mark = Size(560, 440);
const _line = 17.0;

/// Single Shot's colours, on a grid over the filled half. 0 is outside its disc.
const _colors = [
  [0, 0, 0, 0, 0xfd9d41, 0xfc8629, 0xfe7f2e],
  [0, 0, 0xfec678, 0xfea961, 0xfd894a, 0xfe7139, 0xfc5f2d],
  [0, 0xfed897, 0xfebb82, 0xfd9b6c, 0xfd7856, 0xfb5b46, 0xf6463e],
  [0xf2fbec, 0xdbd4aa, 0xe1b491, 0xe18e7a, 0xe16a64, 0xda4d54, 0xd83946],
  [0x81dacb, 0x8fc6bb, 0x95a5a2, 0x9e7e87, 0xa25a6f, 0xa2415a, 0xa5344c],
  [0x6dd1db, 0x3da2bf, 0x4a86a6, 0x566689, 0x5c4a70, 0x5f3559, 0x622948],
  [0, 0x1073a9, 0x1d6195, 0x2a4e7b, 0x303d62, 0x312f4d, 0x33273e],
  [0, 0, 0x124371, 0x1a395d, 0x1b2e4b, 0x1e283d, 0x1e2330],
  [0, 0, 0, 0, 0x162030, 0x1a212d, 0x1d222b],
];

/// Blends the known colours around each point.
Future<Image> _gradient() async {
  const width = 300, height = 360;
  final pixels = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final sum = [0.0, 0.0, 0.0];
      var weight = 0.0;
      for (var j = 0; j < 9; j++) {
        for (var i = 0; i < 7; i++) {
          final color = _colors[j][i];
          if (color == 0) continue;
          final dx = x / width * 6 - i, dy = y / height * 8 - j;
          // The second part reaches the corners, which have no colour near.
          final d = dx * dx + dy * dy;
          final k = exp(-d / 1.125) + 1e-4 * exp(-d / 6);
          for (var c = 0; c < 3; c++) {
            sum[c] += (color >> (16 - 8 * c) & 255) * k;
          }
          weight += k;
        }
      }
      final at = (y * width + x) * 4;
      for (var c = 0; c < 3; c++) {
        pixels[at + c] = (sum[c] / weight).round();
      }
      pixels[at + 3] = 255;
    }
  }
  final descriptor = ImageDescriptor.raw(
    await ImmutableBuffer.fromUint8List(pixels),
    width: width,
    height: height,
    pixelFormat: PixelFormat.rgba8888,
  );
  return (await (await descriptor.instantiateCodec()).getNextFrame()).image;
}

/// [gradient] is null for icons that the phone colours itself.
void _paint(Canvas canvas, Image? gradient) {
  const half = Rect.fromLTRB(0, 40, 300, 400);
  final frame = RRect.fromRectAndCorners(
    half,
    topLeft: const Radius.circular(60),
    bottomLeft: const Radius.circular(60),
  );
  if (gradient == null) {
    canvas.drawRRect(frame, Paint()..color = _ink);
  } else {
    canvas
      ..save()
      ..clipRRect(frame)
      ..drawImageRect(
        gradient,
        Rect.fromLTWH(
          0,
          0,
          gradient.width.toDouble(),
          gradient.height.toDouble(),
        ),
        half,
        Paint()..filterQuality = FilterQuality.high,
      )
      ..restore();
  }
  final line = Paint()
    ..color = _ink
    ..style = PaintingStyle.stroke
    ..strokeWidth = _line
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  const right = 560 - _line / 2, top = 40 + _line / 2, bottom = 400 - _line / 2;
  const corner = Radius.circular(52);
  canvas
    ..drawLine(
      const Offset(326, _line / 2),
      const Offset(326, 440 - _line / 2),
      line,
    )
    ..drawPath(
      Path()
        ..moveTo(374, top)
        ..lineTo(right - 52, top)
        ..arcToPoint(const Offset(right, top + 52), radius: corner)
        ..lineTo(right, bottom - 52)
        ..arcToPoint(const Offset(right - 52, bottom), radius: corner)
        ..lineTo(374, bottom),
      line,
    )
    ..drawPath(
      Path()
        ..moveTo(416, 186)
        ..lineTo(472, 220)
        ..lineTo(416, 254)
        ..close(),
      line,
    );
}

enum _Shape { rounded, none }

Future<void> _write(
  String path,
  int size,
  Image? gradient, {
  required double width,
  _Shape shape = _Shape.none,
  double margin = 0,
}) async {
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder);
  final all = (Offset.zero & Size.square(size.toDouble())).deflate(
    size * margin,
  );
  if (shape == _Shape.rounded) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(all, Radius.circular(all.width * 0.2237)),
      Paint()..shader = Gradient.linear(all.topCenter, all.bottomCenter, _tile),
    );
  }
  final scale = all.width * width / _mark.width;
  canvas
    ..translate(all.center.dx, all.center.dy)
    ..scale(scale)
    ..translate(-_mark.width / 2, -_mark.height / 2);
  _paint(canvas, gradient);
  final image = await recorder.endRecording().toImage(size, size);
  final png = await image.toByteData(format: ImageByteFormat.png);
  File(path)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(png!.buffer.asUint8List());
}

void main() {
  test('writes the logo and the icons', () async {
    final gradient = await _gradient();
    await _write(
      'assets/branding/logo_256.png',
      256,
      gradient,
      width: 0.68,
      shape: _Shape.rounded,
    );
    // Mac icons leave a margin.
    await _write(
      'desktop/AppIcon.png',
      1024,
      gradient,
      width: 0.68,
      shape: _Shape.rounded,
      margin: 100 / 1024,
    );
    const densities = {
      'mdpi': 1.0,
      'hdpi': 1.5,
      'xhdpi': 2.0,
      'xxhdpi': 3.0,
      'xxxhdpi': 4.0,
    };
    for (final MapEntry(key: name, value: density) in densities.entries) {
      final folder = 'android/app/src/main/res/mipmap-$name';
      await _write(
        '$folder/ic_launcher.png',
        (48 * density).round(),
        gradient,
        width: 0.66,
        shape: _Shape.rounded,
      );
      // Launchers show only a circle of 66 of these 108 units for certain.
      final layer = (108 * density).round();
      await _write(
        '$folder/ic_launcher_foreground.png',
        layer,
        gradient,
        width: 0.47,
      );
      await _write(
        '$folder/ic_launcher_monochrome.png',
        layer,
        null,
        width: 0.47,
      );
    }
  });
}
