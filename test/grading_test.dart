import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/grading/auto_grade.dart';
import 'package:single_scene/grading/color_wheel.dart';
import 'package:single_scene/grading/curve_editor.dart';
import 'package:single_scene/grading/scopes.dart';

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
}
