import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/depth_tools.dart';
import 'package:single_scene/editor/editor_controller.dart';
import 'package:single_scene/editor/improver.dart';
import 'package:single_scene/editor/object_picker.dart';
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/smart/smart_models.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const second = ticksPerSecond;
  late Directory dir;
  late ProjectStore store;
  late EditorController c;
  final calls = <MethodCall>[];
  String? failure;

  setUp(() async {
    calls.clear();
    failure = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('single_scene/engine'),
      (call) async {
        calls.add(call);
        if (call.method == failure) throw PlatformException(code: 'cancelled');
        if (call.arguments case {'target': final String target}) {
          File(target).writeAsStringSync('found');
        }
        if (call.arguments case {'targets': final List<Object?> targets}) {
          for (final t in targets) {
            File('$t').writeAsStringSync('found');
          }
        }
        return switch (call.method) {
          'touchObject' => Uint8List(16)..[5] = 255,
          'depthAt' => 0.25,
          // It starts a little before the clip.
          'remake' => 1990000,
          'probe' => {
            'kind': 'video',
            'durationUs': 2005000,
            'width': 1920,
            'height': 1080,
            'hasAudio': true,
            'isHdr': false,
          },
          _ => null,
        };
      },
    );
    dir = await Directory.systemTemp.createTemp('smart_tools_test');
    store = ProjectStore(Directory('${dir.path}/app'));
    c = EditorController(await store.create('P'), store, MediaEngine());
    for (final m in SmartModel.values) {
      Directory(c.models.path(m)).createSync(recursive: true);
    }
    File('${dir.path}/a').writeAsStringSync('video');
    final media = c
        .run([
          CommandCall('media_add', {
            'kind': 'video',
            'path': '${dir.path}/a',
            'name': 'a',
            'durationTicks': 10 * second,
            'width': 1920,
            'height': 1080,
          }),
        ])!
        .createdIds
        .single;
    c.edit('clip_add', {
      'trackId': c.mainTrack.id,
      'mediaId': media,
      'sourceInFrame': 60,
      'durationFrames': 60,
    });
    c.select(c.mainTrack.clips.single.id);
  });
  tearDown(() async {
    await c.suspend();
    c.dispose();
    await dir.delete(recursive: true);
  });

  Map<Object?, Object?> last(String method) =>
      calls.lastWhere((c) => c.method == method).arguments as Map;

  test(
    'a touched object is followed and becomes the shape of an area',
    () async {
      final clip = c.selected!.$2;
      c.edit('clip_set', {'clipId': clip.id, 'flipX': true, 'cropLeft': 0.5});
      c.position.value = second;
      await c.objects.touch(const Offset(0.2, 0.5));
      // From the right half of a mirrored picture.
      expect(last('touchObject')['touches'], [closeTo(0.9, 1e-9), 0.5, 1]);
      expect(last('touchObject')['atUs'], 3000000);
      expect(c.objects.picture!.width, 4);
      c.objects.adds = false;
      await c.objects.touch(const Offset(0.4, 0.5));
      expect(c.objects.touches.last.$2, isFalse);

      // The moment of the touch counts, wherever the playhead is now.
      c.position.value = 0;
      c.openAreas();
      final before = c.project;
      final id = await c.objects.follow(group: 'g');
      expect(c.objects.touches, isEmpty);
      expect(last('followObject'), containsPair('atUs', 3000000));
      expect(last('followObject'), containsPair('fromUs', 2000000));
      expect(last('followObject'), containsPair('untilUs', 4000000));
      c.setShape({'shape': 'object', 'objectId': id}, group: 'g');
      expect(c.area!.mask.objectId, id);

      final scene = sceneOf(c.project, c.timeline);
      final drawn =
          ((scene['videoTracks']! as List).first as List).single as Map;
      final path = c.project.findings.single.path;
      expect(((drawn['areas'] as List).single as Map)['mask'], [
        'object',
        false,
        {'path': path, 'offsetUs': 0},
      ]);
      // A copy of the project has a file of its own.
      await c.flush();
      await store.duplicate(c.project.id);
      final other = await store.load(
        (await store.list()).firstWhere((p) => p.id != c.project.id).id,
      );
      expect(other.findings.single.path, isNot(path));
      expect(File(other.findings.single.path).readAsStringSync(), 'found');

      c.undo();
      expect(c.project.toJson(), before.toJson(), reason: 'one step');
    },
  );

  test('touches of another moment start again', () async {
    await c.objects.touch(const Offset(0.2, 0.5));
    c.position.value = second;
    await c.objects.touch(const Offset(0.4, 0.5));
    expect(c.objects.touches, hasLength(1));
    expect(c.objects.isAbout(c.selected!.$2, 0), isFalse);
  });

  test('nothing changes when following is stopped', () async {
    await c.objects.touch(const Offset(0.2, 0.5));
    failure = 'followObject';
    final before = c.project;
    await expectLater(
      c.objects.follow(group: 'g'),
      throwsA(isA<PlatformException>()),
    );
    expect(c.project, same(before));
    expect(c.objects.touches, hasLength(1), reason: 'to try again');
  });

  test('depth is found once and a tap brings into focus', () async {
    Future<String> find() {
      final (track, clip) = c.selected!;
      return c.objects.findDepth(c.project, track, clip, group: 'g');
    }

    final id = await find();
    expect(await find(), id);
    expect(calls.where((c) => c.method == 'findDepth'), hasLength(1));
    c.run(blurBehind(c.timeline.id, c.selected!.$2.id, id), group: 'g');
    final scene = sceneOf(c.project, c.timeline);
    final drawn = ((scene['videoTracks']! as List).first as List).single as Map;
    expect(drawn['depth'], {
      'path': c.project.findings.single.path,
      'offsetUs': 0,
    });
    await c.focusOn(const Offset(0.5, 0.5));
    expect(c.selected!.$2.valueAt(ClipProp.focusAt, 0), 0.25);
  });

  test('a clip without an object shows the same moments', () async {
    await c.objects.touch(const Offset(0.2, 0.5));
    final id = await c.objects.follow(group: 'g');
    final (track, clip) = c.selected!;
    c.run([
      CommandCall('media_set_log', {
        'mediaId': clip.mediaId,
        'log': CameraLog.values.first.name,
      }),
      CommandCall('mask_set', {
        'timelineId': c.timeline.id,
        'clipId': clip.id,
        'shape': 'object',
        'objectId': id,
      }),
    ]);
    final before = c.project;
    final object = c.project.findings.single;
    final (edits, _) = await improve(
      c,
      c.timeline,
      track,
      clip,
      Improvement.erase,
      group: 'e',
      object: object,
    );
    c.run(edits, group: 'e');
    final asked = last('remake');
    expect(asked, containsPair('kind', 'erase'));
    expect(asked, containsPair('finding', object.path));
    expect(asked, containsPair('isLog', true));
    expect(asked['model'], c.models.path(SmartModel.eraser));
    expect(asked, containsPair('fromUs', 2000000));

    final shown = c.mainTrack.clips.single;
    final media = c.project.mediaById(shown.mediaId);
    expect(media.name, 'a without Object 1');
    expect(media.log, CameraLog.values.first);
    expect(shown.sourceIn, second ~/ 100, reason: 'the same frame is first');
    expect((shown.start, shown.end), (clip.start, clip.end));
    expect(media.duration, greaterThanOrEqualTo(shown.sourceIn + 2 * second));
    // What was found stays in place.
    final moved = c.project.findings.firstWhere((f) => f.mediaId == media.id);
    expect(shown.mask!.objectId, moved.id);
    c.undo();
    expect(c.project.toJson(), before.toJson(), reason: 'one step');
  });

  test('distances are measured again when an object is gone', () async {
    final (track, clip) = c.selected!;
    final old = await c.objects.findDepth(c.project, track, clip, group: 'g');
    c.run(blurBehind(c.timeline.id, clip.id, old));
    await c.objects.touch(const Offset(0.2, 0.5));
    final id = await c.objects.follow(group: 'g');
    final (edits, media) = await improve(
      c,
      c.timeline,
      c.selected!.$1,
      c.selected!.$2,
      Improvement.erase,
      group: 'e',
      object: c.project.findings.firstWhere((f) => f.id == id),
    );
    c.run(edits, group: 'e');
    final depth = c.project.findings.firstWhere(
      (f) => f.id == c.selected!.$2.depthId,
    );
    expect(depth.mediaId, media);
    expect(last('findDepth')['path'], c.project.mediaById(media).path);
    expect(depth.covers(c.selected!.$2, c.project.mediaById(media)), isTrue);
  });

  test('nothing changes when improving is stopped', () async {
    failure = 'remake';
    final before = c.project;
    final (track, clip) = c.selected!;
    await expectLater(
      improve(c, c.timeline, track, clip, Improvement.denoise, group: 'g'),
      throwsA(isA<PlatformException>()),
    );
    expect(last('remake').containsKey('model'), isFalse);
    expect(c.project, same(before));
  });

  test('people are cut out exactly, and quickly again', () async {
    final (track, clip) = c.selected!;
    final id = await c.objects.findEdges(c.project, track, clip, group: 'g');
    expect(last('findEdges')['model'], c.models.path(SmartModel.cutter));
    c.edit('clip_only_people', {'clipId': clip.id, 'on': true, 'peopleId': id});
    Map<Object?, Object?> drawn() =>
        ((sceneOf(c.project, c.timeline)['videoTracks']! as List).first as List)
                .single
            as Map;
    expect(drawn()['people'], {
      'path': c.project.findings.single.path,
      'offsetUs': 0,
    });
    // Nobody has to wait twice.
    expect(await c.objects.findEdges(c.project, track, clip, group: 'g'), id);
    expect(calls.where((c) => c.method == 'findEdges'), hasLength(1));
    c.edit('clip_only_people', {'clipId': clip.id, 'on': true});
    expect(drawn()['onlyPeople'], isTrue);
    expect(drawn().containsKey('people'), isFalse);
  });

  test('hair, skin and clothes can be shapes, but are no objects', () async {
    final (track, clip) = c.selected!;
    final ids = await c.objects.findBody(c.project, track, clip, group: 'g');
    expect(ids.keys, ['Hair', 'Skin', 'Clothes']);
    expect(await c.objects.findBody(c.project, track, clip, group: 'g'), ids);
    expect(calls.where((c) => c.method == 'findBody'), hasLength(1));
    c.setShape({'shape': 'object', 'objectId': ids['Hair']}, group: 'g');
    expect(c.selected!.$2.mask!.objectId, ids['Hair']);
    // What can be erased is chosen from the objects.
    expect(c.objects.known(clip, FindingKind.object), isEmpty);
  });

  test('slow motion asks for enough pictures', () async {
    final clip = c.selected!.$2;
    expect(ImproveTool.slow.problem(c), contains('slower first'));
    c.edit('clip_set_speed', {'clipId': clip.id, 'percent': 25});
    expect(ImproveTool.slow.problem(c), isNull);
    final (track, slow) = c.selected!;
    final (edits, _) = await improve(
      c,
      c.timeline,
      track,
      slow,
      Improvement.smooth,
      group: 'g',
    );
    c.run(edits, group: 'g');
    expect(last('remake')['fps'], 120);
    expect(last('remake')['model'], c.models.path(SmartModel.between));
    expect(c.selected!.$2.speedPercent, 25);
  });

  test('a sound is split into parts that play instead', () async {
    final (track, clip) = c.selected!;
    c.edit('clip_set', {'clipId': clip.id, 'volume': 0.5});
    // Only what the project knows says that there is sound.
    expect(ImproveTool.split.problem(c), 'This clip has no sound');
    final media = c
        .run([
          CommandCall('media_add', {
            'kind': 'audio',
            'path': '${dir.path}/a',
            'name': 'b',
            'durationTicks': 10 * second,
            'hasAudio': true,
          }),
        ])!
        .createdIds
        .single;
    c.edit('clip_add', {
      'trackId': c.timeline.tracks.last.id,
      'mediaId': media,
      'startFrame': 30,
      'sourceInFrame': 60,
      'durationFrames': 60,
    });
    final heard = c.timeline.tracks.last.clips.single;
    c.select(heard.id);
    expect(ImproveTool.split.problem(c), isNull);
    final before = c.project;
    c.run(
      await splitSound(c, c.timeline, c.selected!.$1, heard, group: 'g'),
      group: 'g',
    );
    expect(last('splitSound'), containsPair('fromUs', 2000000));
    final parts = [
      for (final t in c.timeline.tracks)
        if (t.kind == TrackKind.audio) ...t.clips,
    ];
    expect(parts.map((p) => c.project.mediaById(p.mediaId).name), [
      'b, speech',
      'b, music',
      'b, other sounds',
    ]);
    expect(parts.map((p) => p.sourceIn), everyElement(0));
    expect(parts.map((p) => p.start), everyElement(heard.start));
    expect(track.clips, hasLength(1));
    c.undo();
    expect(c.project.toJson(), before.toJson(), reason: 'one step');
  });

  test('only small footage can be enlarged', () {
    MediaItem of(MediaKind kind, int width, int height) => MediaItem(
      id: 'm',
      kind: kind,
      path: '/m',
      name: 'm',
      duration: second,
      width: width,
      height: height,
    );
    expect(scalesFor(of(MediaKind.video, 1080, 1920)), [2]);
    expect(scalesFor(of(MediaKind.video, 3840, 2160)), isEmpty);
    expect(scalesFor(of(MediaKind.image, 1000, 800)), [2, 4]);
    expect(scalesFor(of(MediaKind.image, 2000, 800)), [2]);
    final small = enlargingTime(
      FootagePart(of(MediaKind.image, 100, 100), 0, 0),
      c.timeline,
    );
    final video = enlargingTime(
      FootagePart(of(MediaKind.video, 640, 360), 0, second),
      c.timeline,
    );
    expect(video.inMilliseconds, small.inMilliseconds * 24 * 30);
  });

  test('what a transition shows is searched too', () {
    final (track, clip) = c.selected!;
    c.position.value = second;
    c.split();
    final clips = c.mainTrack.clips;
    c.edit('transition_set', {
      'clipId': clips.last.id,
      'kind': 'dissolve',
      'durationFrames': 10,
    });
    final part = footageOf(c.project, c.mainTrack, c.mainTrack.clips.first);
    expect(part.from, clip.sourceIn);
    expect(part.to, greaterThan(clip.sourceIn + second));
    expect(track.clips, hasLength(1));
  });
}
