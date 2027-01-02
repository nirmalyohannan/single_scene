import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/text_styles.dart';
import 'package:single_scene/editor/editor_controller.dart';
import 'package:single_scene/editor/timeline_math.dart';
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/grading/looks.dart';

class _Picker extends ImagePickerPlatform {
  var asked = 0;
  @override
  Future<List<XFile>> getMedia({required MediaOptions options}) async {
    asked++;
    return [];
  }

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => XFile('assets/samples/second.jpg');
}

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
    await c.suspend(); // Saves everything, so nothing writes later.
    c.dispose();
    await dir.delete(recursive: true);
  });

  List<(double, double)> spans(Track track) => [
    for (final k in track.clips) (k.start / second, k.end / second),
  ];

  test(
    'after the camera, and only then, the newest media are offered',
    () async {
      final picker = ImagePickerPlatform.instance;
      final fake = _Picker();
      ImagePickerPlatform.instance = fake;
      addTearDown(() => ImagePickerPlatform.instance = picker);
      c.cameBack();
      expect(fake.asked, 0);
      await c.openCamera(video: true);
      c.cameBack();
      c.cameBack();
      expect(fake.asked, 1);
    },
  );

  test('a clip is matched to a photo with its own controls', () async {
    final picker = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = _Picker();
    addTearDown(() => ImagePickerPlatform.instance = picker);
    final asked = <Map<Object?, Object?>>[];
    final photo = await File('assets/samples/photo.jpg').readAsBytes();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('single_scene/engine'),
      (call) async {
        if (call.method != 'stills') return null;
        asked.add(call.arguments as Map);
        return [photo, photo, photo];
      },
    );
    final clip = c.mainTrack.clips[1];
    c.select(clip.id);
    c.editGrade('grade_set', {'sharpen': 0.4, 'exposure': 2});
    await c.matchPhoto(fromFiles: false);
    // It was judged without the old grade, and alone.
    final [track as List] = (asked.single['scene'] as Map)['videoTracks'];
    expect((track.single as Map)['grade'], isNull);
    final grade = c.selected!.$2.grade;
    expect(grade[GradeProp.sharpen], 0.4);
    expect(grade[GradeProp.exposure], lessThan(1));
    expect(grade.wheels, isNotEmpty);
    expect(c.matching, isFalse);
    // One undo brings the old grade back, and the photo works on others.
    c.undo();
    expect(c.selected!.$2.grade[GradeProp.exposure], 2);
    c.select(c.mainTrack.clips[2].id);
    await c.matchStyleOf(c.stylePhoto!);
    expect(c.selected!.$2.grade.wheels, isNotEmpty);
  });

  test('text and colour layers go above and are pasted above', () {
    final main = spans(c.mainTrack);
    c.position.value = second;
    c.addText('Hi');
    expect(c.selected!.$2.text!.text, 'Hi');
    c.copy();
    c.position.value = 5 * second;
    c.paste();
    // The top layer had room, so there is still only one.
    expect(spans(c.selected!.$1), [(1, 4), (5, 8)]);
    c.position.value = 2 * second;
    c.paste();
    expect(spans(c.selected!.$1), [(2, 5)]);
    c.addColorLayer();
    expect(c.selected!.$2.mediaId, 'adjustment');
    expect(spans(c.mainTrack), main);
  });

  test('the playhead stays in the clip that is worked on', () {
    final clips = c.mainTrack.clips; // They end at 1, 3 and 6 seconds.
    final frame = second ~/ 30;
    c.position.value = 5 * second;
    c.select(clips[1].id);
    expect(c.range, isNull);
    c.stayInClip(true);
    expect(c.range, (second, 3 * second));
    // At its very end the next clip would be seen.
    expect(c.position.value, 3 * second - frame);
    c.seek(0);
    expect(c.position.value, second);
    c.edit('clip_set_speed', {
      'clipId': clips[1].id,
      'percent': 200,
      'ripple': true,
    });
    expect(c.range, (second, 2 * second));
    c.select(clips[0].id);
    expect(c.range, (0, second));
    expect(c.position.value, second - frame);
    c.stayInClip(false);
    c.seek(4 * second);
    expect(c.position.value, 4 * second);
  });

  test('a clip can be shown without the others', () {
    c.position.value = 0;
    c.addText('Hi');
    c.select(c.mainTrack.clips.first.id);
    final scene = sceneOf(c.project, c.timeline, onlyClip: c.selected!.$2.id);
    final shown = [
      for (final t in scene['videoTracks']! as List)
        for (final x in t as List) (x as Map)['id'],
    ];
    expect(shown, [c.selected!.$2.id]);
  });

  test('new clips go to the chosen track', () {
    c.addTrack(TrackKind.video);
    final layer = c.chosenTrack!;
    c.addTrack(TrackKind.video);
    c.chooseTrack(layer);
    c.position.value = second;
    c.addText('Hi');
    expect(c.selected!.$1.id, layer.id, reason: 'not the top one');
    // Another clip is chosen now, so the usual places are used again.
    expect(c.chosenTrack, isNull);
    c.copy();
    c.chooseTrack(c.selected!.$1);
    c.paste();
    expect(c.selected!.$1.id, layer.id);
    expect(spans(c.selected!.$1), [(1, 4), (4, 7)]);
    c.chooseTrack(c.mainTrack);
    expect(c.chosenTrack, isNull);
    final placed = c.timeline.tracks.firstWhere((t) => t.id == layer.id);
    expect(c.placeOf(placed), (1, 2));
    c.moveTrack(placed, 1);
    expect(c.placeOf(placed), (2, 2));
  });

  test('the only clip of the main track can go above it', () {
    for (final clip in c.mainTrack.clips.skip(1)) {
      c.edit('clip_delete', {'clipId': clip.id, 'ripple': true});
    }
    final clip = c.mainTrack.clips.single;
    c.select(clip.id);
    c.moveToOverlay();
    expect(c.mainTrack.clips, isEmpty);
    expect(c.selected!.$2.id, clip.id);
    c.moveClip(c.selected!.$2, c.selected!.$1, c.mainTrack, 0);
    expect(c.mainTrack.clips.single.id, clip.id);
    c.undo();
    expect(c.mainTrack.clips, isEmpty);
  });

  test('with an open selection, changes go to it and not to the clip', () {
    final clip = c.mainTrack.clips.first;
    c.select(clip.id);
    c.openAreas();
    expect(c.area, isNull);
    c.setShape({'shape': 'circle'});
    final first = c.area!.id;
    c.editGrade('grade_set', {'exposure': 1.0});
    c.applyLook(const Grade(props: {GradeProp.saturation: -1}));
    c.setProps({ClipProp.maskX: 0.2});
    c.toggleKeyframe(ClipProp.maskX);
    c.position.value = second ~/ 2;
    c.setProps({ClipProp.maskX: 0.4});
    c.fixProp(ClipProp.fxBlur, 0.5);
    // A new one, while the first stays as it is.
    c.chooseArea(null);
    c.setShape({'shape': 'people', 'inverted': true});
    expect(c.area!.id, isNot(first));
    expect(c.area!.mask.inverted, isTrue);
    Clip now() => c.mainTrack.clips.first;
    expect(now().areas, hasLength(2));
    final area = now().areas.first;
    expect(area.grade.props, {GradeProp.saturation: -1});
    expect(area.props[ClipProp.maskX]!.keys, hasLength(2));
    expect(area.props[ClipProp.fxBlur]!.fixed, 0.5);
    expect(now().grade.isNone, isTrue);
    expect(now().mask, isNull);
    expect(now().props, isEmpty);

    c.deleteArea();
    expect(c.area!.id, first);
    c.closeAreas();
    c.setProps({ClipProp.maskX: 0.1});
    c.setShape({'shape': 'line'});
    c.editGrade('grade_set', {'exposure': 1.0});
    expect(now().mask!.shape, MaskShape.line);
    expect(now().prop(ClipProp.maskX).fixed, 0.1);
    expect(now().grade[GradeProp.exposure], 1);
    expect(now().areas.single.toJson(), area.toJson());
  });

  test('a panel that closes leaves the touch of the next one alone', () {
    final (old, next) = (Object(), Object());
    c.useTouch(old, PreviewTouch.keyColor);
    c.useTouch(next, PreviewTouch.mask);
    c.releaseTouch(old);
    expect(c.touch.value, PreviewTouch.mask);
    c.releaseTouch(next);
    expect(c.touch.value, PreviewTouch.clip);
  });

  test('drawing makes one clip, and can be left without one', () {
    final before = c.project;
    c.startDrawing();
    expect(c.selected, isNull);
    c.beginStroke(const Offset(0.2, 0.2));
    c.continueStroke(const Offset(0.201, 0.2)); // Too close to matter.
    c.continueStroke(const Offset(0.3, 0.4));
    c.endStroke();
    expect(c.sketch.value!.single.points, hasLength(2));
    c.setDrawing(tool: DrawTool.star, fill: true);
    c.beginStroke(const Offset(0.5, 0.5));
    c.endStroke(); // Only touched: nothing to see.
    expect(c.sketch.value, hasLength(1));
    c.beginStroke(const Offset(0.5, 0.5));
    c.continueStroke(const Offset(0.6, 0.6));
    c.continueStroke(const Offset(0.7, 0.7));
    c.endStroke();
    expect(c.sketch.value!.last.points, [(0.5, 0.5), (0.7, 0.7)]);
    c.stopDrawing(kept: false);
    expect(c.project, same(before));
    c.startDrawing();
    c.stopDrawing(kept: true);
    expect(c.project, same(before));
    c.addShape(DrawTool.heart);
    final clip = c.selected!.$2;
    expect(clip.drawing!.strokes.single.tool, DrawTool.heart);
    expect(clip.prop(ClipProp.x).fixed, closeTo(0, 1e-9));
    final size = c.drawingSize(clip.drawing!);
    final t = c.timeline;
    // As wide as it is high on the screen.
    expect(size.width * t.width, closeTo(size.height * t.height, 3));
    c.drawOn(true);
    expect(c.selected!.$2.prop(ClipProp.drawn).keys, hasLength(2));
    c.drawOn(false);
    expect(c.selected!.$2.props.containsKey(ClipProp.drawn), isFalse);
  });

  test('everything starts at the frame on screen, not at the next one', () {
    // Nine tenths into frame 20.
    c.position.value = second * 209 ~/ 300;
    const shown = 20 * second ~/ 30;
    c.addText('Hi');
    expect(c.selected!.$2.start, shown);
    c.toggleKeyframe(ClipProp.scale);
    expect(c.keyframeHere(ClipProp.scale), isNotNull);
    c.toggleKeyframe(ClipProp.scale);
    expect(c.keyframeHere(ClipProp.scale), isNull);
    // The marker is for the selected clip, or else for the timeline.
    c.addMarker();
    expect(c.timeline.markers, isEmpty);
    expect(c.selected!.$2.shownMarkers.single.$2, shown);
    c.position.value = second;
    c.addMarker();
    c.position.value = second * 209 ~/ 300;
    expect(c.snap(second + 5, 'another', 10), second);
    c.select(null);
    c.addMarker();
    expect(c.timeline.markers.single.at, shown);
    c.split();
    expect(c.mainTrack.clips.first.end, shown);
  });

  test('speech becomes captions, and problems change nothing', () async {
    Object answer = [
      {'timeUs': 0, 'text': 'Hello'},
      {'timeUs': 400000, 'text': 'there.'},
      {'timeUs': 2000000, 'text': 'Bye'},
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('single_scene/engine'),
          (call) async => switch (call.method) {
            'speechLanguages' => ['en-US'],
            'startSpeech' =>
              answer is PlatformException ? throw answer : answer,
            _ => null,
          },
        );
    c.run([
      const CommandCall('media_add', {
        'kind': 'audio',
        'path': '/s',
        'name': 's',
        'durationTicks': 6 * second,
      }),
    ]);
    c.edit('clip_add', {
      'trackId': c.timeline.tracks
          .firstWhere((t) => t.kind == TrackKind.audio)
          .id,
      'mediaId': c.project.media.last.id,
    });
    await c.loadSpeechLanguages();
    expect(c.speechLanguages, ['en-US']);
    final before = c.project;
    answer = PlatformException(code: 'cancelled');
    final quiet = <String>[];
    final messages = c.messages.listen((m) => quiet.add(m.text));
    await c.captionSpeech('en-US');
    expect(c.project, same(before));
    answer = PlatformException(code: 'failed', message: 'busy');
    await c.captionSpeech('en-US');
    await pumpEventQueue();
    expect(quiet, ['Could not create captions: busy']);
    await messages.cancel();
    answer = [
      {'timeUs': 0, 'text': 'Hello'},
      {'timeUs': 400000, 'text': 'there.'},
      {'timeUs': 2000000, 'text': 'Bye'},
    ];
    await c.captionSpeech('en-US');
    expect(
      [
        for (final t in c.timeline.tracks)
          for (final k in t.clips) ?k.text?.text,
      ],
      ['Hello there.', 'Bye'],
    );
    c.undo();
    expect(c.project, same(before));
  });

  test('captions get a layer of their own, with one undo', () {
    final before = c.project;
    c.addCaptions([
      (start: 0, end: second, text: 'One'),
      (start: second, end: second + 1, text: 'Too short to show'),
      (start: 2 * second, end: 3 * second, text: 'Two'),
    ]);
    final layer = c.timeline.tracks.lastWhere((t) => t.clips.isNotEmpty);
    expect(spans(layer), [(0, 1), (2, 3)]);
    expect(layer.clips.last.text!.text, 'Two');
    expect(layer.clips.last.valueAt(ClipProp.y, 2 * second), 0.32);
    c.undo();
    expect(c.project, same(before));
  });

  test('one text style can be used on all, with one undo', () {
    c.addText('A');
    c.edit('text_set', {
      'clipId': c.selected!.$2.id,
      'color': '#FFCC00',
      'size': 0.1,
    });
    final style = c.selected!.$2.text!;
    c.addText('B');
    c.edit('text_set', {'clipId': c.selected!.$2.id, 'background': '#000000'});
    final before = c.project;
    c.styleAllText(style);
    final other = c.selected!.$2.text!;
    expect((other.text, other.color, other.size), ('B', '#FFCC00', 0.1));
    expect(other.background, isNull);
    c.undo();
    expect(c.project, same(before));
  });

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

  test('adjustments are pasted onto the marked clips as one step', () {
    final [first, second, ...] = c.mainTrack.clips;
    c.edit('grade_set', {'clipId': first.id, 'exposure': 1.0});
    c.edit('clip_set', {'clipId': first.id, 'fxGrain': 0.5});
    c.select(first.id);
    c.copy();
    expect(c.copiedClip!.id, first.id);
    // Marking the copied clip too does no harm.
    c.startMarking();
    c.toggleMarked(second.id);
    final before = c.project;
    c.pasteLook({LookPart.colour});
    final pasted = c.mainTrack.clips[1];
    expect(pasted.grade.props, {GradeProp.exposure: 1});
    expect(pasted.props, second.props);
    c.undo();
    expect(c.project, same(before));
    // The adjustments that the copied clip has now are used.
    c.stopMarking();
    c.edit('grade_reset', {'clipId': first.id});
    c.select(second.id);
    c.pasteLook({LookPart.colour, LookPart.effects});
    expect(c.mainTrack.clips[1].grade.isNone, isTrue);
    expect(c.mainTrack.clips[1].prop(ClipProp.fxGrain).fixed, 0.5);
    c.edit('clip_delete', {'clipId': first.id, 'ripple': true});
    expect(c.copiedClip, isNull);
  });

  test('pasting a clip that was deleted explains why', () async {
    final id = c.mainTrack.clips.first.id;
    c.select(id);
    c.copy();
    c.edit('clip_delete', {'clipId': id, 'ripple': true});
    final message = c.messages.first;
    c.paste();
    expect((await message).text, contains('no longer exists'));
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

  test(
    'a voice-over lands where recording began, silently, one undo',
    () async {
      final calls = <String>[];
      final scenes = <Map<Object?, Object?>>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('single_scene/engine'),
        (call) async {
          calls.add(call.method);
          if (call.method == 'setScene') {
            scenes.add((call.arguments as Map)['scene'] as Map);
          }
          return switch (call.method) {
            'openPreview' => 1,
            'startVoice' => true,
            'stopVoice' => (File(
              '${dir.path}/v.m4a',
            )..writeAsStringSync('v')).path,
            'probe' => {
              'kind': 'audio',
              'durationUs': 2000000,
              'width': 0,
              'height': 0,
              'hasAudio': true,
            },
            _ => null,
          };
        },
      );
      await c.resume();
      c.position.value = second;
      final before = c.project;
      await c.startVoice();
      expect(c.recording, isTrue);
      expect(calls.last, 'play');
      expect(scenes.last['audioClips'], isEmpty);
      c.position.value = 3 * second; // It played on meanwhile.
      await c.stopVoice();
      final track = c.timeline.tracks.firstWhere(
        (t) => t.kind == TrackKind.audio,
      );
      expect(spans(track), [(1, 3)]);
      expect(File(c.project.media.last.path).readAsStringSync(), 'v');
      expect(scenes.last['audioClips'], hasLength(1));

      // The place is taken, so the next one gets its own track.
      c.position.value = 2 * second;
      await c.startVoice();
      await c.stopVoice();
      expect(spans(c.timeline.tracks.last), [(2, 4)]);
      c.undo();
      c.undo();
      expect(c.project.timelines, before.timelines);
      expect(c.project.media, hasLength(before.media.length + 2));
    },
  );

  test('extracted sound is pasted as sound', () {
    final media = c
        .run([
          const CommandCall('media_add', {
            'kind': 'video',
            'path': '/loud',
            'name': 'loud',
            'durationTicks': second,
            'hasAudio': true,
          }),
        ])!
        .createdIds
        .single;
    final id = c
        .edit('clip_add', {'trackId': c.mainTrack.id, 'mediaId': media})!
        .createdIds
        .single;
    c.edit('clip_extract_audio', {'clipId': id});
    Iterable<Clip> sounds() => c.timeline.tracks
        .where((t) => t.kind == TrackKind.audio)
        .expand((t) => t.clips);
    final video = spans(c.mainTrack);
    c.select(sounds().single.id);
    c.copy();
    c.position.value = 0;
    c.paste();
    expect(sounds(), hasLength(2));
    expect(spans(c.mainTrack), video);
  });

  test('marked clips are deleted together, in one undo step', () {
    final before = c.project;
    final ids = [for (final k in c.mainTrack.clips) k.id];
    c.select(ids[0]);
    c.startMarking();
    c.toggleMarked(ids[2]);
    c.toggleMarked(ids[1]);
    c.toggleMarked(ids[1]);
    expect(c.marked, {ids[0], ids[2]});
    c.editMarked('clip_delete');
    expect(spans(c.mainTrack), [(0, 2)]);
    expect(c.marked, isEmpty);
    c.undo();
    expect(c.project, same(before));
  });

  test('marked layers move together, one undo step, never before 0', () {
    c.position.value = second;
    c.addText('A');
    c.position.value = 4 * second;
    c.addText('B');
    final track = c.selected!.$1;
    expect(spans(track), [(1, 4), (4, 7)]);
    final before = c.project;
    List<(double, double)> now() =>
        spans(c.timeline.tracks.firstWhere((t) => t.id == track.id));
    c.startMarking();
    c.toggleMarked(track.clips.first.id);
    expect(c.canMoveMarked, isTrue);
    c.dragMarked(second); // They touch, so the order of moving matters.
    c.dropMarked();
    expect(now(), [(2, 5), (5, 8)]);
    c.dragMarked(-9 * second);
    expect(c.markedShift, -2 * second);
    c.dropMarked();
    expect(now(), [(0, 3), (3, 6)]);
    c.undo();
    c.undo();
    expect(c.project, same(before));
    c.toggleMarked(c.mainTrack.clips.first.id);
    expect(c.canMoveMarked, isFalse);
  });

  test('sliding stays within what the neighbours can give', () {
    final clip = c.mainTrack.clips[1];
    final (first, last) = slideLimits(
      c.mainTrack,
      clip,
      (k) => c.project.mediaById(k.mediaId),
      c.timeline.frameRate,
    )!;
    // The next clip starts at the start of its media, so it cannot grow.
    expect(first, second);
    expect(last, 4 * second - second ~/ 30);
    c.slide(clip, last, 'g');
    expect(c.mainTrack.clips[1].start, last);
    expect(c.timeline.duration, 6 * second);
    c.slide(c.mainTrack.clips[1], first, 'g');
    expect(spans(c.mainTrack), [(0, 1), (1, 3), (3, 6)]);
    expect(
      slideLimits(
        c.mainTrack,
        c.mainTrack.clips.first,
        (k) => c.project.mediaById(k.mediaId),
        c.timeline.frameRate,
      ),
      isNull,
    );
  });

  test('all pictures fill a new shape in one step', () {
    final wide = c
        .run([
          const CommandCall('media_add', {
            'kind': 'video',
            'path': '/w',
            'name': 'w',
            'durationTicks': 10 * second,
            'width': 1920,
            'height': 1080,
          }),
        ])!
        .createdIds
        .single;
    c
      ..edit('clip_add', {'trackId': c.mainTrack.id, 'mediaId': wide})
      ..edit('clip_add', {'trackId': c.mainTrack.id, 'mediaId': wide})
      ..edit('timeline_set_format', {'width': 1080, 'height': 1920})
      ..select(c.mainTrack.clips.last.id)
      ..position.value = c.mainTrack.clips.last.start
      ..toggleKeyframe(ClipProp.scale);
    expect(c.keyframeHere(ClipProp.scale), isNotNull);
    double scale(int i) => c.mainTrack.clips[i].valueAt(
      ClipProp.scale,
      c.mainTrack.clips[i].start,
    );
    final before = c.project;
    c.fitAll(cover: true);
    expect(scale(3), closeTo(16 / 9 * 16 / 9, 1e-6));
    expect(scale(4), 1); // It has a keyframe.
    c.undo();
    expect(c.project, same(before));
  });

  test('easing applies to every keyframe at the playhead', () {
    c.select(c.mainTrack.clips.first.id);
    expect(c.easingHere, isNull);
    c.toggleKeyframe(ClipProp.x);
    c.toggleKeyframe(ClipProp.scale);
    c.setEasing(Easing.hold);
    expect(c.easingHere, Easing.hold);
    expect(c.keyframeHere(ClipProp.x)!.easing, Easing.hold);
    c.undo();
    expect(c.easingHere, Easing.linear);
  });

  test('looks replace the whole grade, and saved ones outlive the editor', () {
    c.select(c.mainTrack.clips.first.id);
    c.editGrade('grade_set', {'exposure': 1});
    for (final look in builtInLooks) {
      c.applyLook(look.grade);
      expect(c.selected!.$2.grade.toJson(), look.grade.toJson());
    }
    c.undo();
    expect(
      c.selected!.$2.grade.toJson(),
      builtInLooks[builtInLooks.length - 2].grade.toJson(),
    );
  });

  test('saved text styles are kept for every project', () async {
    c.addText('First');
    c.edit('text_set', {
      'clipId': c.selected!.$2.id,
      'color': '#123456',
      'shadowBlur': 0.5,
      'motionOut': 'fade',
      'motionOutLength': 2,
    });
    final style = c.selected!.$2.text!;
    await c.saveTextStyle('Mine', const TextContent('other'));
    await c.saveTextStyle('Mine', style);
    final store = ProjectStore(dir);
    final [saved] = await store.loadTextStyles();
    expect(saved.look.style, style.style);
    expect(await store.list(), hasLength(1));
    // A font of this project is not known in others.
    await c.saveTextStyle(
      'Font',
      TextContent.fromJson({...style.toJson(), 'fontId': 'own'}),
    );
    expect(c.textStyles.last.look.fontId, isNull);
    await c.deleteTextStyle(c.textStyles.first);
    await c.deleteTextStyle(c.textStyles.single);
    expect(await store.loadTextStyles(), isEmpty);
    for (final style in builtInTextStyles) {
      expect(style.look.problem, isNull, reason: style.name);
      expect(
        SavedTextStyle.fromJson(style.toJson()).look.style,
        style.look.style,
      );
    }
  });

  test('saved looks are kept for every project', () async {
    await c.saveLook(Look('Mine', builtInLooks.first.grade));
    await c.saveLook(Look('Mine', builtInLooks.last.grade));
    final store = ProjectStore(dir);
    final [look] = await store.loadLooks();
    expect(look.grade.toJson(), builtInLooks.last.grade.toJson());
    expect(await store.list(), hasLength(1));
    await c.deleteLook(c.savedLooks.single);
    expect(await store.loadLooks(), isEmpty);
  });
}
