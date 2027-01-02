import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

/// The loudest peak, 0 to 1, that [clip] plays from [from] to [to] on the
/// timeline. [peaks] has one byte for each hundredth of a second of media.
double peakBetween(
  Uint8List peaks,
  Clip clip,
  MediaItem media,
  int from,
  int to,
) {
  int index(int ticks) => clip.mediaAt(ticks, media) * 100 ~/ ticksPerSecond;
  final a = index(from);
  final b = index(to);
  // Backwards, the later moment comes first in the media.
  final first = max(0, min(a, b));
  final last = min(max(a, b), peaks.length - 1);
  var peak = 0;
  for (var i = first; i <= last; i++) {
    if (peaks[i] > peak) peak = peaks[i];
  }
  return peak / 255;
}

/// Draws how loud a clip is, including its volume.
class WaveformPainter extends CustomPainter {
  WaveformPainter({
    required this.peaks,
    required this.clip,
    required this.media,
    required this.start,
    required this.ticksPerPixel,
    required this.from,
    required this.to,
    this.color = Colors.white70,
    this.line = false,
  });

  static const _step = 3.0;

  final Uint8List? peaks;
  final Clip clip;
  final MediaItem media;

  /// Where the clip starts on the timeline, also during a trim.
  final int start;
  final double ticksPerPixel;

  /// The pixels that are on screen.
  final double from;
  final double to;
  final Color color;

  /// Whether to draw how the volume moves too.
  final bool line;

  @override
  void paint(Canvas canvas, Size size) {
    final peaks = this.peaks;
    if (peaks == null) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = _step - 1;
    final middle = size.height / 2;
    final first = (from / _step).floor() * _step;
    for (var x = first; x < min(to, size.width); x += _step) {
      final at = start + (x * ticksPerPixel).round();
      final level =
          peakBetween(
            peaks,
            clip,
            media,
            at,
            at + (_step * ticksPerPixel).round(),
          ) *
          clip.valueAt(ClipProp.volume, at);
      final half = max(0.5, min(1, level) * (middle - 2));
      canvas.drawLine(
        Offset(x + 1, middle - half),
        Offset(x + 1, middle + half),
        paint,
      );
    }
    if (line && clip.prop(ClipProp.volume).moves) _drawVolume(canvas, size);
  }

  void _drawVolume(Canvas canvas, Size size) {
    final volume = clip.prop(ClipProp.volume);
    final most = volume.keys.any((k) => k.value > 2) ? 4 : 2;
    double y(double v) => 3 + (size.height - 6) * (1 - v / most);
    final path = Path();
    for (var x = from; x <= min(to, size.width); x += 2) {
      final at = start + (x * ticksPerPixel).round();
      final high = y(clip.valueAt(ClipProp.volume, at));
      x == from ? path.moveTo(x, high) : path.lineTo(x, high);
    }
    const color = Color(0xFFFFCC00);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = color,
    );
    for (final k in volume.keys) {
      final x = (clip.ticksAt(k.at) - clip.start) / ticksPerPixel;
      if (x < from || x > to) continue;
      canvas.drawCircle(Offset(x, y(k.value)), 3, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(WaveformPainter old) =>
      peaks != old.peaks ||
      clip != old.clip ||
      start != old.start ||
      ticksPerPixel != old.ticksPerPixel ||
      from != old.from ||
      to != old.to;
}
