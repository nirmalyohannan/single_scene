import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/editor/beats.dart';
import 'package:single_scene/editor/silence.dart';
import 'package:single_scene/editor/sounds_sheet.dart';

void main() {
  test('every sound effect has a file', () {
    for (final name in soundEffects.keys) {
      expect(File('assets/sounds/$name.m4a').existsSync(), isTrue);
    }
    expect(Directory('assets/sounds').listSync(), hasLength(12));
  });

  /// Drums at [bpm] from 2 s on, some missing, with noise and softer notes
  /// between them.
  List<double> song(double bpm, {double seconds = 60, double noise = 0.2}) {
    final random = Random(1);
    final onsets = [
      for (var i = 0; i < seconds * 100; i++) random.nextDouble() * noise,
    ];
    final beat = 60 / bpm;
    for (var k = 0; 2 + k * beat < seconds - 1; k++) {
      final at = 2 + k * beat;
      if (k % 7 != 5) {
        final late = random.nextInt(3) - 1;
        onsets[(at * 100).round() + late] = 0.7 + random.nextDouble();
      }
      onsets[((at + beat / 2) * 100).round()] += 0.4;
    }
    return onsets;
  }

  test('finds the beat at slow and fast tempos', () {
    for (final bpm in [88.0, 97.3, 120.0, 128.0, 151.0]) {
      final beats = findBeats(song(bpm));
      final beat = 60 / bpm;
      expect(beats.first, closeTo(2, 0.04), reason: '$bpm');
      expect(beats.length, closeTo(57 / beat, 2), reason: '$bpm');
      for (final b in beats) {
        final k = (b - 2) / beat;
        expect((k - k.round()).abs() * beat, lessThan(0.045), reason: '$bpm');
      }
    }
  });

  test('sound without a pulse has no beats', () {
    expect(findBeats(List.filled(3000, 0)), isEmpty);
    expect(findBeats(List.filled(3000, 0.4)), isEmpty);
    expect(findBeats(const [1, 0, 1]), isEmpty);
    final random = Random(3);
    expect(
      findBeats([for (var i = 0; i < 6000; i++) random.nextDouble()]),
      isEmpty,
    );
  });

  test('finds pauses, and keeps a margin next to words only', () {
    final levels = [
      ...List.filled(20, 0.01), // Start.
      ...List.filled(30, 0.5),
      ...List.filled(5, 0.01), // Too short.
      ...List.filled(30, 0.4),
      ...List.filled(40, 0.02),
      ...List.filled(30, 0.6),
      ...List.filled(20, 0.01), // End.
    ];
    final quiet = quietLevel(levels)!;
    expect(quiet, inExclusiveRange(0.03, 0.3));
    expect(findSilences(levels, quiet: quiet, shortest: 10, margin: 3), [
      (0, 17),
      (88, 122),
      (158, 175),
    ]);
    expect(quietLevel(List.filled(50, 0.4)), isNull);
    expect(quietLevel(const []), isNull);
    // A margin larger than the pause leaves nothing to cut.
    expect(
      findSilences(levels, quiet: quiet, shortest: 10, margin: 25).length,
      0,
    );
  });

  test('levels follow the clip', () {
    const media = MediaItem(
      id: 'm',
      kind: MediaKind.audio,
      path: '/a',
      name: 'a',
      duration: 4 * ticksPerSecond,
      hasAudio: true,
    );
    final peaks = Uint8List(400)..fillRange(200, 400, 255);
    const clip = Clip(
      id: 'c',
      mediaId: 'm',
      start: 5 * ticksPerSecond,
      duration: 2 * ticksPerSecond,
      sourceIn: ticksPerSecond,
    );
    final levels = frameLevels(peaks, clip, media, const FrameRate(25));
    expect(levels, hasLength(50));
    expect(levels.sublist(0, 25), everyElement(0));
    expect(levels.sublist(25), everyElement(1));
  });
}
