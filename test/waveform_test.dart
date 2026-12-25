import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/editor/waveform_painter.dart';

void main() {
  const second = ticksPerSecond;
  const media = MediaItem(
    id: 'm',
    kind: MediaKind.audio,
    path: '/a',
    name: 'a',
    duration: 4 * second,
    hasAudio: true,
  );
  // Silent for two seconds, then loud for two.
  final peaks = Uint8List(400)..fillRange(200, 400, 255);
  const clip = Clip(id: 'c', mediaId: 'm', start: second, duration: 4 * second);
  double at(Clip c, double from, double to) => peakBetween(
    peaks,
    c,
    media,
    (from * second).round(),
    (to * second).round(),
  );

  test('peaks follow the clip through offset, speed and direction', () {
    expect(at(clip, 1, 2.9), 0);
    expect(at(clip, 3.1, 4), 1);
    expect(at(clip.copyWith(sourceIn: second), 2.1, 3), 1);
    expect(at(clip.copyWith(speedPercent: 200), 1, 1.9), 0);
    expect(at(clip.copyWith(speedPercent: 200), 2.1, 2.5), 1);
    final back = clip.copyWith(reversed: true);
    expect(at(back, 1, 2.9), 1);
    expect(at(back, 3.1, 4.9), 0);
  });

  test('one loud moment is not lost when zoomed out', () {
    final click = Uint8List(400)..[123] = 255;
    expect(peakBetween(click, clip, media, 0, 9 * second), 1);
  });
}
