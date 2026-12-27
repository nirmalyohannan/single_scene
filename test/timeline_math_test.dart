import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/editor/timeline_math.dart';

void main() {
  test('snaps to the closest target in reach', () {
    expect(snapTo(105, [100, 108, 300], 10), 108);
    expect(snapTo(120, [100, 108], 10), 120);
    expect(snapTo(5, [], 10), 5);
  });

  test('a long clip changes place after passing half its neighbour', () {
    Clip clip(String id, int start, int length) =>
        Clip(id: id, mediaId: 'm', start: start, duration: length);
    final clips = [clip('a', 0, 10), clip('b', 10, 100), clip('c', 110, 20)];
    expect(dropIndex(clips, clips[1], -4), 1);
    expect(dropIndex(clips, clips[1], -6), 0);
    expect(dropIndex(clips, clips[1], 9), 1);
    expect(dropIndex(clips, clips[1], 11), 2);
    expect(dropIndex(clips, clips[0], 0), 0);
    expect(dropIndex(clips, clips[2], 0), 2);
  });

  test('a clip goes to the closest gap that is long enough', () {
    Clip clip(int start, int length) =>
        Clip(id: '$start', mediaId: 'm', start: start, duration: length);
    final clips = [clip(10, 10), clip(25, 10), clip(60, 10)];
    expect(nearestFree(clips, 40, 20), 40);
    expect(nearestFree(clips, 45, 20), 40);
    expect(nearestFree(clips, 58, 20), 70);
    expect(nearestFree(clips, 21, 5), 20);
    expect(nearestFree(clips, 12, 10), 0);
    expect(nearestFree([], 7, 5), 7);
    expect(nextFree(clips, 5, 10), 35);
    expect(nextFree(clips, 41, 20), 70);
    expect(nextFree(clips, 0, 10), 0);
  });

  test('finds the row at a height', () {
    expect(
      [
        for (final y in [-5.0, 29.0, 31.0, 999.0]) rowAt([30, 60], y),
      ],
      [0, 0, 1, 1],
    );
  });

  test('trims stop at the media and at neighbours', () {
    const rate = FrameRate(30);
    final f = rate.ticksPerFrame;
    final media = MediaItem(
      id: 'm',
      kind: MediaKind.video,
      path: '/a',
      name: 'a',
      duration: 100 * f + f ~/ 2,
    );
    final clip = Clip(
      id: 'b',
      mediaId: 'm',
      start: 20 * f,
      duration: 10 * f,
      sourceIn: 40 * f,
    );
    final track = Track(
      id: 't',
      kind: TrackKind.video,
      clips: [
        Clip(id: 'a', mediaId: 'm', start: 0, duration: 15 * f),
        clip,
        Clip(id: 'c', mediaId: 'm', start: 50 * f, duration: f),
      ],
    );
    expect(trimLimits(track, clip, media, rate, ripple: true), (
      -20 * f,
      80 * f,
    ));
    expect(trimLimits(track, clip, media, rate, ripple: false), (
      15 * f,
      50 * f,
    ));
    // At double speed the same media fills half the time.
    final fast = clip.copyWith(speedPercent: 200);
    expect(trimLimits(track, fast, media, rate, ripple: true), (0, 50 * f));
    // A frozen frame can be any length.
    final (first, last) = trimLimits(
      track,
      clip.copyWith(freezeAt: 0),
      media,
      rate,
      ripple: true,
    );
    expect(last - first, greaterThan(1000000 * f));
  });
}
