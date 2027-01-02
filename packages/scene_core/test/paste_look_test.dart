import 'package:scene_core/scene_core.dart';
import 'package:test/test.dart';

void main() {
  const s = ticksPerSecond;
  MediaItem video(String id) => MediaItem(
    id: id,
    kind: MediaKind.video,
    path: '/$id',
    name: id,
    duration: 20 * s,
    width: 1920,
    height: 1080,
    hasAudio: true,
  );

  const object = Area(
    id: 'o',
    mask: Mask(MaskShape.object, objectId: 'f'),
  );
  final from = Clip(
    id: 'from',
    mediaId: 'a',
    start: 0,
    duration: 4 * s,
    sourceIn: 2 * s,
    grade: Grade.none.withProp(GradeProp.exposure, 1),
    flipX: true,
    blend: Blend.screen,
    outro: const Transition(TransitionKind.circle, s),
    fadeIn: 3 * s,
    onlyPeople: true,
    peopleId: 'p',
    mask: const Mask(MaskShape.circle),
    props: {
      ClipProp.fxGrain: const Animated(0.5),
      ClipProp.volume: const Animated(0.2),
      ClipProp.maskX: const Animated(0.3),
      ClipProp.scale: Animated.keyed(const [
        Keyframe(2 * s, 1),
        Keyframe(4 * s, 2, Easing.hold),
      ]),
    },
    areas: const [
      Area(id: 'r', mask: Mask(MaskShape.people)),
      object,
    ],
  );

  Editor open(List<Clip> clips, {List<Clip> sounds = const []}) => Editor(
    Project(
      id: 'p',
      name: 'P',
      media: [video('a'), video('b')],
      findings: const [
        Finding(
          id: 'f',
          kind: FindingKind.object,
          mediaId: 'a',
          name: 'Ball',
          path: '/f',
          from: 0,
          to: 20 * s,
        ),
        Finding(
          id: 'p',
          kind: FindingKind.people,
          mediaId: 'a',
          name: 'People',
          path: '/p',
          from: 0,
          to: 20 * s,
        ),
      ],
      timelines: [
        Timeline(
          id: 't',
          name: 'T',
          width: 1080,
          height: 1920,
          frameRate: const FrameRate(30),
          tracks: [
            Track(id: 'v', kind: TrackKind.video, clips: clips),
            Track(id: 's', kind: TrackKind.audio, clips: sounds),
          ],
        ),
      ],
    ),
  );

  Clip paste(Editor e, String to, [Set<LookPart> parts = const {}]) {
    e.apply([
      CommandCall('clip_paste_look', {
        'timelineId': 't',
        'clipId': to,
        'fromClipId': 'from',
        for (final p in parts) p.name: true,
      }),
    ]);
    return [for (final t in e.project.timelines.single.tracks) ...t.clips]
        .firstWhere((c) => c.id == to);
  }

  const other = Clip(
    id: 'to',
    mediaId: 'b',
    start: 4 * s,
    duration: 2 * s,
    sourceIn: 5 * s,
    speedPercent: 200,
    props: {ClipProp.fxBlur: Animated(0.4), ClipProp.rotation: Animated(9)},
  );

  test('everything that fits is taken over, but not time', () {
    final e = open([from, other]);
    final clip = paste(e, 'to');
    expect(clip.grade.props, {GradeProp.exposure: 1});
    expect(
      (clip.flipX, clip.blend, clip.onlyPeople),
      (true, Blend.screen, true),
    );
    expect(clip.peopleId, isNull, reason: 'found in other footage');
    expect(clip.mask!.shape, MaskShape.circle);
    expect(clip.prop(ClipProp.maskX).fixed, 0.3);
    expect(clip.prop(ClipProp.volume).fixed, 0.2);
    expect(clip.fadeIn, 2 * s, reason: 'not longer than the clip');
    // Its own effect and turn are replaced.
    expect(clip.props.keys, isNot(contains(ClipProp.fxBlur)));
    expect(clip.props.keys, isNot(contains(ClipProp.rotation)));
    // The object is only in the other footage.
    expect(clip.areas.single.mask.shape, MaskShape.people);
    expect(
      (clip.start, clip.duration, clip.sourceIn, clip.speedPercent),
      (4 * s, 2 * s, 5 * s, 200),
    );
    e.undo();
    expect(e.project.timelines.single.tracks.first.clips.last, same(other));
  });

  test('movement keeps its time from the start of the clip', () {
    final clip = paste(open([from, other]), 'to', {LookPart.position});
    // 2 s after the start, which is 4 s of footage at twice the speed.
    expect(
      [for (final k in clip.prop(ClipProp.scale).keys) (k.at, k.value)],
      [(5 * s, 1.0), (9 * s, 2.0)],
    );
    expect(clip.prop(ClipProp.scale).keys.last.easing, Easing.hold);
  });

  test('round corners go with cropping', () {
    final round = from.withProp(ClipProp.corners, const Animated(0.4));
    final clip = paste(open([round, other]), 'to', {LookPart.crop});
    expect(clip.prop(ClipProp.corners).fixed, 0.4);
    expect(clip.flipX, isTrue);
    expect(clip.props.keys, isNot(contains(ClipProp.fxGrain)));
  });

  test('only the chosen parts change', () {
    final clip = paste(open([from, other]), 'to', {LookPart.colour});
    expect(clip.grade.isNone, isFalse);
    expect(clip.props, other.props);
    expect((clip.mask, clip.onlyPeople, clip.areas.length), (null, false, 0));
  });

  test('objects go along within the same footage', () {
    final e = open([
      from,
      const Clip(id: 'to', mediaId: 'a', start: 4 * s, duration: s),
    ]);
    final clip = paste(e, 'to');
    expect(clip.areas, hasLength(2));
    expect({for (final a in clip.areas) a.id}, isNot(contains('o')));
    expect(clip.peopleId, 'p');
  });

  test('sounds and texts take only what they can have', () {
    final e = open(
      [
        from,
        const Clip(
          id: 'words',
          mediaId: 'text',
          start: 4 * s,
          duration: s,
          text: TextContent('Hi'),
        ),
      ],
      sounds: [const Clip(id: 'to', mediaId: 'b', start: 0, duration: 5 * s)],
    );
    final sound = paste(e, 'to');
    expect(sound.props.keys, [ClipProp.volume]);
    expect((sound.grade.isNone, sound.mask), (true, null));
    final words = paste(e, 'words');
    expect((words.onlyPeople, words.areas.length), (false, 0));
    expect(words.mask, isNotNull);
    expect(words.props.keys, isNot(contains(ClipProp.volume)));
  });

  test('a clip says what can be taken from it', () {
    expect(
      [
        for (final p in LookPart.values)
          if (p.isIn(other)) p,
      ],
      [LookPart.effects, LookPart.position],
    );
    expect(LookPart.values.every((p) => p.isIn(from)), isTrue);
  });
}
