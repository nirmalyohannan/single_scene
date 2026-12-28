import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:single_scene/widgets/setting_slider.dart';

void main() {
  late double value;
  late int starts;

  Future<void> open(WidgetTester t, {double? normal = 0.5}) async {
    value = 0.8;
    starts = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Material(
          child: Center(
            child: StatefulBuilder(
              builder: (_, setState) => SettingSlider(
                label: 'Warmth',
                value: value,
                min: 0,
                max: 1,
                normal: normal,
                format: (v) => v.toStringAsFixed(1),
                onStart: () => starts++,
                onChanged: (v) => setState(() => value = v),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Offset at(WidgetTester t, double part) {
    final box = t.getRect(find.byType(Slider));
    return Offset(box.left + box.width * part, box.center.dy);
  }

  Future<void> doubleTap(WidgetTester t, Offset where, {int held = 20}) async {
    for (var i = 0; i < 2; i++) {
      final finger = await t.startGesture(where);
      await t.pump(Duration(milliseconds: held));
      await finger.up();
      await t.pump(const Duration(milliseconds: 80));
    }
    await t.pumpAndSettle();
  }

  testWidgets('a double tap resets, also on the name and the number', (
    t,
  ) async {
    for (final where in [
      () => at(t, 0.2),
      () => t.getCenter(find.text('Warmth')),
      () => t.getCenter(find.text('0.8')),
    ]) {
      await open(t);
      await doubleTap(t, where());
      expect((value, starts), (0.5, 1));
    }
  });

  testWidgets('slow taps that move it first are one change with the reset', (
    t,
  ) async {
    await open(t);
    await doubleTap(t, at(t, 0.2), held: 150);
    expect((value, starts), (0.5, 1));
  });

  testWidgets('one tap and a drag still move it', (t) async {
    await open(t);
    await t.tapAt(at(t, 0.2));
    // It could still become a double tap.
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    expect(value, closeTo(0.2, 0.1));
    await t.dragFrom(at(t, 0.2), const Offset(150, 0));
    await t.pumpAndSettle();
    expect(value, greaterThan(0.35));
    expect(starts, 2);
  });

  testWidgets('without a usual value a double tap is two taps', (t) async {
    await open(t, normal: null);
    await doubleTap(t, at(t, 0.2));
    expect(value, closeTo(0.2, 0.1));
  });
}
