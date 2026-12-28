// Draws the cards for camera log: on the left what the camera records, on the
// right the picture it stands for. Run after changing assets/samples/photo.jpg:
//
//   flutter test tool/samples/generate_test.dart
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';

double _p10(double v) => pow(10, v).toDouble();
double _p2(double v) => pow(2, v).toDouble();

/// The light of a level, as in Footage.kt.
double _light(CameraLog log, double v) => switch (log) {
  CameraLog.oLog => (exp((v - 0.614) / 0.139) - 0.019) / 16 * 7.37235,
  CameraLog.oLog2 || CameraLog.appleLog =>
    v >= 47.28711236 * pow(0.01 + 0.05641088, 2)
        ? _p2((v - 0.69336945) / 0.08550479) - 0.00964052
        : -0.05641088 + sqrt(v / 47.28711236),
  CameraLog.sLog3 =>
    v >= 171.2102946929 / 1023
        ? _p10((v * 1023 - 420) / 261.5) * 0.19 - 0.01
        : (v * 1023 - 95) * 0.01125 / (171.2102946929 - 95),
  CameraLog.vLog =>
    v < 0.181 ? (v - 0.125) / 5.6 : _p10((v - 0.598206) / 0.241514) - 0.00873,
  CameraLog.cLog3 =>
    0.9 *
        (v < 0.097465473
            ? -(_p10((0.12783901 - v) / 0.36726845) - 1) / 14.98325
            : v <= 0.15277891
            ? (v - 0.12512219) / 1.9754798
            : (_p10((v - 0.12240537) / 0.36726845) - 1) / 14.98325),
  CameraLog.logC3 =>
    v > 0.1496582
        ? (_p10((v - 0.385537) / 0.2471896) - 0.052272) / 5.555556
        : (v - 0.092809) / 5.367655,
  CameraLog.logC4 => () {
    final a = (_p2(18) - 16) / 117.45;
    const b = (1023 - 95) / 1023, c = 95 / 1023;
    return (_p2(14 * (v - c) / b + 6) - 64) / a;
  }(),
  CameraLog.fLog =>
    v < 0.100537775223865
        ? (v - 0.092864) / 8.735631
        : (_p10((v - 0.790453) / 0.344676) - 0.009468) / 0.555556,
  CameraLog.fLog2 =>
    v < 0.100686685370811
        ? (v - 0.092864) / 8.799461
        : (_p10((v - 0.384316) / 0.245281) - 0.064829) / 5.555556,
  CameraLog.nLog =>
    v < 452 / 1023
        ? pow(v / (650 / 1023), 3) - 0.0075
        : exp((v - 619 / 1023) / (150 / 1023)),
};

/// The level that a camera writes for [light]. More light is a higher level.
double _level(CameraLog log, double light) {
  var (low, high) = (0.0, 1.0);
  for (var i = 0; i < 30; i++) {
    final middle = (low + high) / 2;
    _light(log, middle) < light ? low = middle : high = middle;
  }
  return low;
}

void main() {
  const width = 240, height = 216;
  test('draws the log cards', () async {
    final codec = await instantiateImageCodec(
      File('assets/samples/photo.jpg').readAsBytesSync(),
      targetWidth: width,
      targetHeight: height,
    );
    final photo = (await codec.getNextFrame()).image;
    final pixels = (await photo.toByteData())!.buffer.asUint8List();
    final folder = Directory('assets/samples/log')..createSync(recursive: true);
    for (final log in CameraLog.values) {
      final levels = [
        for (var i = 0; i < 256; i++)
          _level(log, 0.9 * pow(i / 255, 2.2).toDouble()),
      ];
      final result = Uint8List.fromList(pixels);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          // The two halves meet in a slanted line.
          final edge = x - width / 2 - (height / 2 - y) * 0.25;
          final at = (y * width + x) * 4;
          if (edge > 1.5) continue;
          final rgb = [for (var c = 0; c < 3; c++) pixels[at + c]];
          // A camera's wide colours look pale on a normal screen.
          final light = [
            for (final v in rgb) 0.9 * pow(v / 255, 2.2).toDouble(),
          ];
          final grey =
              0.2126 * light[0] + 0.7152 * light[1] + 0.0722 * light[2];
          for (var c = 0; c < 3; c++) {
            final wide = grey + (light[c] - grey) * 0.65;
            final i = (pow(max(0, wide) / 0.9, 1 / 2.2) * 255).round();
            result[at + c] = edge > -1.5
                ? 255
                : (levels[i.clamp(0, 255)] * 255).round();
          }
        }
      }
      final buffer = await ImmutableBuffer.fromUint8List(result);
      final frame = await (await ImageDescriptor.raw(
        buffer,
        width: width,
        height: height,
        pixelFormat: PixelFormat.rgba8888,
      ).instantiateCodec()).getNextFrame();
      final png = await frame.image.toByteData(format: ImageByteFormat.png);
      final file = File('${folder.path}/${log.name}.png')
        ..writeAsBytesSync(png!.buffer.asUint8List());
      final done = Process.runSync('cwebp', [
        '-quiet', '-q', '82', file.path, //
        '-o', '${folder.path}/${log.name}.webp',
      ]);
      expect(done.exitCode, 0, reason: '${done.stderr}');
      file.deleteSync();
    }
  });
}
