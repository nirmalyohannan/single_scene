import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:single_scene/widgets/setting_slider.dart';

void main() {
  late double value;
  late int starts;
  final slider = find.byType(Slider);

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
    final box = t.getRect(slider);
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

  testWidgets('slow taps reset it as one change too', (t) async {
    await open(t);
    await doubleTap(t, at(t, 0.2), held: 150);
    expect((value, starts), (0.5, 1));
  });

  testWidgets('a drag moves it from where it is, as one change', (t) async {
    await open(t);
    await t.dragFrom(at(t, 0.9), Offset(-t.getSize(slider).width / 2, 0));
    await t.pumpAndSettle();
    expect(value, closeTo(0.3, 0.05));
    expect(starts, 1);
  });

  testWidgets('a drag can be felt, most of all at the usual value', (t) async {
    final felt = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          felt.add('${call.arguments}'.split('.').last);
        }
        return null;
      },
    );
    await open(t);
    final step = t.getSize(slider).width / 40;
    final finger = await t.startGesture(at(t, 0.8));
    // From 0.8 to 0.55, then over 0.5.
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(Offset(-step, 0));
      await t.pump();
    }
    expect(felt, isNotEmpty);
    expect(felt.length, lessThan(8));
    expect(felt.toSet(), {'selectionClick'});
    for (var i = 0; i < 6; i++) {
      await finger.moveBy(Offset(-step, 0));
      await t.pump();
    }
    expect(felt.where((f) => f == 'mediumImpact'), hasLength(1));
    await finger.up();
    await t.pumpAndSettle();
  });

  testWidgets('touching it or scrolling over it changes nothing', (t) async {
    await open(t);
    final finger = await t.startGesture(at(t, 0.2));
    await t.pump(const Duration(seconds: 1));
    await finger.up();
    await t.pumpAndSettle();
    await t.dragFrom(at(t, 0.2), const Offset(0, -100));
    await t.pumpAndSettle();
    expect((value, starts), (0.8, 0));
  });

  testWidgets('without a usual value a double tap does nothing', (t) async {
    await open(t, normal: null);
    await doubleTap(t, at(t, 0.2));
    expect((value, starts), (0.8, 0));
  });

  testWidgets('sliders are side by side if there is room', (t) async {
    SettingSlider box(String label) => SettingSlider(
      label: label,
      value: 0,
      min: -1,
      max: 1,
      normal: 0,
      format: (v) => '0',
      onChanged: (_) {},
    );
    Future<void> show(double width, [double letters = 1]) => t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(letters)),
          child: Material(
            child: Center(
              child: SizedBox(
                width: width,
                child: ListView(
                  children: packed([
                    box('A'),
                    box('B'),
                    box('C'),
                    const Text('Other'),
                    box('Alone'),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    double top(String label) => t.getTopLeft(find.text(label)).dy;
    await show(380);
    expect(top('A'), top('B'));
    expect(top('C'), greaterThan(top('A')));
    expect(t.getSize(slider.last).width, 380);
    await show(380, 2);
    expect(top('B'), greaterThan(top('A')));
    expect(t.takeException(), isNull);
  });
}
