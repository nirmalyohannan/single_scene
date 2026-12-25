import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/editor_controller.dart';
import 'package:single_scene/engine/media_engine.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const second = ticksPerSecond;
  late Directory dir;
  late EditorController c;

  setUp(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('single_scene/engine'),
      (_) async => null,
    );
    dir = await Directory.systemTemp.createTemp('controller_test');
    final store = ProjectStore(dir);
    c = EditorController(await store.create('P'), store, MediaEngine());
    final media = c
        .run([
          const CommandCall('media_add', {
            'kind': 'video',
            'path': '/a',
            'name': 'a',
            'durationTicks': 10 * second,
          }),
        ])!
        .createdIds
        .single;
    for (final frames in [30, 60, 90]) {
      c.edit('clip_add', {
        'trackId': c.mainTrack.id,
        'mediaId': media,
        'durationFrames': frames,
      });
    }
  });
  tearDown(() async {
    await c.flush();
    c.dispose();
    await dir.delete(recursive: true);
  });

  List<(double, double)> spans(Track track) => [
    for (final k in track.clips) (k.start / second, k.end / second),
  ];

  test('overlay keeps its time, the main track closes up, one undo', () {
    final before = c.project;
    c.select(c.mainTrack.clips[1].id);
    c.moveToOverlay();
    expect(spans(c.mainTrack), [(0, 1), (1, 4)]);
    expect(spans(c.timeline.tracks.last), [(1, 3)]);
    expect(c.timeline.tracks, hasLength(3));
    c.undo();
    expect(c.project, same(before));
  });

  test('paste goes to the nearest cut, also in another timeline', () {
    c.select(c.mainTrack.clips.first.id);
    c.copy();
    c.position.value = (2.8 * second).round();
    c.paste();
    expect(spans(c.mainTrack), [(0, 1), (1, 3), (3, 4), (4, 7)]);
    c.addTimeline(clone: false);
    c.paste();
    expect(spans(c.mainTrack), [(0, 1)]);
  });

  test('pasting a clip that was deleted explains why', () async {
    final id = c.mainTrack.clips.first.id;
    c.select(id);
    c.copy();
    c.edit('clip_delete', {'clipId': id, 'ripple': true});
    final message = c.messages.first;
    c.paste();
    expect(await message, contains('no longer exists'));
    expect(c.canPaste, isFalse);
  });

  test('a clone opens at the same time and leaves the original alone', () {
    final original = c.timeline;
    c.position.value = 2 * second;
    c.addTimeline(clone: true);
    expect(c.position.value, 2 * second);
    c.split();
    expect(c.mainTrack.clips, hasLength(4));
    expect(c.project.timelineById(original.id), same(original));
  });

  test('undo works again after reopening the project', () async {
    await c.suspend();
    final store = ProjectStore(dir);
    final again = EditorController(
      await store.load(c.project.id),
      store,
      MediaEngine(),
    );
    await again.restoreHistory();
    again.undo();
    expect(again.mainTrack.clips, hasLength(2));
    await again.flush();
    again.dispose();
  });

  test('a drag is one undo step, and moving values get keyframes', () {
    final before = c.project;
    c.select(c.mainTrack.clips.first.id);
    for (final x in [0.1, 0.2, 0.3]) {
      c.setProps({ClipProp.x: x}, group: 'drag');
    }
    expect(c.selected!.$2.prop(ClipProp.x).fixed, 0.3);
    c.undo();
    expect(c.project, same(before));

    c.toggleKeyframe(ClipProp.x);
    c.position.value = second ~/ 2;
    c.setProps({ClipProp.x: 1});
    final clip = c.selected!.$2;
    expect(clip.prop(ClipProp.x).keys, hasLength(2));
    expect(clip.valueAt(ClipProp.x, second ~/ 4), closeTo(0.5, 0.02));
    expect(c.keyframeHere(ClipProp.x), isNotNull);
    c.toggleKeyframe(ClipProp.x);
    expect(c.selected!.$2.prop(ClipProp.x).keys, hasLength(1));
  });

  test('dragging a speed back and forth loses no footage', () {
    final clip = c.mainTrack.clips.first;
    c.select(clip.id);
    for (final percent in [110, 137, 173, 211, 133, 100]) {
      c.editAgain('clip_set_speed', {
        'clipId': clip.id,
        'percent': percent,
        'ripple': true,
      }, 'drag');
    }
    expect(c.selected!.$2.duration, clip.duration);
    c.undo();
    expect(c.selected!.$2.speedPercent, 100);
    expect(c.editor.lastGroup, isNot('drag'));
  });
}
