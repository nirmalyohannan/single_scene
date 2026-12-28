import 'dart:async';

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
}
