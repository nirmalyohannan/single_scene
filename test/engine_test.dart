import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/engine/media_engine.dart';

void main() {
  test('microseconds survive conversion to ticks and back', () {
    for (final us in [0, 1, 33333, 33334, 999999, 3600000001]) {
      expect(ticksToMicros(microsToTicks(us)), us);
    }
  });

  Timeline timeline({FrameRate rate = const FrameRate(30)}) {
    final frames = [7, 13, 100];
    var at = 0;
    return Timeline(
      id: 't',
      name: 'T',
      width: 1080,
      height: 1920,
      frameRate: rate,
      tracks: [
        Track(
          id: 'v',
          kind: TrackKind.video,
          clips: [
            for (final (i, n) in frames.indexed)
              Clip(
                id: 'c$i',
                mediaId: i == 1 ? 'silent' : 'loud',
                start: rate.toTicks((at += n) - n),
                duration: rate.toTicks(n),
              ),
          ],
        ),
      ],
    );
  }

  final project = Project(
    id: 'p',
    name: 'P',
    media: const [
      MediaItem(
        id: 'loud',
        kind: MediaKind.video,
        path: '/a',
        name: 'a',
        duration: 100 * ticksPerSecond,
        hasAudio: true,
      ),
      MediaItem(
        id: 'silent',
        kind: MediaKind.video,
        path: '/b',
        name: 'b',
        duration: 100 * ticksPerSecond,
      ),
    ],
    timelines: [timeline()],
  );

  test('joined clips stay joined, and start on the engine\'s frame times', () {
    for (final rate in FrameRate.supported) {
      final scene = sceneOf(project, timeline(rate: rate));
      final clips = (scene['videoTracks'] as List).single as List;
      var end = 0;
      for (final (i, clip) in clips.cast<Map<String, Object?>>().indexed) {
        expect(clip['startUs'], end);
        final frame = [0, 7, 20][i];
        // The same rounding as Scene.frameTimeUs in Kotlin.
        expect(clip['startUs'], frame * 1000000 * rate.den ~/ rate.num);
        end = (clip['startUs'] as int) + (clip['durationUs'] as int);
      }
    }
  });

  test('only clips with sound are mixed', () {
    final audio = sceneOf(project, timeline())['audioClips'] as List;
    expect(audio.map((c) => (c as Map)['path']), ['/a', '/a']);
  });

  test('sizes keep their shape and stay even', () {
    expect(scaledSize(timeline(), 2160), (2160, 3840));
    expect(scaledSize(timeline(), 540), (540, 960));
    final (w, h) = scaledSize(
      timeline().copyWith(width: 1080, height: 1350),
      540,
    );
    expect((w.isEven, h.isEven), (true, true));
  });
}
