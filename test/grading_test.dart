import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/grading/auto_grade.dart';
import 'package:single_scene/grading/color_wheel.dart';
import 'package:single_scene/grading/curve_editor.dart';
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/grading/scopes.dart';
import 'package:single_scene/grading/style_match.dart';

void main() {
  test('a wheel point turns into channels and back', () {
    final red = pointToWheel(const Offset(0.5, 0), 0);
    expect(red.red, closeTo(0.5, 1e-9));
    expect(red.green, closeTo(-0.25, 1e-9));
    expect(red.blue, closeTo(-0.25, 1e-9));
    final (point, level) = wheelToPoint(
      pointToWheel(const Offset(0.2, -0.4), 0.3),
    );
    expect(point.dx, closeTo(0.2, 1e-9));
    expect(point.dy, closeTo(-0.4, 1e-9));
    expect(level, closeTo(0.3, 1e-9));
  });

  test('curve points cannot pass each other', () {
    const points = [(0.0, 0.0), (0.5, 0.5), (1.0, 1.0)];
    final moved = movePoint(points, 1, const Offset(3, 2));
    expect(moved[1].$1, lessThan(1));
    expect(moved[1].$2, 1);
    expect(Grade(curves: {CurveChannel.red: moved}).problem, isNull);
  });

  ScopePixels plain(int r, int g, int b) => ScopePixels(
    30,
    20,
    Uint8List.fromList([
      for (var i = 0; i < 600; i++) ...[r, g, b, 255],
    ]),
  );
  // Where the scope has light in one channel.
  List<(int, int)> lit(Uint8List image, int channel) => [
    for (var y = 0; y < scopeHeight; y++)
      for (var x = 0; x < scopeWidth; x++)
        if (image[(y * scopeWidth + x) * 4 + channel] > 0) (x, y),
  ];

  test('the histogram puts each channel at its level', () {
    final image = scopeImage(Scope.histogram, plain(200, 100, 50));
    expect({for (final (x, _) in lit(image, 0)) x}, {200});
    expect({for (final (x, _) in lit(image, 1)) x}, {100});
    expect({for (final (x, _) in lit(image, 2)) x}, {50});
  });

  test('white is at the top of the waveform and black at the bottom', () {
    final white = scopeImage(Scope.waveform, plain(255, 255, 255));
    final black = scopeImage(Scope.waveform, plain(0, 0, 0));
    expect({for (final (_, y) in lit(white, 0)) y}, {0});
    expect({for (final (_, y) in lit(black, 0)) y}, {scopeHeight - 1});
  });

  test('the parade shows red, green and blue side by side', () {
    final image = scopeImage(Scope.parade, plain(255, 255, 255));
    expect(lit(image, 0).every((p) => p.$1 < 86), isTrue);
    expect(lit(image, 2).every((p) => p.$1 >= 170), isTrue);
  });

  test('grey is in the middle of the vectorscope, red is above it', () {
    final [grey] = lit(scopeImage(Scope.vectorscope, plain(90, 90, 90)), 0);
    expect(grey, (scopeWidth ~/ 2, scopeHeight ~/ 2));
    final [red] = lit(scopeImage(Scope.vectorscope, plain(255, 0, 0)), 0);
    expect(red.$2, lessThan(4));
    expect(red.$1, lessThan(scopeWidth ~/ 2));
  });

  testWidgets('a wheel in a scrolling row follows a sideways drag', (t) async {
    var value = const Rgb();
    var starts = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 200,
            child: StatefulBuilder(
              builder: (context, setState) => ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (var i = 0; i < 9; i++)
                    ColorWheel(
                      label: 'W$i',
                      value: i == 0 ? value : const Rgb(),
                      onStart: () => starts++,
                      onChanged: (v) => setState(() => value = v),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final wheel = find.byType(ColorWheel).first;
    final before = t.getCenter(wheel);
    await t.drag(wheel, const Offset(40, 0));
    await t.pump();
    expect(value.red, greaterThan(0.1));
    expect(starts, 1);
    expect(t.getCenter(wheel), before);
  });

  group('auto', () {
    ScopePixels ramp(double low, double high, List<double> light) =>
        ScopePixels(
          64,
          64,
          Uint8List.fromList([
            for (var i = 0; i < 4096; i++) ...[
              for (final l in light)
                ((low + (high - low) * i / 4095) * l * 255).round().clamp(
                  0,
                  255,
                ),
              255,
            ],
          ]),
        );

    test('good footage is left almost alone', () {
      final props = autoGrade([
        ramp(0.02, 0.95, [1, 1, 1]),
      ]);
      expect(
        props.values.every((v) => v.abs() < 0.1),
        isTrue,
        reason: '$props',
      );
    });

    test('dark, flat and yellow footage is corrected', () {
      final props = autoGrade([
        ramp(0.15, 0.5, [1, 0.95, 0.8]),
      ]);
      expect(props[GradeProp.exposure], greaterThan(0.5));
      expect(props[GradeProp.blacks], lessThan(-0.2));
      expect(props[GradeProp.temperature], lessThan(-0.1));
      var grade = Grade.none;
      props.forEach((p, v) => grade = grade.withProp(p, v));
      expect(grade.problem, isNull);
    });

    test('a black or plain picture gives nothing to go by', () {
      expect(
        autoGrade([
          ramp(0, 0, [1, 1, 1]),
        ]),
        isEmpty,
      );
      expect(
        autoGrade([
          ramp(0.5, 0.5, [1, 0, 0]),
        ]),
        isEmpty,
      );
      expect(autoGrade([]), isEmpty);
    });
  });

  group('matching a photo', () {
    // Not a real picture, but with greys, skin, sky and plants at every light.
    final scene = ScopePixels(
      40,
      30,
      Uint8List.fromList([
        for (var i = 0; i < 1200; i++)
          for (final v in switch (i % 4) {
            0 => const [1.0, 1.0, 1.0],
            1 => const [1.0, 0.78, 0.62],
            2 => const [0.6, 0.8, 1.0],
            _ => const [0.6, 0.9, 0.5],
          }.followedBy(const [255.0]))
            v == 255 ? 255 : (v * (10 + 235 * i / 1199)).round(),
      ]),
    );
    ScopePixels graded(Grade g) {
      final math = GradeMath(g);
      final bytes = Uint8List.fromList(scene.bytes);
      for (var i = 0; i < bytes.length; i += 4) {
        final (r, gr, b) = math.apply(
          bytes[i] / 255,
          bytes[i + 1] / 255,
          bytes[i + 2] / 255,
        );
        for (final (k, v) in [r, gr, b].indexed) {
          bytes[i + k] = (v * 255).round().clamp(0, 255);
        }
      }
      return ScopePixels(scene.width, scene.height, bytes);
    }

    double apart(ScopePixels a, ScopePixels b) {
      var sum = 0.0;
      for (var i = 0; i < a.bytes.length; i++) {
        sum += (a.bytes[i] - b.bytes[i]).abs();
      }
      return sum / a.bytes.length;
    }

    test('single colours come out as in the engine', () {
      // SceneTest.kt draws the same grade and colours.
      const grade = Grade(
        props: {
          GradeProp.exposure: 0.4,
          GradeProp.brightness: -0.2,
          GradeProp.contrast: 0.3,
          GradeProp.highlights: -0.4,
          GradeProp.shadows: 0.3,
          GradeProp.whites: 0.2,
          GradeProp.blacks: 0.25,
          GradeProp.fade: 0.2,
          GradeProp.saturation: -0.2,
          GradeProp.vibrance: 0.3,
          GradeProp.temperature: 0.4,
          GradeProp.tint: -0.3,
        },
        wheels: {
          Wheel.lift: Rgb(-0.1, 0.02, 0.08),
          Wheel.gamma: Rgb(0.1, -0.04, -0.06),
          Wheel.gain: Rgb(0.12, 0, -0.12),
        },
      );
      final math = GradeMath(grade);
      final got = [
        for (final (r, g, b) in const [
          (200, 150, 120),
          (40, 60, 90),
          (128, 128, 128),
          (90, 200, 60),
        ])
          () {
            final (x, y, z) = math.apply(r / 255, g / 255, b / 255);
            return [
              for (final v in [x, y, z]) (v * 255).round(),
            ];
          }(),
      ];
      expect(got, [
        [226, 153, 101],
        [52, 71, 95],
        [151, 132, 109],
        [102, 204, 59],
      ]);
      final media = Project(id: 'p', name: '', media: const [], timelines: []);
      expect(gradeOf(grade, media)['light'], [
        for (final v in const [1.38748, 1.32636, 1.05151]) closeTo(v, 1e-3),
      ]);
    });

    test('a clip gets the look of a graded photo', () {
      for (final look in const [
        Grade(props: {GradeProp.temperature: 0.4, GradeProp.contrast: 0.3}),
        Grade(props: {GradeProp.exposure: -0.6, GradeProp.temperature: -0.4}),
        Grade(props: {GradeProp.fade: 0.5, GradeProp.saturation: -0.3}),
      ]) {
        final photo = graded(look);
        final found = matchStyle(photo, [scene])!;
        expect(found.problem, isNull);
        expect(
          apart(graded(found), photo),
          lessThan(apart(scene, photo) * 0.5),
          reason: '${look.toJson()}: ${found.toJson()}',
        );
      }
    });

    test('a black and white photo takes the colours away', () {
      final photo = graded(const Grade(props: {GradeProp.saturation: -1}));
      final found = matchStyle(photo, [scene])!;
      expect(found[GradeProp.saturation], lessThan(-0.8));
    });

    test('the same picture changes nothing, a plain one cannot be used', () {
      expect(matchStyle(scene, [scene])!.isNone, isTrue);
      expect(matchStyle(plain(90, 90, 90), [scene]), isNull);
      expect(matchStyle(scene, [plain(0, 0, 0)]), isNull);
    });
  });
}
