import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/depth_tools.dart';
import 'package:single_scene/editor/editor_controller.dart';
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
        return switch (call.method) {
          'touchObject' => Uint8List(16)..[5] = 255,
          'depthAt' => 0.25,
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
