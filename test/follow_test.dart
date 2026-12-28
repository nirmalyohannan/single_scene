import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart' hide Easing;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/editor_controller.dart';
import 'package:single_scene/editor/follow.dart';
import 'package:single_scene/editor/follow_panels.dart';
import 'package:single_scene/editor/placement.dart';
import 'package:single_scene/engine/media_engine.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const second = ticksPerSecond;
  late Directory dir;
  late EditorController c;
  late String object, camera;
  var inWidgets = false;
  final calls = <MethodCall>[];

  /// Where the thing is in the picture at a time in seconds, and whether it is
  /// seen.
  late (Rect, bool) Function(double at) thing;

  setUp(() async {
    calls.clear();
    thing = (at) => (
      Rect.fromCenter(
        center: Offset(0.3 + 0.1 * at, 0.5),
        width: 0.1,
        height: 0.2,
      ),
      true,
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('single_scene/engine'),
      (call) async {
        calls.add(call);
        final times = switch (call.arguments) {
          {'timesUs': final Int64List all} => [for (final t in all) t / 1e6],
          _ => const <double>[],
        };
        return switch (call.method) {
          'objectPlaces' => Float64List.fromList([
            for (final t in times)
              if (thing(t) case (final box, final seen))
                ...seen
                    ? [
                        box.center.dx, box.center.dy, //
                        box.left, box.top, box.right, box.bottom, 1.0,
                      ]
                    : List.filled(7, 0.0),
          ]),
          // The camera moves to the right and turns, so all else goes left.
          'scenePlaces' => Float64List.fromList([
            for (final t in times) ...[
              (call.arguments as Map)['x'] as double,
              0.5 - 0.05 * (t - times.first),
              1 + 0.5 * (t - times.first),
              30 * (t - times.first),
              1.0,
            ],
          ]),
          'steadyZoom' => 1.25,
          _ => null,
        };
      },
    );
    dir = await Directory.systemTemp.createTemp('follow_test');
    final store = ProjectStore(Directory('${dir.path}/app'));
    c = EditorController(await store.create('P'), store, MediaEngine());
    final media = c
        .run([
          const CommandCall('media_add', {
            'kind': 'video',
            'path': '/a',
            'name': 'a',
            'durationTicks': 10 * second,
            'width': 1920,
            'height': 1080,
          }),
        ])!
        .createdIds
        .single;
    c
      ..edit('clip_add', {
        'trackId': c.mainTrack.id,
        'mediaId': media,
        'sourceInFrame': 0,
        'durationFrames': 120,
      })
      ..edit('text_add', {
        'text': 'Hi',
        'startFrame': 30,
        'durationFrames': 60,
      });
    String found(String kind) => c
        .run([
          CommandCall('finding_add', {
            'kind': kind,
            'mediaId': media,
            'path': '/$kind',
            'name': kind,
            'fromTicks': 0,
            'toTicks': 10 * second,
          }),
        ])!
        .createdIds
        .single;
    object = found('object');
    camera = found('camera');
  });
  tearDown(() async {
    // What a widget test saved belongs to its own time, which has ended.
    if (!inWidgets) await c.suspend();
    inWidgets = false;
    c.dispose();
    await dir.delete(recursive: true);
  });

  Clip video() => c.mainTrack.clips.first;
  Clip text() => c.timeline.tracks.last.clips.single;
  Finding finding(String id) =>
      c.project.findings.firstWhere((f) => f.id == id);
  Follower follower() => Follower(c.engine, c.project, c.timeline);

  /// Where a place of the picture is in the frame, in parts of it.
  Offset shown(Offset at, int ticks) {
    final clip = video();
    final p = Placement.of(
      clip,
      c.project.mediaById(clip.mediaId),
      c.timeline,
      ticks,
    );
    final x = (at.dx - clip.crop.left) / clip.crop.width;
    return Offset(
      p.centre.dx + ((clip.flipX ? 1 - x : x) - 0.5) * p.size.width,
      p.centre.dy + (at.dy - 0.5) * p.size.height,
    );
  }

  test('text goes along with an object at the same distance', () async {
    c
      ..edit('clip_set', {
        'clipId': video().id,
        'scale': 2,
        'flipX': true,
        'cropLeft': 0.2,
      })
      ..edit('clip_set', {'clipId': text().id, 'x': 0.1, 'y': -0.2});
    final at = 2 * second;
    c.run(
      await follower().attachToObject(text(), video(), finding(object), at: at),
    );
    Offset away(int ticks) =>
        Offset(
          text().valueAt(ClipProp.x, ticks),
          text().valueAt(ClipProp.y, ticks),
        ) -
        shown(thing(ticks / second).$1.center, ticks);
    expect(text().valueAt(ClipProp.x, at), closeTo(0.1, 1e-3));
    expect(text().valueAt(ClipProp.y, at), closeTo(-0.2, 1e-3));
    for (final t in [1.0, 1.7, 2.5, 2.9]) {
      final now = away((t * second).round());
      expect((now - away(at)).distance, lessThan(0.002), reason: '$t');
    }
    // An even movement needs only its ends.
    expect(text().prop(ClipProp.x).keys, hasLength(2));
    expect(text().prop(ClipProp.y).moves, isFalse);
    expect(text().prop(ClipProp.scale).moves, isFalse);
  });

  test('text grows with what it is attached to', () async {
    thing = (at) => (
      Rect.fromCenter(
        center: const Offset(0.5, 0.5),
        width: 0.1 * at,
        height: 0.1 * at,
      ),
      true,
    );
    c.edit('clip_set', {'clipId': text().id, 'x': 0.1, 'scale': 0.5});
    c.run(
      await follower().attachToObject(
        text(),
        video(),
        finding(object),
        at: second,
        sized: true,
      ),
    );
    expect(text().valueAt(ClipProp.scale, 2 * second), closeTo(1, 0.02));
    expect(text().valueAt(ClipProp.x, 2 * second), closeTo(0.2, 0.004));
  });

  test('an object that is lost leaves the text where it was', () async {
    thing = (at) => (
      Rect.fromCenter(center: Offset(0.2 * at, 0.5), width: 0.1, height: 0.1),
      at < 2,
    );
    c.run(
      await follower().attachToObject(
        text(),
        video(),
        finding(object),
        at: second,
      ),
    );
    final last = text().valueAt(ClipProp.x, (1.99 * second).round());
    expect(last, greaterThan(0.1));
    expect(
      text().valueAt(ClipProp.x, (2.9 * second).round()),
      closeTo(last, 0.01),
    );
    thing = (_) => (Rect.zero, false);
    await expectLater(
      follower().attachToObject(text(), video(), finding(object), at: 0),
      throwsA(isA<EditException>()),
    );
  });

  test('text stays at a place of the scene, and turns with it', () async {
    c.edit('clip_set', {'clipId': text().id, 'x': 0.2, 'scale': 0.5});
    c.run(
      await follower().attachToScene(
        text(),
        video(),
        finding(camera),
        at: second,
      ),
    );
    final asked =
        calls.lastWhere((x) => x.method == 'scenePlaces').arguments as Map;
    expect(asked['x'], closeTo(0.7, 1e-6));
    expect(asked['atUs'], 1000000);
    final then = 2 * second;
    expect(text().valueAt(ClipProp.x, then), closeTo(0.2, 1e-3));
    expect(
      text().valueAt(ClipProp.y, then) + 0.5,
      closeTo(shown(const Offset(0, 0.45), then).dy, 1e-3),
    );
    expect(text().valueAt(ClipProp.scale, then), closeTo(0.75, 0.01));
    expect(text().valueAt(ClipProp.rotation, then), closeTo(30, 0.2));
  });

  test('something stays in the middle, and no edge is seen', () async {
    // Goes further to the right than the picture can.
    thing = (at) => (
      Rect.fromCenter(
        center: Offset(min(1, 0.4 + 0.2 * at), 0.5),
        width: 0.1,
        height: 0.2,
      ),
      true,
    );
    for (final closeness in [1.0, 1.7]) {
      c.run(
        await follower().keepInMiddle(
          video(),
          finding(object),
          closeness: closeness,
        ),
      );
      expect(shown(thing(0.5).$1.center, second ~/ 2).dx, closeTo(0.5, 0.02));
      for (var f = 0; f < 120; f++) {
        final ticks = c.timeline.frameRate.toTicks(f);
        expect(shown(Offset.zero, ticks).dx, lessThan(0.002));
        expect(shown(Offset.zero, ticks).dy, lessThan(0.002));
        expect(shown(const Offset(1, 1), ticks).dx, greaterThan(0.998));
        expect(shown(const Offset(1, 1), ticks).dy, greaterThan(0.998));
      }
    }
  });

  test('a face is covered at every moment', () async {
    thing = (at) => (
      Rect.fromCenter(
        center: Offset(0.5 + 0.3 * sin(at * 5), 0.5 + 0.1 * cos(at * 3)),
        width: 0.08 + 0.02 * at,
        height: 0.15,
      ),
      at < 1 || at > 1.4,
    );
    c.edit('clip_set', {'clipId': video().id, 'flipX': true, 'cropLeft': 0.1});
    final before = c.project;
    c.run(
      await hideObject(
        c,
        c.timeline.id,
        video().id,
        finding(object),
        round: false,
        hiding: Hiding.pixels,
        group: 'g',
      ),
      group: 'g',
    );
    final area = video().areas.single;
    expect(area.props[ClipProp.fxPixels]!.fixed, greaterThan(0.5));
    final looking = video().lookingLike(area);
    const view = Size(1080, 1920);
    for (var f = 0; f < 120; f++) {
      final ticks = c.timeline.frameRate.toTicks(f);
      final (box, seen) = thing(ticks / second);
      if (!seen) continue;
      final cover = Placement.of(
        video(),
        c.project.mediaById(video().mediaId),
        c.timeline,
        ticks,
      ).maskEdge(looking, ticks, view);
      for (final corner in [
        box.topLeft,
        box.topRight,
        box.bottomLeft,
        box.bottomRight,
      ]) {
        final at = shown(corner, ticks);
        expect(
          cover.contains(Offset(at.dx * view.width, at.dy * view.height)),
          isTrue,
          reason: 'frame $f, $corner',
        );
      }
    }
    c.undo();
    expect(c.project.toJson(), before.toJson(), reason: 'one step');
  });

  test('touches go to the video below, which is shown as filmed', () async {
    c.edit('clip_steady', {'clipId': video().id, 'cameraId': camera});
    Object? steady({bool on = true}) =>
        (((sceneOf(c.project, c.timeline, steady: on)['videoTracks']! as List)
                        .first
                    as List)
                .single
            as Map)['steady'];
    expect(steady(), {
      'camera': {'path': '/camera', 'offsetUs': 0},
      'strength': 0.5,
      'still': false,
    });
    expect(steady(on: false), isNull);
    c
      ..select(text().id)
      ..position.value = 2 * second;
    expect(c.touched!.$2.id, text().id);
    c.touchesBelow = true;
    expect(c.touched!.$2.id, video().id);
    c.position.value = 0;
    expect(c.touched!.$2.id, video().id);
    c.touchesBelow = false;
    expect(c.touched!.$2.id, text().id);
  });

  Future<void> show(WidgetTester t, Widget panel) async {
    inWidgets = true;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SizedBox(height: 500, child: panel)),
      ),
    );
    await t.pumpAndSettle();
  }

  /// Closes the panel and lets the project be saved.
  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
  }

  /// Files are written outside of the test's own time.
  Future<void> tapAndWait(WidgetTester t, String label) async {
    await t.tap(find.text(label));
    for (var i = 0; i < 6; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.pumpAndSettle();
  }

  testWidgets('a clip becomes steady with a panel', (t) async {
    c.select(video().id);
    await show(t, SteadyPanel(controller: c));
    await tapAndWait(t, 'Make it steady');
    expect(video().steady!.cameraId, camera, reason: 'known already');
    expect(find.textContaining('20%'), findsOneWidget);
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    expect(video().steady!.still, isTrue);
    await t.drag(find.byType(Slider), const Offset(80, 0));
    await t.pumpAndSettle();
    expect(video().steady!.strength, greaterThan(0.5));
    c.undo();
    await t.pumpAndSettle();
    expect(video().steady!.strength, 0.5, reason: 'a drag is one step');
    await t.tap(find.text('As filmed'));
    await t.pumpAndSettle();
    expect(video().steady, isNull);
    expect(find.text('Make it steady'), findsOneWidget);
    await close(t);
  });

  testWidgets('text is attached to the scene with a panel', (t) async {
    c
      ..select(text().id)
      ..position.value = 0;
    await show(t, FollowPanel(controller: c, use: FollowUse.attach));
    await tapAndWait(t, 'A place in the scene');
    expect(text().prop(ClipProp.y).moves, isTrue);
    expect(c.touched!.$2.id, video().id);
    await close(t);
    expect(c.touched!.$2.id, text().id, reason: 'the panel is gone');
  });

  testWidgets('a known object is hidden with a panel', (t) async {
    c.select(video().id);
    await show(t, FollowPanel(controller: c, use: FollowUse.hide));
    expect(c.touch.value, PreviewTouch.object);
    await t.tap(find.text('Pixels'));
    await t.pumpAndSettle();
    await tapAndWait(t, 'object');
    final area = video().areas.single;
    expect(area.props, contains(ClipProp.fxPixels));
    expect(area.props[ClipProp.maskX]!.moves, isTrue);
    await close(t);
    expect(c.touch.value, PreviewTouch.clip);
  });

  test('points on a line are left out', () {
    final line = [for (var i = 0; i < 50; i++) (i, i * 0.1)];
    expect(thinned(line, 0.01), [line.first, line.last]);
    final wave = [for (var i = 0; i < 200; i++) (i, sin(i / 15))];
    final few = thinned(wave, 0.01);
    expect(few.length, lessThan(60));
    final path = Animated.keyed([
      for (final (at, v) in few) Keyframe(at, v, Easing.linear),
    ]);
    for (final (at, v) in wave) {
      expect(path.valueAt(at), closeTo(v, 0.0101));
    }
    expect(calmed([null, 1, null, null, 5], 0), [1, 1, 1, 1, 5]);
    final still = calmed([
      for (var i = 0; i < 40; i++) i.isEven ? 1.0 : 0.0,
    ], 4);
    expect(still[20], closeTo(0.5, 0.05));
  });
}
