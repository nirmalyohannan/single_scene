import 'dart:math';
import 'dart:typed_data';

import 'package:scene_core/scene_core.dart';

import 'waveform_painter.dart';

/// The loudness of each frame of [clip], 0 to 1, without its volume setting.
List<double> frameLevels(
  Uint8List peaks,
  Clip clip,
  MediaItem media,
  FrameRate rate,
) => [
  for (var at = clip.start; at < clip.end; at += rate.ticksPerFrame)
    peakBetween(peaks, clip, media, at, at + rate.ticksPerFrame - 1),
];

/// A level between the background and the voice, or null if all is alike.
double? quietLevel(List<double> levels) {
  if (levels.isEmpty) return null;
  final sorted = [...levels]..sort();
  double part(double p) => sorted[((sorted.length - 1) * p).round()];
  final background = max(1 / 255, part(0.1));
  final voice = part(0.95);
  if (voice < background * 3) return null;
  return pow(background, 0.6) * pow(voice, 0.4) as double;
}

/// The frames, counted from the start of [levels], where it stays below
/// [quiet] for at least [shortest]. [margin] frames next to sound are kept.
List<(int, int)> findSilences(
  List<double> levels, {
  required double quiet,
  required int shortest,
  required int margin,
}) {
  final found = <(int, int)>[];
  var from = 0;
  for (var i = 0; i <= levels.length; i++) {
    if (i < levels.length && levels[i] < quiet) continue;
    if (i - from >= max(1, shortest)) {
      final start = from == 0 ? 0 : from + margin;
      final end = i == levels.length ? i : i - margin;
      if (end > start) found.add((start, end));
    }
    from = i + 1;
  }
  return found;
}
