import 'dart:convert';
import 'dart:math';

import 'package:scene_core/scene_core.dart';
import 'package:test/test.dart';

const fps = FrameRate(30);

void main() {
  late Editor editor;
  late String timeline, video, audio, media;

  EditResult run(String name, Map<String, Object?> args) =>
      editor.apply([CommandCall(name, args)]);

  List<Clip> clips([int track = 0]) =>
      editor.project.timelineById(timeline).tracks[track].clips;

  List<(int, int)> spans() => [
    for (final c in clips()) (fps.floorFrame(c.start), fps.floorFrame(c.end)),
  ];

  String add({int? start, int? length, int? sourceIn}) => run('clip_add', {
    'timelineId': timeline,
    'trackId': video,
    'mediaId': media,
    'startFrame': ?start,
    'durationFrames': ?length,
    'sourceInFrame': ?sourceIn,
  }).createdIds.single;

  setUp(() {
    var n = 0;
    timeline = 'T';
    video = 'V';
    audio = 'A';
    editor = Editor(
      Project(
        id: 'P',
        name: 'Test',
        timelines: [
          Timeline(
            id: timeline,
            name: 'Main',
            width: 1080,
            height: 1920,
            frameRate: fps,
            tracks: [
              Track(id: video, kind: TrackKind.video),
              Track(id: audio, kind: TrackKind.audio),
            ],
          ),
        ],
      ),
      newId: () => 'id${n++}',
    );
    media = run('media_add', {
      'kind': 'video',
      'path': '/original.mp4',
      'name': 'Original',
      'durationTicks': 10 * ticksPerSecond,
      'hasAudio': true,
    }).createdIds.single;
  });

  Matcher fails(String text) => throwsA(
    isA<EditException>().having((e) => e.message, 'message', contains(text)),
  );

  group('time', () {
    test('every supported rate has a whole number of ticks per frame', () {
      for (final r in FrameRate.supported) {
        expect(ticksPerSecond * r.den % r.num, 0, reason: '$r');
      }
    });

    test('29.97 does not drift over ten hours', () {
      const rate = FrameRate(30000, 1001);
      const frames = 1078921;
      expect(rate.floorFrame(rate.toTicks(frames)), frames);
      expect(rate.floorFrame(rate.toTicks(frames) - 1), frames - 1);
    });

    test('rejects unknown rates', () {
      for (final text in ['31', '30/0', '30/1/1', '', 'x']) {
        expect(() => FrameRate.parse(text), throwsFormatException);
      }
    });
  });

  group('clips', () {
    test('append in order and use the whole media by default', () {
      add();
      add(length: 30);
      expect(spans(), [(0, 300), (300, 330)]);
    });

    test('cannot overlap or run past the media', () {
      add(length: 60);
      expect(() => add(start: 30, length: 60), fails('overlaps'));
      expect(() => add(length: 301), fails('past the end'));
      expect(spans(), [(0, 60)]);
    });

    test('split keeps the picture continuous, also at changed speed', () {
      final id = add(length: 100);
      run('clip_set_speed', {
        'timelineId': timeline,
        'clipId': id,
        'percent': 150,
      });
      final before = clips().single;
      run('clip_split', {'timelineId': timeline, 'clipId': id, 'atFrame': 21});
      final [left, right] = clips();
      expect(left.end, right.start);
      expect(left.sourceOut, right.sourceIn);
      expect(right.sourceOut, before.sourceOut);
      expect(right.end, before.end);
    });

    test('split must be inside the clip', () {
      final id = add(length: 100);
      for (final at in [0, 100, 200]) {
        expect(
          () => run('clip_split', {
            'timelineId': timeline,
            'clipId': id,
            'atFrame': at,
          }),
          fails('inside the clip'),
        );
      }
    });

    test('start trim moves the source; ripple closes the gap', () {
      final id = add(length: 100);
      add(length: 50);
      run('clip_trim', {
        'timelineId': timeline,
        'clipId': id,
        'startFrame': 20,
      });
      expect(spans(), [(20, 100), (100, 150)]);
      expect(clips().first.sourceIn, fps.toTicks(20));
      editor.undo();
      run('clip_trim', {
        'timelineId': timeline,
        'clipId': id,
        'startFrame': 20,
        'ripple': true,
      });
      expect(spans(), [(0, 80), (80, 130)]);
      expect(clips().first.sourceIn, fps.toTicks(20));
    });

    test('ripple delete closes the gap, plain delete leaves it', () {
      final id = add(length: 100);
      add(length: 50);
      run('clip_delete', {'timelineId': timeline, 'clipId': id});
      expect(spans(), [(100, 150)]);
      editor.undo();
      run('clip_delete', {
        'timelineId': timeline,
        'clipId': id,
        'ripple': true,
      });
      expect(spans(), [(0, 50)]);
    });

    test('half speed doubles the length and ripples', () {
      final id = add(length: 100);
      add(length: 50);
      final args = {'timelineId': timeline, 'clipId': id, 'percent': 50};
      expect(() => run('clip_set_speed', args), fails('overlaps'));
      run('clip_set_speed', {...args, 'ripple': true});
      expect(spans(), [(0, 200), (200, 250)]);
    });

    test('move between tracks respects the track type', () {
      final id = add(length: 100);
      run('clip_move', {
        'timelineId': timeline,
        'clipId': id,
        'startFrame': 10,
        'trackId': audio,
      });
      expect(clips(), isEmpty);
      expect(clips(1).single.start, fps.toTicks(10));
    });

    test('move can make room, close the gap and take a new track', () {
      final first = add(length: 10);
      final second = add(length: 20);
      add(length: 30);
      void move(String clip, Map<String, Object?> args) =>
          run('clip_move', {'timelineId': timeline, 'clipId': clip, ...args});
      run('transition_set', {
        'timelineId': timeline,
        'clipId': second,
        'kind': 'dissolve',
      });
      move(second, {'startFrame': 5, 'newTrack': true, 'ripple': true});
      expect(spans(), [(0, 10), (10, 40)]);
      expect(clips(2).single.id, second);
      expect(clips(2).single.start, fps.toTicks(5));
      expect(clips(2).single.transition, isNull);
      final main = editor.project.timelineById(timeline).tracks.first.id;
      final back = {'startFrame': 10, 'trackId': main};
      expect(() => move(second, back), fails('overlaps'));
      move(second, {...back, 'insert': true});
      expect(spans(), [(0, 10), (10, 30), (30, 60)]);
      expect(clips(2), isEmpty);
      expect(
        () => move(first, {...back, 'newTrack': true}),
        fails('track or ask'),
      );
    });

    test('an area has a shape, colours and keyframes of its own', () {
      final id = add(length: 100);
      EditResult edit(String name, [Map<String, Object?> args = const {}]) =>
          run(name, {'timelineId': timeline, 'clipId': id, ...args});
      Area area() => clips().first.areas.single;
      expect(() => edit('area_set'), fails('needs a shape'));
      edit('grade_set', {'exposure': 1.0});
      edit('clip_set', {'maskX': 0.4, 'fxShake': 0.5, 'fxBlur': 0.3});
      final part = edit('area_set', {
        'shape': 'circle',
        'maskWidth': 0.3,
      }).createdIds.single;
      edit('grade_set', {'areaId': part, 'saturation': -1.0});
      edit('area_set', {'areaId': part, 'inverted': true, 'fxPixels': 0.5});
      expect(area().mask.shape, MaskShape.circle);
      expect(area().mask.inverted, isTrue);
      expect(area().grade[GradeProp.saturation], -1);
      expect(area().props.keys, {
        ClipProp.maskWidth,
        ClipProp.maskFeather,
        ClipProp.fxPixels,
      });
      // Nothing of the clip itself changed.
      expect(clips().single.mask, isNull);
      expect(clips().single.grade[GradeProp.exposure], 1);
      expect(clips().single.grade[GradeProp.saturation], 0);
      expect(clips().single.prop(ClipProp.maskX).fixed, 0.4);
      expect(clips().single.prop(ClipProp.fxBlur).fixed, 0.3);

      void key(int at, double value) => edit('keyframe_set', {
        'areaId': part,
        'property': 'maskX',
        'atFrame': at,
        'value': value,
      });
      key(0, -0.2);
      key(50, 0.2);
      expect(area().props[ClipProp.maskX]!.keys, hasLength(2));
      expect(
        () => edit('keyframe_set', {
          'areaId': part,
          'property': 'scale',
          'atFrame': 0,
          'value': 2.0,
        }),
        fails('no scale'),
      );
      final kept = Project.fromJson(
        jsonDecode(jsonEncode(editor.project.toJson())) as Map<String, Object?>,
      );
      expect(kept.toJson(), editor.project.toJson());

      // The moment that is held keeps the place it had.
      edit('clip_freeze', {'atFrame': 25, 'durationFrames': 10});
      final still = clips()[1].areas.single;
      expect(still.props[ClipProp.maskX]!.fixed, closeTo(0, 0.01));
      editor.undo();
      edit('clip_reverse', {'reversed': true});
      expect(
        clips().single
            .lookingLike(area())
            .valueAt(ClipProp.maskX, clips().single.start),
        closeTo(0.2, 0.01),
      );
      edit('area_delete', {'areaId': part});
      expect(clips().single.areas, isEmpty);
      expect(() => edit('grade_reset', {'areaId': part}), fails('No area'));
    });

    group('findings', () {
      late String clip, object, depth;
      String found(String kind, [String? of]) => run('finding_add', {
        'kind': kind,
        'mediaId': of ?? media,
        'path': '/found.$kind',
        'name': kind,
        'fromTicks': 0,
        'toTicks': 4 * ticksPerSecond,
      }).createdIds.single;
      Map<String, Object?> on(Map<String, Object?> args) => {
        'timelineId': timeline,
        'clipId': clip,
        ...args,
      };

      setUp(() {
        clip = add(length: 60, sourceIn: 30);
        object = found('object');
        depth = found('depth');
      });

      test('an object can be an area or a mask', () {
        run('area_set', on({'shape': 'object', 'objectId': object}));
        run('mask_set', on({'shape': 'object', 'objectId': object}));
        // Turning it around does not lose which one it is.
        run('mask_set', on({'shape': 'object', 'inverted': true}));
        final c = clips().single;
        expect(c.areas.single.mask.objectId, object);
        expect(c.mask!.objectId, object);
        expect(c.mask!.inverted, isTrue);
        final again = Project.fromJson(
          (jsonDecode(jsonEncode(editor.project.toJson())) as Map).cast(),
        );
        expect(again.toJson(), editor.project.toJson());
        expect(again.findings.first.covers(c, again.media.first), isTrue);

        Matcher fails(String why) => throwsA(
          isA<EditException>().having(
            (e) => e.message,
            'message',
            contains(why),
          ),
        );
        expect(
          () => run('mask_set', on({'shape': 'object', 'objectId': depth})),
          fails('No object'),
        );
        expect(
          () => run('mask_set', on({'shape': 'circle', 'objectId': object})),
          fails('Only the shape "object"'),
        );
        expect(
          () => run('clip_only_people', on({'on': true})),
          fails('not both'),
        );
        run('mask_set', on({'shape': 'circle'}));
        expect(clips().single.mask!.objectId, isNull);
      });

      test('hair, skin and clothes can be areas', () {
        final hair = found('body');
        run('area_set', on({'shape': 'object', 'objectId': hair}));
        expect(clips().single.areas.single.mask.objectId, hair);
      });

      test('people can be cut out with exact edges', () {
        final edges = found('people');
        run('clip_only_people', on({'on': true, 'peopleId': edges}));
        expect(clips().single.peopleId, edges);
        final c = clips().single;
        expect(
          Clip.fromJson((jsonDecode(jsonEncode(c.toJson())) as Map).cast())
              .peopleId,
          edges,
        );
        // The quick way again.
        run('clip_only_people', on({'on': true}));
        expect(clips().single.onlyPeople, isTrue);
        expect(clips().single.peopleId, isNull);
        expect(
          () => run('clip_only_people', on({'on': true, 'peopleId': object})),
          throwsA(isA<EditException>()),
        );
        expect(
          () => run('area_set', on({'shape': 'object', 'objectId': edges})),
          throwsA(isA<EditException>()),
        );
      });

      test('a shaky clip can be held still', () {
        final camera = found('camera');
        run('clip_steady', on({'cameraId': camera}));
        expect(clips().single.steady!.strength, 0.5);
        run('clip_steady', on({'strength': 1, 'still': true}));
        final c = clips().single;
        final again = Clip.fromJson(
          (jsonDecode(jsonEncode(c.toJson())) as Map).cast(),
        );
        for (final s in [c.steady!, again.steady!]) {
          expect((s.cameraId, s.strength, s.still), (camera, 1, true));
        }
        for (final wrong in [
          {'strength': 2},
          {'cameraId': object},
        ]) {
          expect(
            () => run('clip_steady', on(wrong)),
            throwsA(isA<EditException>()),
          );
        }
        // An improved file moves the same way.
        final better = run('media_add', {
          'kind': 'video',
          'path': '/better.mp4',
          'name': 'Better',
          'durationTicks': 2 * ticksPerSecond,
          'width': 100,
          'height': 100,
        }).createdIds.single;
        run(
          'clip_use_media',
          on({'mediaId': better, 'offsetTicks': clips().single.sourceIn}),
        );
        final moved = clips().single.steady!;
        expect(moved.cameraId, isNot(camera));
        expect(moved.still, isTrue);
        run('clip_steady', on({'off': true}));
        expect(clips().single.steady, isNull);
        expect(
          () => run('clip_steady', on({'strength': 1})),
          throwsA(isA<EditException>()),
        );
      });

      test('a path replaces the keyframes between its ends', () {
        void path(List<List<num>> points, [Map<String, Object?>? more]) => run(
          'keyframe_path',
          on({'property': 'x', 'points': points, ...?more}),
        );
        for (final f in [0, 10, 40]) {
          run(
            'keyframe_set',
            on({'property': 'x', 'atFrame': f, 'value': f / 100}),
          );
        }
        path([
          [5, 0.5],
          [20, 1],
        ]);
        final c = clips().single;
        expect(
          [for (final k in c.prop(ClipProp.x).keys) k.value],
          [0, 0.5, 1, 0.4],
        );
        expect(c.valueAt(ClipProp.x, fps.toTicks(20)), 1);
        // What stays the same is one value.
        path([
          [0, 2],
          [40, 2],
        ]);
        expect(clips().single.prop(ClipProp.x).moves, isFalse);
        expect(clips().single.valueAt(ClipProp.x, 0), 2);
        final area = run('area_set', on({'shape': 'circle'})).createdIds.single;
        path(
          [
            [0, 0.1],
            [9, 0.2],
          ],
          {'areaId': area, 'property': 'maskX'},
        );
        expect(
          clips().single.areas.single.props[ClipProp.maskX]!.keys,
          hasLength(2),
        );
        for (final wrong in [
          <List<num>>[],
          [
            [900, 1],
          ],
          [
            [1, 99],
          ],
        ]) {
          expect(() => path(wrong), throwsA(isA<EditException>()));
        }
      });

      test('a sound is split into parts that play in its place', () {
        String part(String name) => run('media_add', {
          'kind': 'audio',
          'path': '/$name.m4a',
          'name': name,
          'durationTicks': 2 * ticksPerSecond,
          'hasAudio': true,
        }).createdIds.single;
        final parts = [part('speech'), part('music'), part('rest')];
        final before = clips().single;
        run('clip_set', on({'volume': 0.5}));
        void split() => run(
          'clip_split_audio',
          on({
            'speechId': parts[0],
            'musicId': parts[1],
            'effectsId': parts[2],
            'offsetTicks': before.sourceIn,
          }),
        );
        split();
        // The picture stays, without its sound.
        expect(clips().single.mediaId, media);
        expect(clips().single.valueAt(ClipProp.volume, 0), 0);
        final sounds = [
          for (final t in editor.project.timelineById(timeline).tracks)
            if (t.kind == TrackKind.audio) ...t.clips,
        ];
        expect(sounds.map((c) => c.mediaId).toSet(), parts.toSet());
        for (final c in sounds) {
          expect((c.start, c.end), (before.start, before.end));
          expect(c.sourceIn, 0);
          expect(c.valueAt(ClipProp.volume, 0), 0.5);
        }

        // A clip that is only sound can be cleaned.
        final voice = sounds.firstWhere((c) => c.mediaId == parts[0]);
        run('clip_use_media', {
          'timelineId': timeline,
          'clipId': voice.id,
          'mediaId': parts[1],
          'offsetTicks': 0,
        });
        editor.undo();
        editor.undo();
        expect(clips().single.mediaId, media);
        expect(clips().single.valueAt(ClipProp.volume, 0), 0.5);
      });

      test('an improved file keeps everything in its place', () {
        run('area_set', on({'shape': 'object', 'objectId': object}));
        run('clip_set_depth', on({'depthId': depth}));
        run(
          'keyframe_set',
          on({'property': 'focusBlur', 'atFrame': 10, 'value': 1}),
        );
        final better = run('media_add', {
          'kind': 'video',
          'path': '/better.mp4',
          'name': 'Better',
          'durationTicks': 2 * ticksPerSecond,
          'width': 100,
          'height': 100,
        }).createdIds.single;
        final before = clips().single;
        run(
          'clip_use_media',
          on({'mediaId': better, 'offsetTicks': before.sourceIn}),
        );
        final c = clips().single;
        expect((c.start, c.duration), (before.start, before.duration));
        expect((c.mediaId, c.sourceIn), (better, 0));
        final at = fps.toTicks(10);
        expect(c.ticksAt(c.prop(ClipProp.focusBlur).keys.single.at), at);
        final copy = editor.project.findings.firstWhere(
          (f) => f.id == c.depthId,
        );
        expect(copy.mediaId, better);
        expect(copy.offset, before.sourceIn);
        expect(c.areas.single.mask.objectId, isNot(object));

        // Backwards the clock starts at the other end.
        editor.undo();
        run('clip_reverse', on({'reversed': true}));
        final back = clips().single;
        final old = editor.project.mediaById(media);
        run(
          'clip_use_media',
          on({'mediaId': better, 'offsetTicks': before.sourceIn}),
        );
        expect(
          clips().single.mediaAt(at, editor.project.mediaById(better)),
          back.mediaAt(at, old) - before.sourceIn,
        );
      });
    });

    test('only pictures have areas', () {
      add(length: 100);
      final layer = run('adjustment_add', {
        'timelineId': timeline,
        'startFrame': 0,
      }).createdIds.last;
      expect(
        () => run('area_set', {
          'timelineId': timeline,
          'clipId': clips(2).single.id,
          'shape': 'circle',
        }),
        fails('colour layer'),
        reason: layer,
      );
      expect(
        () => run('mask_set', {
          'timelineId': timeline,
          'clipId': clips().single.id,
          'shape': 'people',
        }),
        fails('invalid "shape"'),
      );
    });

    test('tracks change places above the main track', () {
      List<String> ids() => [
        for (final t in editor.project.timelineById(timeline).tracks) t.id,
      ];
      String track(String kind) => run('track_add', {
        'timelineId': timeline,
        'kind': kind,
      }).createdIds.single;
      final [main, sound] = ids();
      final low = track('video');
      final other = track('audio');
      final high = track('video');
      void move(String id, int index) => run('track_move', {
        'timelineId': timeline,
        'trackId': id,
        'index': index,
      });
      move(high, 1);
      expect(ids(), [main, sound, high, other, low]);
      move(high, 9);
      move(other, 0);
      expect(ids(), [main, other, low, sound, high]);
      expect(() => move(high, 0), fails('main track'));
      expect(() => move(main, 1), fails('main track'));
    });

    test('reorder closes gaps and keeps lengths', () {
      add(length: 10);
      add(length: 20);
      final last = add(start: 50, length: 30);
      run('clip_reorder', {'timelineId': timeline, 'clipId': last, 'index': 0});
      expect(spans(), [(0, 30), (30, 40), (40, 60)]);
      expect(clips().first.id, last);
    });

    test('duplicate goes right after the original', () {
      final id = add(length: 10, sourceIn: 5);
      add(length: 20);
      run('clip_duplicate', {'timelineId': timeline, 'clipId': id});
      expect(spans(), [(0, 10), (10, 20), (20, 40)]);
      expect(clips()[1].sourceIn, clips()[0].sourceIn);
      expect(clips().map((c) => c.id).toSet(), hasLength(3));
    });

    test('copy keeps every setting and can make room', () {
      final id = add(length: 10, sourceIn: 5);
      add(length: 20);
      run('clip_set', {'timelineId': timeline, 'clipId': id, 'volume': 0.5});
      final track = editor.project.timelineById(timeline).tracks.first.id;
      final args = {
        'timelineId': timeline,
        'clipId': id,
        'toTrackId': track,
        'startFrame': 10,
      };
      expect(() => run('clip_copy', args), throwsA(isA<EditException>()));
      run('clip_copy', {...args, 'insert': true});
      expect(spans(), [(0, 10), (10, 20), (20, 40)]);
      expect(clips()[1].prop(ClipProp.volume).fixed, 0.5);
      expect(clips()[1].sourceIn, clips()[0].sourceIn);
    });

    test('copy to a timeline with another rate lands on its frames', () {
      final id = add(length: 10);
      final other = run('timeline_create', {
        'name': 'Film',
        'width': 1920,
        'height': 1080,
        'frameRate': '24000/1001',
      }).createdIds;
      run('clip_copy', {
        'timelineId': timeline,
        'clipId': id,
        'toTimelineId': other[0],
        'toTrackId': other[1],
        'startFrame': 3,
      });
      final film = editor.project.timelineById(other[0]);
      final copy = film.tracks.first.clips.single;
      expect(copy.start, film.frameRate.toTicks(3));
      expect(copy.duration % film.frameRate.ticksPerFrame, 0);
      expect(spans(), [(0, 10)]);
    });

    group('linked clips on other tracks', () {
      late List<String> main;
      List<(int, int)> sounds() => [
        for (final c in clips(1))
          (fps.floorFrame(c.start), fps.floorFrame(c.end)),
      ];
      void sound(int start, int length) => run('clip_add', {
        'timelineId': timeline,
        'trackId': audio,
        'mediaId': media,
        'startFrame': start,
        'durationFrames': length,
      });
      void edit(String name, [Map<String, Object?> args = const {}]) =>
          run(name, {'timelineId': timeline, 'linked': true, ...args});

      setUp(() {
        main = [
          for (final n in [30, 60, 90]) add(length: n),
        ];
        sound(10, 5); // Over the first clip.
        sound(100, 5); // 10 frames into the third.
      });

      test('follow a trim, also of the start', () {
        edit('clip_trim', {'clipId': main[0], 'endFrame': 20, 'ripple': true});
        expect(sounds(), [(10, 15), (90, 95)]);
        edit('clip_trim', {'clipId': main[0], 'startFrame': 4, 'ripple': true});
        expect(sounds(), [(6, 11), (86, 91)]);
      });

      test('follow a reorder', () {
        edit('clip_reorder', {'clipId': main[2], 'index': 0});
        expect(sounds(), [(10, 15), (100, 105)]);
        expect(spans(), [(0, 90), (90, 120), (120, 180)]);
      });

      test('follow a clip that leaves or joins the main track', () {
        edit('clip_move', {
          'clipId': main[0],
          'startFrame': 0,
          'newTrack': true,
          'ripple': true,
        });
        expect(spans(), [(0, 60), (60, 150)]);
        expect(sounds(), [(0, 5), (70, 75)]);
        editor.undo();
        edit('clip_move', {
          'clipId': main[0],
          'startFrame': 200,
          'newTrack': true,
          'ripple': true,
        });
        // It was over the end, and still is.
        expect(clips(2).single.start, fps.toTicks(170));
      });

      test('stay when the main track becomes empty', () {
        for (final id in main) {
          edit('clip_delete', {'clipId': id, 'ripple': true});
        }
        expect(spans(), isEmpty);
        expect(sounds(), hasLength(2));
      });

      test('follow a speed change', () {
        edit('clip_set_speed', {
          'clipId': main[2],
          'percent': 200,
          'ripple': true,
        });
        expect(sounds(), [(10, 15), (95, 100)]);
      });

      test('never overlap after a delete', () {
        sound(31, 40);
        sound(80, 10);
        edit('clip_delete', {'clipId': main[1], 'ripple': true});
        expect(sounds(), [(10, 15), (30, 70), (70, 80), (80, 85)]);
      });

      test('stay with their moment when parts are cut out', () {
        sound(60, 5); // 30 frames into the second clip.
        sound(80, 5);
        edit('clip_cut_out', {
          'clipId': main[1],
          'parts': [
            [40, 55],
            [75, 83],
          ],
          'ripple': true,
        });
        expect(spans(), [(0, 30), (30, 40), (40, 60), (60, 67), (67, 157)]);
        // The one over a removed part goes to what comes next.
        expect(sounds(), [(10, 15), (45, 50), (60, 65), (77, 82)]);
      });

      test('stay when the track is locked or the edit is not linked', () {
        run('clip_delete', {
          'timelineId': timeline,
          'clipId': main[1],
          'ripple': true,
        });
        expect(sounds().last, (100, 105));
        editor.undo();
        run('track_set', {
          'timelineId': timeline,
          'trackId': audio,
          'locked': true,
        });
        edit('clip_delete', {'clipId': main[1], 'ripple': true});
        expect(sounds().last, (100, 105));
      });
    });

    test('cutting out parts keeps the rest of the footage', () {
      final id = add(length: 100, sourceIn: 20);
      add(length: 10);
      void cut(List<List<int>> parts, {bool ripple = true}) =>
          run('clip_cut_out', {
            'timelineId': timeline,
            'clipId': id,
            'parts': parts,
            'ripple': ripple,
          });
      List<int> sources() => [
        for (final c in clips()) fps.floorFrame(c.sourceIn),
      ];
      // Unordered, overlapping and past both ends.
      cut([
        [50, 60],
        [90, 300],
        [-5, 10],
        [55, 70],
      ]);
      expect(spans(), [(0, 40), (40, 60), (60, 70)]);
      expect(sources(), [30, 90, 0]);
      expect(clips().first.id, id);
      editor.undo();
      cut([
        [50, 60],
      ], ripple: false);
      expect(spans(), [(0, 50), (60, 100), (100, 110)]);
      expect(
        () => cut([
          [0, 60],
          [50, 100],
        ]),
        fails('Nothing would be left'),
      );
    });

    test('beats follow offset, speed and direction', () {
      run('media_set_beats', {
        'mediaId': media,
        'seconds': [3, 1, 2, 99, -1],
      });
      final id = add(sourceIn: 15, length: 75);
      List<int> beats() => [
        for (final b in clips().first.beats(editor.project.mediaById(media)))
          fps.nearestFrame(b),
      ];
      expect(beats(), [15, 45]);
      run('clip_set_speed', {
        'timelineId': timeline,
        'clipId': id,
        'percent': 50,
      });
      expect(beats(), [30, 90]);
      run('clip_reverse', {
        'timelineId': timeline,
        'clipId': id,
        'reversed': true,
      });
      // Now it begins with the end of its footage, which is on a beat.
      expect(beats(), [0, 60, 120]);
      final saved = Project.fromJson(
        (jsonDecode(jsonEncode(editor.project.toJson())) as Map).cast(),
      );
      expect(saved.media.single.beats, hasLength(3));
    });

    test('extracted sound takes the sound settings with it', () {
      final id = add();
      void set(Map<String, Object?> values) =>
          run('clip_set', {'timelineId': timeline, 'clipId': id, ...values});
      set({'volume': 0.5, 'sndEcho': 0.4, 'fxBlur': 0.3, 'scale': 2});
      set({'pitchFollowsSpeed': true});
      run('clip_extract_audio', {'timelineId': timeline, 'clipId': id});
      final sound = clips(1).single;
      expect(sound.props.keys, {ClipProp.volume, ClipProp.sndEcho});
      expect(sound.pitchFollowsSpeed, isTrue);
      final picture = clips().single;
      expect(picture.props.keys, {
        ClipProp.fxBlur,
        ClipProp.scale,
        ClipProp.volume,
      });
      expect(picture.prop(ClipProp.volume).fixed, 0);
      expect(
        Clip.fromJson((jsonDecode(jsonEncode(sound.toJson())) as Map).cast())
            .toJson(),
        sound.toJson(),
      );
    });

    test('locked tracks reject edits', () {
      final id = add();
      run('track_set', {
        'timelineId': timeline,
        'trackId': video,
        'locked': true,
      });
      expect(
        () => run('clip_delete', {'timelineId': timeline, 'clipId': id}),
        fails('locked'),
      );
    });
  });

  group('timelines', () {
    test('a clone is independent and shares media', () {
      final id = add(length: 100);
      final cloneId = run('timeline_clone', {
        'timelineId': timeline,
      }).createdIds.first;
      run('clip_delete', {'timelineId': timeline, 'clipId': id});
      final clone = editor.project.timelineById(cloneId);
      expect(clone.name, 'Main copy');
      expect(clone.tracks.first.clips.single.mediaId, media);
      expect(clips(), isEmpty);
      expect(editor.project.media, hasLength(1));
    });

    test('the last timeline cannot be deleted', () {
      expect(
        () => run('timeline_delete', {'timelineId': timeline}),
        fails('at least one timeline'),
      );
    });

    test('changing frame rate keeps clips joined and in range', () {
      add(length: 101);
      add();
      run('timeline_set_format', {
        'timelineId': timeline,
        'frameRate': '24000/1001',
      });
      const rate = FrameRate(24000, 1001);
      final [a, b] = clips();
      expect(a.end, b.start);
      for (final c in [a, b]) {
        expect(c.start % rate.ticksPerFrame, 0);
        expect(c.duration % rate.ticksPerFrame, 0);
      }
    });

    test('media in use cannot be removed', () {
      add();
      expect(
        () => run('media_remove', {'mediaId': media}),
        fails('is used in'),
      );
    });
  });

  group('editor', () {
    test('a failing batch changes nothing', () {
      final before = editor.project;
      final revision = editor.revision;
      expect(
        () => editor.apply([
          const CommandCall('project_rename', {'name': 'Changed'}),
          const CommandCall('timeline_delete', {'timelineId': 'missing'}),
        ]),
        fails('No timeline'),
      );
      expect(editor.project, same(before));
      expect(editor.revision, revision);
    });

    test('undo and redo restore exact states', () {
      add();
      final after = editor.project;
      editor.undo();
      expect(clips(), isEmpty);
      editor.redo();
      expect(editor.project, same(after));
      editor.undo();
      run('project_rename', {'name': 'New branch'});
      expect(editor.canRedo, isFalse);
    });

    test('an outdated edit is rejected', () {
      final old = editor.revision;
      add();
      expect(
        () => editor.apply([
          const CommandCall('project_rename', {'name': 'AI'}),
        ], expectedRevision: old),
        fails('project changed'),
      );
    });

    test('a retried request is applied once', () {
      EditResult send() => editor.apply([
        CommandCall('clip_add', {
          'timelineId': timeline,
          'trackId': video,
          'mediaId': media,
          'durationFrames': 10,
        }),
      ], requestId: 'r1');
      final first = send();
      expect(send(), same(first));
      expect(clips(), hasLength(1));
    });

    test('one undo reverts an AI turn but not a user edit made during it', () {
      void rename(String name, [String? group]) => editor.apply([
        CommandCall('project_rename', {'name': name}),
      ], group: group);
      rename('ai 1', 'turn');
      rename('ai 2', 'turn');
      editor.undo();
      expect(editor.project.name, 'Test');

      rename('ai 1', 'turn');
      rename('user');
      rename('ai 2', 'turn');
      editor.undo();
      expect(editor.project.name, 'user');
    });

    test('arguments are checked', () {
      expect(() => run('nope', {}), fails('Unknown command'));
      expect(() => run('project_rename', {}), fails('missing "name"'));
      expect(() => run('project_rename', {'name': 1}), fails('invalid "name"'));
      expect(() => run('project_rename', {'name': ' '}), fails('empty'));
      expect(
        () => run('project_rename', {'name': 'x', 'y': 1}),
        fails('unknown argument'),
      );
      expect(
        () => run('track_add', {'timelineId': timeline, 'kind': 'smell'}),
        fails('invalid "kind"'),
      );
    });
  });

  test('a project survives saving and loading', () {
    add(length: 100);
    run('timeline_clone', {'timelineId': timeline});
    final text = jsonEncode(editor.project.toJson());
    final loaded = Project.fromJson(
      (jsonDecode(text) as Map).cast<String, Object?>(),
    );
    expect(jsonEncode(loaded.toJson()), text);
  });

  test('tool schemas are valid JSON with known required fields', () {
    for (final spec in commandSpecs.values) {
      final schema = jsonDecode(jsonEncode(spec.jsonSchema)) as Map;
      expect(spec.description, isNotEmpty);
      expect(
        (schema['properties'] as Map).keys,
        containsAll(schema['required'] as List),
      );
    }
  });

  test('undo history survives saving, but only for the same project', () {
    add(length: 10);
    add(length: 20);
    editor.undo();
    final saved = jsonDecode(jsonEncode(editor.historyToJson())) as Map;
    final history = saved.cast<String, Object?>();

    final reopened = Editor(editor.project);
    expect(reopened.restoreHistory(history), isTrue);
    expect(reopened.redo(), isTrue);
    expect(reopened.project.timelines.first.tracks.first.clips, hasLength(2));
    reopened.undo();
    reopened.undo();
    expect(reopened.project.timelines.first.tracks.first.clips, isEmpty);

    add(length: 5);
    final changed = Editor(editor.project);
    expect(changed.restoreHistory(history), isFalse);
    expect(changed.canUndo, isFalse);
  });

  group('properties and keyframes', () {
    late String id;
    void set(String property, int frame, double value, [String? easing]) =>
        run('keyframe_set', {
          'timelineId': timeline,
          'clipId': id,
          'property': property,
          'atFrame': frame,
          'value': value,
          'easing': ?easing,
        });
    double at(ClipProp p, int frame) {
      final ticks = fps.toTicks(frame);
      final clip = clips().lastWhere((c) => c.start <= ticks);
      return clip.valueAt(p, ticks);
    }

    setUp(() {
      id = add(length: 100, sourceIn: 20);
      set('x', 20, 0);
      set('x', 60, 1);
    });

    test('move between keyframes and hold outside them', () {
      expect(
        [
          for (final f in [0, 20, 40, 60, 90]) at(ClipProp.x, f),
        ],
        [0, 0, 0.5, 1, 1],
      );
      set('x', 20, 0, 'hold');
      expect(at(ClipProp.x, 59), 0);
      expect(clips().single.prop(ClipProp.x).keys, hasLength(2));
    });

    test('stay on the footage through split, trim, speed and saving', () {
      run('clip_split', {'timelineId': timeline, 'clipId': id, 'atFrame': 40});
      expect(at(ClipProp.x, 39), closeTo(19 / 40, 1e-9));
      expect(at(ClipProp.x, 50), 0.75);
      run('clip_trim', {
        'timelineId': timeline,
        'clipId': id,
        'startFrame': 10,
        'ripple': true,
      });
      expect(at(ClipProp.x, 20), 0.25);
      expect(at(ClipProp.x, 40), 0.75);
      run('clip_set_speed', {
        'timelineId': timeline,
        'clipId': clips().last.id,
        'percent': 200,
        'ripple': true,
      });
      expect(at(ClipProp.x, 35), 0.75);
      final json = jsonDecode(jsonEncode(editor.project.toJson())) as Map;
      final saved = Project.fromJson(json.cast<String, Object?>());
      expect(saved.toJson(), editor.project.toJson());
    });

    test('images keep keyframes when extended to the left', () {
      final image = run('media_add', {
        'kind': 'image',
        'path': '/i',
        'name': 'i',
      }).createdIds.single;
      id = run('clip_add', {
        'timelineId': timeline,
        'trackId': video,
        'mediaId': image,
        'startFrame': 200,
        'durationFrames': 50,
      }).createdIds.single;
      set('opacity', 220, 0.5);
      set('opacity', 230, 1);
      run('clip_trim', {
        'timelineId': timeline,
        'clipId': id,
        'startFrame': 150,
      });
      expect(at(ClipProp.opacity, 225), 0.75);
    });

    test('deleting the last keyframe leaves its value', () {
      for (final frame in [20, 60]) {
        run('keyframe_delete', {
          'timelineId': timeline,
          'clipId': id,
          'property': 'x',
          'atFrame': frame,
        });
      }
      expect(clips().single.prop(ClipProp.x).fixed, 1);
      expect(clips().single.prop(ClipProp.x).moves, isFalse);
    });

    test('impossible values are refused', () {
      void clipSet(Map<String, Object?> args) =>
          run('clip_set', {'timelineId': timeline, 'clipId': id, ...args});
      expect(() => clipSet({'opacity': 1.5}), fails('opacity'));
      expect(
        () => clipSet({'cropLeft': 0.6, 'cropRight': 0.5}),
        fails('cropped'),
      );
      expect(() => set('x', 500, 0), fails('outside'));
      clipSet({'x': 0});
      expect(clips().single.props, isEmpty);
    });

    test('a split keeps each sound fade on its own side', () {
      run('clip_set', {
        'timelineId': timeline,
        'clipId': id,
        'fadeInFrames': 5,
        'fadeOutFrames': 6,
      });
      run('clip_split', {'timelineId': timeline, 'clipId': id, 'atFrame': 40});
      expect(clips().map((c) => (c.fadeIn, c.fadeOut)), [
        (fps.toTicks(5), 0),
        (0, fps.toTicks(6)),
      ]);
    });

    test('projects from before keyframes keep their volume', () {
      final json = clips().single.toJson()
        ..remove('props')
        ..['volume'] = 0.25;
      expect(Clip.fromJson(json).prop(ClipProp.volume).fixed, 0.25);
    });
  });

  test('transitions need touching clips and shrink to fit them', () {
    final first = add(length: 10);
    final second = add(length: 40);
    void set(String clip, String kind, [int? frames]) => run('transition_set', {
      'timelineId': timeline,
      'clipId': clip,
      'kind': kind,
      'durationFrames': ?frames,
    });
    Track track() => editor.project.timelineById(timeline).tracks.first;
    expect(() => set(first, 'dissolve'), fails('right before'));
    set(second, 'dissolve', 30);
    expect(track().transitionHalf(1), fps.toTicks(5));
    expect(spans(), [(0, 10), (10, 50)]);
    // It belongs to the cut, so the second half of a split has none.
    run('clip_split', {
      'timelineId': timeline,
      'clipId': second,
      'atFrame': 30,
    });
    expect(clips().map((c) => c.transition != null), [false, true, false]);
    run('clip_delete', {'timelineId': timeline, 'clipId': first});
    expect(track().transitionHalf(0), 0);
    set(second, 'none');
    expect(clips().first.transition, isNull);
  });

  test('a clip appears and leaves on its own', () {
    final first = add(length: 40);
    void set(String clip, Map<String, Object?> args) => run('clip_set_edges', {
      'timelineId': timeline,
      'clipId': clip,
      ...args,
    });
    Track track() => editor.project.timelineById(timeline).tracks.first;
    expect(() => set(first, {'introFrames': 5}), fails('no intro yet'));
    expect(() => set(first, {'intro': 'black'}), fails('intro'));
    set(first, {'intro': 'slide', 'outro': 'dissolve', 'outroFrames': 60});
    expect(clips().first.intro!.duration, fps.toTicks(15));
    // Both share the clip if it is too short for them.
    final edges = track().edgesOf(0);
    expect(edges.intro + edges.outro, closeTo(fps.toTicks(40), 2));
    expect(edges.outro, closeTo(edges.intro * 4, 4));
    set(first, {'outroFrames': 10});
    expect(track().edgesOf(0).outro, fps.toTicks(10));
    final json = clips().first.toJson();
    expect(Clip.fromJson(json).toJson(), json);

    // The parts of a split do not appear and leave in the middle.
    run('clip_split', {'timelineId': timeline, 'clipId': first, 'atFrame': 20});
    expect(clips().map((c) => (c.intro != null, c.outro != null)), [
      (true, false),
      (false, true),
    ]);
    // A transition replaces them.
    set(first, {'outro': 'wipe', 'outroFrames': 5});
    expect(track().edgesOf(0).outro, fps.toTicks(5));
    run('transition_set', {
      'timelineId': timeline,
      'clipId': clips().last.id,
      'kind': 'dissolve',
    });
    expect(track().edgesOf(0).outro, 0);
    expect(track().edgesOf(0).intro, fps.toTicks(15));
    set(first, {'intro': 'none', 'outro': 'none'});
    expect(clips().first.intro ?? clips().first.outro, isNull);
  });

  group('retiming', () {
    late String id;
    void edit(String name, [Map<String, Object?> args = const {}]) =>
        run(name, {'timelineId': timeline, 'clipId': id, ...args});
    MediaItem item() => editor.project.mediaById(media);
    double shown(int frame) {
      final ticks = fps.toTicks(frame);
      final clip = clips().lastWhere((c) => c.start <= ticks);
      return clip.mediaAt(ticks, item()) / fps.ticksPerFrame;
    }

    test('curve formulas agree with adding up small steps', () {
      const curve = [
        SpeedPoint(1000, 1),
        SpeedPoint(3000, 4),
        SpeedPoint(4000, 0.5),
      ];
      var time = 0.0;
      for (var at = 0.0; at < 5000; at += 0.1) {
        time += 0.1 / speedAt(curve, at + 0.05);
      }
      expect(playTime(curve, 0, 5000), closeTo(time, 0.01));
      for (final (from, to) in [(0, 5000), (1500, 3500), (4500, 200)]) {
        final t = playTime(curve, from, to);
        expect(advance(curve, from, t), closeTo(to, 1e-6));
      }
    });

    test('a speed curve keeps the footage, also when split', () {
      id = add(length: 120, sourceIn: 30);
      final before = clips().single;
      edit('clip_set_speed_curve', {
        'points': [
          [0, 100],
          [50, 400],
          [100, 100],
        ],
        'ripple': true,
      });
      final curved = clips().single;
      expect(curved.duration, lessThan(before.duration * 0.6));
      const frame = 5 * ticksPerSecond ~/ 30;
      expect(curved.sourceOut, closeTo(before.sourceOut, frame));
      expect(curved.sourceOut, lessThanOrEqualTo(before.sourceOut));

      final at20 = shown(20);
      final at40 = shown(40);
      edit('clip_split', {'atFrame': 30});
      expect(shown(20), closeTo(at20, 1e-4));
      expect(shown(40), closeTo(at40, 1e-4));
      edit('clip_trim', {'startFrame': 10, 'ripple': true});
      expect(shown(10), closeTo(at20, 1e-4));
      edit('clip_set_speed', {'percent': 100, 'ripple': true});
      expect(clips().first.speedCurve, isEmpty);
    });

    test(
      'reverse mirrors the footage and its keyframes, and undoes itself',
      () {
        id = add(length: 100, sourceIn: 50);
        run('keyframe_set', {
          'timelineId': timeline,
          'clipId': id,
          'property': 'x',
          'atFrame': 10,
          'value': 1,
          'easing': 'easeIn',
        });
        run('keyframe_set', {
          'timelineId': timeline,
          'clipId': id,
          'property': 'x',
          'atFrame': 30,
          'value': 0,
        });
        final before = clips().single;
        edit('clip_reverse', {'reversed': true});
        expect(shown(0), 150);
        expect(shown(100), 50);
        double x(Clip c, int frame) =>
            c.valueAt(ClipProp.x, fps.toTicks(frame));
        expect(x(clips().single, 85), closeTo(x(before, 15), 1e-9));

        edit('clip_split', {'atFrame': 40});
        expect(shown(39), 111);
        expect(shown(40), 110);
        editor.undo();
        edit('clip_reverse', {'reversed': false});
        expect(clips().single.sourceIn, before.sourceIn);
        expect(x(clips().single, 15), closeTo(x(before, 15), 1e-9));
      },
    );

    test('freeze holds a frame, shifts the rest and can be any length', () {
      id = add(length: 100);
      add(length: 20);
      edit('clip_freeze', {'atFrame': 40, 'durationFrames': 30});
      expect(spans(), [(0, 40), (40, 70), (70, 130), (130, 150)]);
      expect(
        [
          for (final f in [39, 40, 69, 70, 71]) shown(f),
        ],
        [39, 40, 40, 40, 41],
      );
      id = clips()[1].id;
      edit('clip_trim', {'endFrame': 900, 'ripple': true});
      expect(clips()[1].duration, fps.toTicks(860));
      expect(() => edit('clip_reverse', {'reversed': true}), fails('still'));
      final json = jsonDecode(jsonEncode(editor.project.toJson())) as Map;
      expect(
        Project.fromJson(json.cast<String, Object?>()).toJson(),
        editor.project.toJson(),
      );
    });
  });

  test('extracted sound goes to a free track and the video falls silent', () {
    final loud = run('media_add', {
      'kind': 'video',
      'path': '/loud',
      'name': 'loud',
      'durationTicks': fps.toTicks(300),
      'hasAudio': true,
    }).createdIds.single;
    final id = run('clip_add', {
      'timelineId': timeline,
      'trackId': editor.project.timelineById(timeline).tracks.first.id,
      'mediaId': loud,
      'durationFrames': 50,
    }).createdIds.single;
    void extract(String clip) =>
        run('clip_extract_audio', {'timelineId': timeline, 'clipId': clip});
    List<Track> audio() => [
      for (final t in editor.project.timelineById(timeline).tracks)
        if (t.kind == TrackKind.audio) t,
    ];
    final before = audio().length;
    run('clip_set', {'timelineId': timeline, 'clipId': id, 'volume': 0.5});
    extract(id);
    expect(clips().last.valueAt(ClipProp.volume, 0), 0);
    final sound = audio().expand((t) => t.clips).single;
    expect(sound.valueAt(ClipProp.volume, 0), 0.5);
    expect((sound.start, sound.end), (clips().last.start, clips().last.end));
    // The place is taken now, so a second one needs another track.
    extract(id);
    expect(audio().length, max(before, 1) + 1);
    run('clip_freeze', {'timelineId': timeline, 'clipId': id, 'atFrame': 0});
    expect(() => extract(clips().first.id), fails('no sound'));
  });

  test('roll and slide keep the rest of the timeline in place', () {
    add(length: 50);
    final middle = add(length: 50, sourceIn: 20);
    add(length: 50, sourceIn: 20);
    void edit(String name, int frames) =>
        run(name, {'timelineId': timeline, 'clipId': middle, 'frames': frames});
    List<double> sources() => [
      for (final c in clips()) c.sourceIn / fps.ticksPerFrame,
    ];
    edit('clip_roll', 10);
    expect(spans(), [(0, 60), (60, 100), (100, 150)]);
    expect(sources(), [0, 30, 20]);
    edit('clip_slide', -15);
    expect(spans(), [(0, 45), (45, 85), (85, 150)]);
    expect(sources(), [0, 30, 5]);
    // The next clip has only 5 frames of media left before its start.
    final before = editor.project;
    expect(() => edit('clip_slide', -6), throwsA(isA<EditException>()));
    expect(() => edit('clip_roll', 40), throwsA(isA<EditException>()));
    expect(editor.project, same(before));
  });

  test('markers can be changed, follow the footage and are cloned', () {
    final first = add(length: 50);
    add(length: 50);
    Timeline t() => editor.project.timelineById(timeline);
    final id = run('marker_set', {
      'timelineId': timeline,
      'atFrame': 70,
      'name': 'Drop',
    }).createdIds.single;
    run('marker_set', {'timelineId': timeline, 'atFrame': 5, 'color': 'red'});
    run('marker_set', {
      'timelineId': timeline,
      'markerId': id,
      'color': 'blue',
    });
    expect(
      [for (final m in t().markers) (m.name, m.color)],
      [('', MarkerColor.red), ('Drop', MarkerColor.blue)],
    );
    run('clip_trim', {
      'timelineId': timeline,
      'clipId': first,
      'endFrame': 20,
      'ripple': true,
      'linked': true,
    });
    expect([for (final m in t().markers) m.at / fps.ticksPerFrame], [5, 40]);
    run('timeline_clone', {'timelineId': timeline});
    expect(editor.project.timelines.last.markers, hasLength(2));
    final json = jsonDecode(jsonEncode(editor.project.toJson())) as Map;
    expect(
      Project.fromJson(json.cast<String, Object?>()).toJson(),
      editor.project.toJson(),
    );
    run('marker_delete', {'timelineId': timeline, 'markerId': id});
    expect(t().markers, hasLength(1));
  });

  test('markers of a clip stay on their moment of the footage', () {
    final id = add(length: 90);
    final marker = run('marker_set', {
      'timelineId': timeline,
      'clipId': id,
      'atFrame': 30,
      'name': 'Jump',
    }).createdIds.single;
    List<List<int>> at() => [
      for (final c in clips())
        [for (final (_, at) in c.shownMarkers) fps.nearestFrame(at)],
    ];
    void edit(String name, Map<String, Object?> args) =>
        run(name, {'timelineId': timeline, 'clipId': id, ...args});

    expect(editor.project.timelineById(timeline).markers, isEmpty);
    expect(at(), [
      [30],
    ]);
    edit('clip_trim', {'startFrame': 10, 'ripple': true});
    expect(at(), [
      [20],
    ]);
    edit('clip_set_speed', {'percent': 50});
    expect(at(), [
      [40],
    ]);
    // 160 frames long: the frame that was 40 from the start is that far from
    // the end.
    edit('clip_reverse', {'reversed': true});
    expect(at(), [
      [119],
    ]);
    edit('clip_reverse', {'reversed': false});
    expect(at(), [
      [40],
    ]);
    // Trimmed off, it comes back with its footage.
    edit('clip_trim', {'endFrame': 30});
    expect(at(), [<int>[]]);
    edit('clip_trim', {'endFrame': 160});
    edit('clip_split', {'atFrame': 40});
    expect(at(), [
      <int>[],
      [40],
    ]);
    edit('clip_duplicate', {});
    run('timeline_clone', {'timelineId': timeline});
    final json = jsonDecode(jsonEncode(editor.project.toJson())) as Map;
    expect(
      Project.fromJson(json.cast<String, Object?>()).toJson(),
      editor.project.toJson(),
    );

    final second = clips().last.id;
    run('marker_set', {
      'timelineId': timeline,
      'clipId': second,
      'markerId': marker,
      'color': 'green',
    });
    expect(clips().last.markers.single.name, 'Jump');
    expect(clips().last.markers.single.color, MarkerColor.green);
    expect(clips().first.markers.single.color, MarkerColor.yellow);
    run('marker_delete', {
      'timelineId': timeline,
      'clipId': second,
      'markerId': marker,
    });
    expect(clips().last.markers, isEmpty);
    expect(
      () => edit('marker_set', {'atFrame': 500}),
      throwsA(isA<EditException>()),
    );
    expect(
      () => edit('marker_delete', {'markerId': 'none'}),
      throwsA(isA<EditException>()),
    );
  });

  test('people can be cut out of a picture, also of a still of it', () {
    final id = add(length: 100);
    run('clip_only_people', {'timelineId': timeline, 'clipId': id, 'on': true});
    run('clip_freeze', {'timelineId': timeline, 'clipId': id, 'atFrame': 50});
    expect(clips().map((c) => c.onlyPeople), [true, true, true]);
    final json = jsonDecode(jsonEncode(editor.project.toJson())) as Map;
    expect(
      Project.fromJson(json.cast<String, Object?>()).toJson(),
      editor.project.toJson(),
    );
    run('clip_extract_audio', {
      'timelineId': timeline,
      'clipId': clips().first.id,
    });
    final words = editor
        .apply([
          CommandCall('text_add', {
            'timelineId': timeline,
            'text': 'Hi',
            'startFrame': 0,
          }),
        ])
        .createdIds
        .first;
    expect(
      () => run('clip_only_people', {
        'timelineId': timeline,
        'clipId': words,
        'on': true,
      }),
      fails('no picture'),
    );
  });

  group('nested timelines', () {
    late String inner;
    late String outer;
    setUp(() {
      add(length: 100);
      inner = timeline;
      outer = editor
          .apply([
            CommandCall('timeline_create', {
              'name': 'Outer',
              'width': 1080,
              'height': 1080,
              'frameRate': '30/1',
            }),
          ])
          .createdIds
          .first;
    });
    Timeline t(String id) => editor.project.timelineById(id);
    void nest(String what, String into) => run('clip_add', {
      'timelineId': into,
      'trackId': t(into).tracks.first.id,
      'mediaId': what,
    });

    test('a timeline is placed like a video of its length', () {
      nest(inner, outer);
      final clip = t(outer).tracks.first.clips.single;
      expect(clip.duration, t(inner).duration);
      expect(editor.project.mediaById(inner).kind, MediaKind.timeline);
      run('clip_split', {
        'timelineId': outer,
        'clipId': clip.id,
        'atFrame': 40,
      });
      // Making the inner one shorter must stay possible.
      run('clip_delete', {'timelineId': inner, 'clipId': clips().single.id});
      expect(t(outer).tracks.first.clips, hasLength(2));
      final json = jsonDecode(jsonEncode(editor.project.toJson())) as Map;
      expect(
        Project.fromJson(json.cast<String, Object?>()).toJson(),
        editor.project.toJson(),
      );
    });

    test('a timeline can never contain itself', () {
      expect(() => nest(inner, inner), fails('contain itself'));
      nest(inner, outer);
      expect(() => nest(outer, inner), fails('contain itself'));
      final third = editor
          .apply([
            CommandCall('timeline_clone', {'timelineId': outer}),
          ])
          .createdIds
          .first;
      nest(outer, third);
      expect(() => nest(third, inner), fails('contain itself'));
      expect(editor.project.contains(third, inner), isTrue);
      expect(editor.project.contains(inner, third), isFalse);
    });

    test('what cannot work is refused', () {
      nest(inner, outer);
      final id = t(outer).tracks.first.clips.single.id;
      expect(
        () => run('timeline_delete', {'timelineId': inner}),
        fails('used in'),
      );
      expect(
        () => run('clip_reverse', {
          'timelineId': outer,
          'clipId': id,
          'reversed': true,
        }),
        fails('backwards'),
      );
      expect(
        () => run('media_remove', {'mediaId': inner}),
        fails('not a file'),
      );
    });
  });

  group('grading', () {
    late String id;
    setUp(() => id = add(length: 50));
    void grade(String name, [Map<String, Object?> args = const {}]) =>
        run(name, {'timelineId': timeline, 'clipId': id, ...args});

    test('every part is stored, copied, saved and reset', () {
      final other = add(length: 50);
      grade('grade_set', {'exposure': 1, 'contrast': 0.2, 'strength': 0.5});
      grade('grade_set', {'contrast': 0});
      grade('grade_set_hsl', {'band': 'blue', 'saturation': -0.5});
      grade('grade_set_hsl', {'band': 'blue', 'hue': 0.25});
      grade('grade_set_wheel', {
        'wheel': 'lift',
        'red': 0.1,
        'green': 0,
        'blue': -0.1,
      });
      grade('grade_set_curve', {
        'channel': 'master',
        'points': [
          [0, 0.1],
          [1, 0.9],
        ],
      });
      final g = clips().first.grade;
      expect(g.props, {GradeProp.exposure: 1});
      expect(g.hsl[HueBand.blue]!.saturation, -0.5);
      expect(g.hsl[HueBand.blue]!.hue, 0.25);
      grade('grade_copy');
      expect(clips().last.grade, same(g));
      final json = jsonDecode(jsonEncode(editor.project.toJson())) as Map;
      expect(
        Project.fromJson(json.cast<String, Object?>()).toJson(),
        editor.project.toJson(),
      );
      grade('grade_reset');
      expect(clips().first.grade.isNone, isTrue);
      grade('grade_copy', {'toClipId': other});
      expect(clips().last.grade.isNone, isTrue);
    });

    test('a range is kept with the grade and in looks', () {
      grade('grade_set_range', {'hue': 210, 'hueWidth': 30});
      grade('grade_set_range', {'invert': true});
      final range = clips().first.grade.range!;
      expect((range.hue, range.hueWidth, range.invert), (210, 30, true));
      final json = jsonDecode(jsonEncode(editor.project.toJson())) as Map;
      expect(
        Project.fromJson(json.cast<String, Object?>()).toJson(),
        editor.project.toJson(),
      );
      final g = clips().first.grade;
      grade('grade_reset');
      expect(clips().first.grade.range, isNull);
      editor.apply(gradeCalls(g, timeline, id));
      expect(clips().first.grade.toJson(), g.toJson());
      grade('grade_set_range', {'remove': true});
      expect(clips().first.grade.range, isNull);
      expect(
        () => grade('grade_set_range', {'lightFrom': 0.8, 'lightTo': 0.2}),
        fails('lightFrom'),
      );
    });

    test('a range is found around a colour of the picture', () {
      final sky = ColorRange.around(0.4, 0.6, 0.9);
      expect(sky.hue, closeTo(216, 1));
      expect(sky.hueWidth, lessThan(60));
      expect(ColorRange.around(0.9, 0.1, 0.2).hue, closeTo(352.5, 1));
      final grey = ColorRange.around(0.95, 0.95, 0.95);
      expect((grey.hueWidth, grey.lightTo), (180, 1));
      for (final c in [sky, grey, ColorRange.around(0, 0, 0)]) {
        expect(c.problem, isNull);
      }
    });

    test('impossible values are explained', () {
      expect(() => grade('grade_set', {'contrast': 2}), fails('contrast'));
      expect(
        () => grade('grade_set_curve', {
          'channel': 'red',
          'points': [
            [0.5, 0],
            [0.5, 1],
          ],
        }),
        fails('left to right'),
      );
    });

    test('curves pass through their points without overshooting', () {
      const points = [(0.0, 0.0), (0.4, 0.1), (0.5, 0.9), (1.0, 1.0)];
      for (final (x, y) in points) {
        expect(curveAt(points, x), closeTo(y, 1e-9));
      }
      var last = 0.0;
      for (var x = 0.0; x <= 1; x += 0.001) {
        final y = curveAt(points, x);
        expect(y, greaterThanOrEqualTo(last));
        last = y;
      }
      const straight = [(0.0, 0.0), (0.3, 0.3), (1.0, 1.0)];
      expect(curveAt(straight, 0.77), closeTo(0.77, 1e-9));
    });
  });

  test('a colour table must exist, and is saved with the project', () {
    final id = add(length: 50);
    void use(String lut) => run('grade_set_lut', {
      'timelineId': timeline,
      'clipId': id,
      'lutId': lut,
      'first': true,
    });
    expect(() => use('nope'), fails('No LUT'));
    final lut = run('lut_add', {
      'path': '/l.cube',
      'name': 'Log',
    }).createdIds.single;
    use(lut);
    final json = jsonDecode(jsonEncode(editor.project.toJson())) as Map;
    final read = Project.fromJson(json.cast<String, Object?>());
    expect(read.toJson(), editor.project.toJson());
    expect(clips().single.grade.lut!.first, isTrue);
    run('grade_set_lut', {'timelineId': timeline, 'clipId': id});
    expect(clips().single.grade.isNone, isTrue);
  });

  group('clips without a file', () {
    List<Track> layers() => [
      for (final t in editor.project.timelineById(timeline).tracks)
        if (t.kind == TrackKind.video) t,
    ];

    test('text goes on top, can be restyled, trimmed and saved', () {
      add(length: 100);
      final id = run('text_add', {
        'timelineId': timeline,
        'startFrame': 10,
        'text': 'Hello',
        'font': 'serif',
        'background': '#80000000',
      }).createdIds.first;
      expect(layers(), hasLength(2));
      // The top layer is busy there, so this one needs its own.
      run('text_add', {'timelineId': timeline, 'startFrame': 20, 'text': 'B'});
      expect(layers(), hasLength(3));
      run('text_set', {
        'timelineId': timeline,
        'clipId': id,
        'color': '#FFCC00',
        'background': 'none',
      });
      run('clip_trim', {
        'timelineId': timeline,
        'clipId': id,
        'startFrame': 0,
        'endFrame': 500,
      });
      final clip = layers()[1].clips.single;
      expect((clip.start, clip.end), (0, fps.toTicks(500)));
      expect(clip.text!.text, 'Hello');
      expect(clip.text!.font, TextFont.serif);
      expect(clip.text!.color, '#FFCC00');
      expect(clip.text!.background, isNull);
      final json = jsonDecode(jsonEncode(editor.project.toJson())) as Map;
      expect(
        Project.fromJson(json.cast<String, Object?>()).toJson(),
        editor.project.toJson(),
      );
    });

    test('shadow, box, spacing and two speeds', () {
      add(length: 100);
      final id = run('text_add', {
        'timelineId': timeline,
        'startFrame': 0,
        'text': 'x',
      }).createdIds.first;
      TextContent text() => layers().last.clips.single.text!;
      void set(Map<String, Object?> args) =>
          run('text_set', {'timelineId': timeline, 'clipId': id, ...args});
      // What is as usual takes no room in the file.
      expect(text().toJson().keys, isNot(contains('shadowBlur')));
      set({'motionLength': 2});
      expect(text().leaveLength, 2);
      set({
        'shadowColor': '#80FF0000',
        'shadowDistance': 0.5,
        'shadowAngle': 200,
        'shadowBlur': 0,
        'shadowSpread': 0.3,
        'shadowSize': 1.2,
        'background': '#101010',
        'boxRoom': 0,
        'boxRound': 1,
        'letterSpacing': -0.1,
        'lineSpacing': 2,
        'motionOutLength': 0.5,
      });
      final full = text();
      expect((full.motionLength, full.leaveLength), (2, 0.5));
      expect((full.shadowBlur, full.boxRoom, full.lineSpacing), (0, 0, 2));
      expect(TextContent.fromJson(full.toJson()).toJson(), full.toJson());
      expect(() => set({'shadowBlur': 2}), fails("shadow's blur"));
      expect(() => set({'shadowColor': 'red'}), fails('colour'));
      expect(() => set({'motionOutLength': 0}), fails('seconds'));
      // A style replaces all of another one, also by what is as usual.
      final plain = const TextContent('y').style;
      set(plain);
      expect(text().style, plain);
      expect(text().text, 'x');
      set(full.style);
      expect(text().toJson(), full.toJson());
    });

    test('splitting text does not replay its motion', () {
      add(length: 100);
      final id = run('text_add', {
        'timelineId': timeline,
        'startFrame': 0,
        'text': 'x',
        'motionIn': 'pop',
        'motionOut': 'fade',
      }).createdIds.first;
      run('clip_split', {'timelineId': timeline, 'clipId': id, 'atFrame': 30});
      expect(
        [
          for (final c in layers().last.clips)
            (c.text!.motionIn, c.text!.motionOut),
        ],
        [(TextMotion.pop, TextMotion.none), (TextMotion.none, TextMotion.fade)],
      );
    });

    test('fonts of the app, motion and spoken words', () {
      add(length: 100);
      final id = run('text_add', {
        'timelineId': timeline,
        'startFrame': 0,
        'durationFrames': 90,
        'text': 'one three\nfive',
        'fontId': 'pack:anton',
        'motionIn': 'words',
        'motionLength': 1.5,
        'highlight': '#FFCC00',
      }).createdIds.first;
      TextContent text([int i = 0]) => layers().last.clips[i].text!;
      expect(packFont(text().fontId)!.name, 'Anton');
      expect(text().words, ['one', 'three', 'five']);
      expect(TextContent.fromJson(text().toJson()).toJson(), text().toJson());
      void set(Map<String, Object?> args) =>
          run('text_set', {'timelineId': timeline, 'clipId': id, ...args});
      set({
        'wordFrames': [0, 30, 60],
      });
      expect(text().wordStarts, [0, fps.toTicks(30), fps.toTicks(60)]);
      // Other words are said at other times.
      set({'text': 'one two'});
      expect(text().wordStarts, isEmpty);
      expect(() => set({'fontId': 'pack:nothing'}), fails('No font'));
      expect(() => set({'motionLength': 9}), fails('seconds'));
      expect(
        () => set({
          'wordFrames': [5, 1],
        }),
        fails('order'),
      );
      // Half of the letters are said in half of the time, also after a cut.
      run('clip_split', {'timelineId': timeline, 'clipId': id, 'atFrame': 60});
      for (final i in [0, 1]) {
        expect(text(i).wordStarts, [0, fps.toTicks(45)]);
      }
      set({'highlight': 'none'});
      expect(text().highlight, isNull);
    });

    test('every font of the app has its own id and file', () {
      expect({for (final f in packFonts) f.id}, hasLength(packFonts.length));
      expect({for (final f in packFonts) f.file}, hasLength(packFonts.length));
    });

    test('bad text is explained', () {
      final id = add(length: 100);
      void text(Map<String, Object?> args) => run('text_add', {
        'timelineId': timeline,
        'startFrame': 0,
        'text': 'x',
        ...args,
      });
      expect(() => text({'text': ' '}), fails('empty'));
      expect(() => text({'color': 'red'}), fails('not a colour'));
      expect(() => text({'size': 3}), fails('size'));
      expect(
        () => run('text_set', {
          'timelineId': timeline,
          'clipId': id,
          'text': 'x',
        }),
        fails('no text'),
      );
    });

    test('a colour layer can be graded but has no speed', () {
      add(length: 100);
      final id = run('adjustment_add', {
        'timelineId': timeline,
        'startFrame': 0,
      }).createdIds.first;
      run('grade_set', {
        'timelineId': timeline,
        'clipId': id,
        'exposure': 1,
        'denoise': 0.5,
      });
      expect(layers().last.clips.single.grade[GradeProp.exposure], 1);
      expect(
        () => run('clip_set_speed', {
          'timelineId': timeline,
          'clipId': id,
          'percent': 200,
        }),
        fails('still'),
      );
    });
  });

  group('masks and green screen', () {
    late String id;
    setUp(() => id = add(length: 50));
    void set(String name, Map<String, Object?> args) =>
        run(name, {'timelineId': timeline, 'clipId': id, ...args});
    Clip clip() => editor.project.timelines.first.tracks.first.clips.first;

    test('are kept when split and saved, and can be removed', () {
      set('mask_set', {'shape': 'circle', 'inverted': true});
      set('mask_set', {'shape': 'rectangle'});
      set('clip_set', {'maskWidth': 0.4});
      set('keyframe_set', {'property': 'maskX', 'atFrame': 10, 'value': 0.3});
      set('key_set', {'color': '#20A050', 'strength': 0.7});
      set('key_set', {'spill': 1});
      set('clip_split', {'atFrame': 20});
      final saved = Project.fromJson(
        (jsonDecode(jsonEncode(editor.project.toJson())) as Map)
            .cast<String, Object?>(),
      );
      for (final c in saved.timelines.first.tracks.first.clips) {
        expect(c.mask!.shape, MaskShape.rectangle);
        expect(c.mask!.inverted, isTrue);
        expect(c.prop(ClipProp.maskWidth).fixed, 0.4);
        expect(c.valueAt(ClipProp.maskX, c.start), 0.3);
        expect(c.key!.color, '#20A050');
        expect((c.key!.strength, c.key!.edge, c.key!.spill), (0.7, 0.3, 1.0));
      }
      set('mask_set', {
        'shape': 'free',
        'points': [
          [0.25, 0.5],
          [0.75, 0.5],
          [0.75, 1],
        ],
      });
      final drawn = Clip.fromJson(clip().toJson());
      expect(drawn.mask!.shape, MaskShape.free);
      expect(drawn.mask!.points, hasLength(3));
      expect(drawn.prop(ClipProp.maskX).fixed, closeTo(0, 1e-9));
      expect(drawn.prop(ClipProp.maskX).moves, isFalse);
      expect(drawn.prop(ClipProp.maskY).fixed, closeTo(0.25, 1e-9));
      // Half of each side, in parts of the shorter one.
      final (w, h) = drawn.mask!.reach;
      expect(drawn.prop(ClipProp.maskWidth).fixed, closeTo(w, 1e-9));
      expect(drawn.prop(ClipProp.maskHeight).fixed, closeTo(h, 1e-9));
      expect(w > h ? h : w, closeTo(0.5, 1e-9));
      // Turning it around keeps the shape.
      set('mask_set', {'shape': 'free', 'inverted': false});
      expect(clip().mask!.points, hasLength(3));
      expect(clip().mask!.inverted, isFalse);
      expect(
        () => set('mask_set', {
          'shape': 'free',
          'points': [
            [0, 0],
            [1, 1],
          ],
        }),
        throwsA(isA<EditException>()),
      );
      set('mask_set', {'shape': 'circle'});
      expect(clip().mask!.points, isEmpty);
      expect(
        () => set('mask_set', {'shape': 'free'}),
        throwsA(isA<EditException>()),
      );
      set('mask_set', {'shape': 'none'});
      set('key_set', {'color': 'none'});
      expect(clip().mask, isNull);
      expect(clip().key, isNull);
    });

    test('effects are settings that can move, and 0 removes them', () {
      set('clip_set', {'fxBlur': 0.5, 'fxShake': 1});
      set('keyframe_set', {'property': 'fxBlur', 'atFrame': 0, 'value': 0});
      set('keyframe_set', {'property': 'fxBlur', 'atFrame': 20, 'value': 1});
      expect(clip().prop(ClipProp.fxBlur).moves, isTrue);
      set('clip_set', {'fxShake': 0});
      expect(clip().props.keys, [ClipProp.fxBlur]);
      expect(() => set('clip_set', {'fxGlow': 1.5}), fails('between'));
    });

    test('impossible ones are explained', () {
      expect(() => set('key_set', {'color': '#808080'}), fails('grey'));
      expect(() => set('key_set', {'color': 'green'}), fails('not a colour'));
      expect(() => set('key_set', {'edge': 2}), fails('from 0 to 1'));
      final layer = run('adjustment_add', {
        'timelineId': timeline,
        'startFrame': 0,
      }).createdIds.first;
      run('mask_set', {
        'timelineId': timeline,
        'clipId': layer,
        'shape': 'line',
      });
      expect(
        () => run('key_set', {'timelineId': timeline, 'clipId': layer}),
        fails('needs a picture'),
      );
    });
  });

  test('camera log belongs to the file, and HDR to the timeline', () {
    run('media_set_log', {'mediaId': media, 'log': 'oLog'});
    run('timeline_set_format', {'timelineId': timeline, 'hdr': true});
    final saved = Project.fromJson(
      (jsonDecode(jsonEncode(editor.project.toJson())) as Map).cast(),
    );
    expect(saved.mediaById(media).log, CameraLog.oLog);
    expect(saved.timelines.single.hdr, isTrue);
    // Changing the shape leaves HDR on, and a copy has it too.
    run('timeline_set_format', {'timelineId': timeline, 'width': 1920});
    run('timeline_clone', {'timelineId': timeline});
    expect(editor.project.timelines.map((t) => t.hdr), [true, true]);
    run('media_set_log', {'mediaId': media});
    expect(editor.project.mediaById(media).log, isNull);
    editor.undo();
    expect(editor.project.mediaById(media).log, CameraLog.oLog);
    expect(
      () => run('media_set_log', {'mediaId': 'text', 'log': 'oLog'}),
      throwsA(isA<EditException>()),
    );
  });

  test('only a video can have smooth slow motion', () {
    final clip = add();
    run('clip_set', {'timelineId': timeline, 'clipId': clip, 'smooth': true});
    expect(clips().single.smooth, isTrue);
    expect(Clip.fromJson(clips().single.toJson()).smooth, isTrue);
    // Its sound alone has nothing to make smooth.
    run('clip_extract_audio', {'timelineId': timeline, 'clipId': clip});
    expect(clips().single.smooth, isTrue);
    expect(clips(1).single.smooth, isFalse);
    expect(
      () => run('clip_set', {
        'timelineId': timeline,
        'clipId': clips(1).single.id,
        'smooth': true,
      }),
      fails('smooth'),
    );
  });
}
