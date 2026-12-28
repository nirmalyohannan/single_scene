import 'dart:async';
import 'dart:ui' show ImageByteFormat, PictureRecorder;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/engine/samples.dart';
import 'package:single_scene/grading/looks.dart';
import 'package:single_scene/widgets/sample_card.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final asked = <Map<Object?, Object?>>[];
  var works = true;

  setUp(() {
    asked.clear();
    works = true;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('single_scene/engine'),
      (call) async {
        if (call.method != 'stills') return null;
        final arguments = call.arguments as Map;
        asked.add(arguments);
        if (!works) throw PlatformException(code: 'failed');
        return [
          for (var i = 0; i < (arguments['timesUs'] as List).length; i++)
            Uint8List.fromList([asked.length, i]),
        ];
      },
    );
  });

  Future<void> changed(Samples samples) {
    final done = Completer<void>();
    samples.addListener(done.complete);
    return done.future;
  }

  test('all looks are made at once and only once', () async {
    final samples = Samples(MediaEngine());
    for (final look in builtInLooks) {
      expect(samples.look(look.grade), isNull);
    }
    await changed(samples);
    for (final (i, look) in builtInLooks.indexed) {
      expect(samples.look(look.grade), [1, i]);
    }
    expect(asked, hasLength(1));
  });

  test('every effect has a picture', () async {
    final samples = Samples(MediaEngine());
    final effects = ClipProp.values.where((p) => p.isEffect);
    for (final p in effects) {
      expect(samples.effect(p), isNull);
    }
    await changed(samples);
    expect(effects.map(samples.effect), everyElement(isNotNull));
    expect(asked, hasLength(1));
  });

  test(
    'blending and shapes have pictures, for a mask and for an area',
    () async {
      final samples = Samples(MediaEngine());
      expect(samples.blend(Blend.multiply), isNull);
      await changed(samples);
      expect(Blend.values.map(samples.blend), everyElement(isNotNull));
      for (final area in [false, true]) {
        final next = Samples(MediaEngine());
        Uint8List? heart() =>
            next.shape(MaskShape.free, drawn: DrawTool.heart, area: area);
        expect(heart(), isNull);
        await changed(next);
        expect(heart(), isNotNull);
        for (final s in [
          MaskShape.circle,
          MaskShape.rectangle,
          MaskShape.line,
          MaskShape.band,
        ]) {
          expect(next.shape(s, area: area), isNotNull);
        }
      }
    },
  );

  test('every transition and every motion of words has a film', () async {
    final samples = Samples(MediaEngine());
    List<Film?> all() => [
      for (final kind in [null, ...TransitionKind.values])
        samples.transition(kind),
      for (final motion in TextMotion.values)
        for (final leaving in [false, true])
          samples.words(motion, leaving: leaving),
    ];
    final count = all().length;
    while (all().contains(null)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    for (final film in all()) {
      expect(film!.still, lessThan(film.frames.length));
    }
    // Each was made once.
    expect(asked, hasLength(count));
  });

  testWidgets('films are only made for cards near the screen', (t) async {
    final wanted = <int>{};
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SampleCards([
            for (var i = 0; i < 60; i++)
              SampleCard(
                '$i',
                film: () {
                  wanted.add(i);
                  return null;
                },
                onTap: () {},
              ),
          ]),
        ),
      ),
    );
    expect(wanted, contains(0));
    expect(wanted, isNot(contains(50)));
    await t.drag(find.byType(SampleCards), const Offset(-4400, 0));
    await t.pump();
    expect(wanted, contains(50));
  });

  test('without the engine there are no pictures and no errors', () async {
    works = false;
    final printed = debugPrint;
    final failed = Completer<void>();
    debugPrint = (_, {wrapWidth}) => failed.complete();
    final samples = Samples(MediaEngine());
    samples.look(builtInLooks.first.grade);
    await failed.future;
    debugPrint = printed;
    expect(samples.look(builtInLooks.first.grade), isNull);
  });

  test('every camera log has its card', () async {
    for (final log in CameraLog.values) {
      expect(
        (await rootBundle.load(Samples.logPhoto(log))).lengthInBytes,
        isPositive,
      );
    }
  });

  testWidgets('the selected card is in view, and cards can be read out', (
    t,
  ) async {
    final done = <String>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SampleCards([
            for (var i = 0; i < 30; i++)
              SampleCard(
                'Card $i',
                selected: i == 20,
                onTap: () => done.add('tap $i'),
                onDelete: i == 21 ? () => done.add('delete $i') : null,
              ),
          ]),
        ),
      ),
    );
    expect(find.text('Card 0'), findsNothing);
    expect(
      t.getSemantics(find.text('Card 20')),
      isSemantics(
        label: 'Card 20',
        isButton: true,
        isSelected: true,
        hasTapAction: true,
      ),
    );
    await t.tap(find.text('Card 20'));
    await t.tap(find.byTooltip('Delete Card 21'));
    expect(done, ['tap 20', 'delete 21']);
  });

  Future<Uint8List> dot(WidgetTester t, Color color) async =>
      (await t.runAsync(() async {
        final recorder = PictureRecorder();
        Canvas(recorder).drawColor(color, BlendMode.src);
        final image = await recorder.endRecording().toImage(2, 2);
        final png = await image.toByteData(format: ImageByteFormat.png);
        return Uint8List.sublistView(png!);
      }))!;

  for (final calm in [false, true]) {
    testWidgets(calm ? 'a film stands still if asked' : 'a film moves', (
      t,
    ) async {
      final frames = [
        for (var i = 0; i < 15; i++) await dot(t, Color(0xFF000000 + i)),
      ];
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: calm),
              child: Scaffold(
                body: SampleCards([
                  SampleCard('Film', film: () => Film(frames, 4), onTap: () {}),
                ]),
              ),
            ),
          ),
        ),
      );
      int shown() => frames.indexOf(
        (t.widget<Image>(find.byType(Image)).image as MemoryImage).bytes,
      );
      final seen = <int>{};
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 70));
        seen.add(shown());
      }
      expect(seen, calm ? {4} : hasLength(greaterThan(12)));
      await t.pumpWidget(const SizedBox());
    });
  }
}
