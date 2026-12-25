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

  test('sound overlaps during a transition, and the length stays', () {
    var t = timeline();
    final clips = [...t.tracks.first.clips];
    clips[1] = clips[1].copyWith(
      transition: () =>
          Transition(TransitionKind.dissolve, const FrameRate(30).toTicks(4)),
    );
    final loud = Project(
      id: 'p',
      name: 'P',
      media: [
        for (final id in ['loud', 'silent'])
          MediaItem(
            id: id,
            kind: MediaKind.video,
            path: id,
            name: id,
            duration: 100 * ticksPerSecond,
            hasAudio: true,
          ),
      ],
      timelines: [t],
    );
    t = t.copyWith(tracks: [t.tracks.first.copyWith(clips: clips)]);
    final scene = sceneOf(loud, t);
    final [a as Map, b as Map, _] = scene['audioClips']! as List;
    const frame = 1000000 / 30;
    expect(a['startUs'] + a['durationUs'], closeTo(9 * frame, 2));
    expect(b['startUs'], closeTo(5 * frame, 2));
    expect(b['sourceInUs'], closeTo(-2 * frame, 2));
    expect([
      a['fadeOutUs'],
      b['fadeInUs'],
    ], everyElement(closeTo(4 * frame, 2)));
    final video = (scene['videoTracks']! as List).single as List;
    expect((video[1] as Map)['startUs'], closeTo(7 * frame, 2));
    expect((video[1] as Map)['transitionHalfUs'], closeTo(2 * frame, 2));
    expect((video[2] as Map).containsKey('transition'), isFalse);
  });

  test('a neutral grade sends neutral numbers', () {
    final map = gradeOf(Grade.none, project);
    expect(map['light'], everyElement(closeTo(1, 1e-9)));
    expect(map['gamma'], [1, 1, 1]);
    expect(map['gain'], [1, 1, 1]);
    expect(map.containsKey('curves'), isFalse);
  });

  test('white balance keeps the brightness of grey', () {
    final warm = gradeOf(
      Grade.none
          .withProp(GradeProp.temperature, 1)
          .withProp(GradeProp.tint, -0.5),
      project,
    );
    final [r, g, b] = (warm['light']! as List).cast<double>();
    expect(0.2126 * r + 0.7152 * g + 0.0722 * b, closeTo(1, 1e-9));
    expect(r, greaterThan(b * 1.9));
  });
}
