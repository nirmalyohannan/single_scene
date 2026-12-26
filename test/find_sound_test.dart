import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/audio/audio_source.dart';
import 'package:single_scene/audio/find_sound_page.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/editor_controller.dart';
import 'package:single_scene/engine/media_engine.dart';

const second = ticksPerSecond;

/// Writes nothing, because files need real time and widget tests have none.
class _NoDisk extends ProjectStore {
  _NoDisk() : super(Directory('/nowhere'));

  @override
  Future<void> save(Project project) async {}
  @override
  Future<void> saveHistory(String id, Map<String, Object?> history) async {}
  @override
  Future<String> importFile(String id, File source, String name) async =>
      '/project/$name';
}

class _Fake implements AudioSourceProvider {
  _Fake(this.file);
  final String file;
  // Made during the test, so that it follows the test's clock.
  late Completer<String> done;
  var cancelled = 0;
  PlatformException? problem;

  @override
  Stream<double> get progress => const Stream.empty();
  @override
  Future<List<FoundSound>> search(String words) async => problem != null
      ? throw problem!
      : [
          const FoundSound(
            id: 'x',
            title: 'A song',
            author: 'A band',
            duration: 200 * second,
            address: 'https://youtube/x',
          ),
        ];
  @override
  Future<String> stream(FoundSound sound) async => 'https://stream/x';
  @override
  Future<String> download(FoundSound sound) => (done = Completer()).future;
  @override
  Future<void> cancel() async {
    cancelled++;
    done.completeError(PlatformException(code: 'cancelled'));
  }
}

void main() {
  late EditorController c;
  late _Fake source;
  final calls = <MethodCall>[];

  setUp(() async {
    calls.clear();
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('single_scene/engine'), (
          call,
        ) async {
          calls.add(call);
          return switch (call.method) {
            'waveform' => Uint8List.fromList(List.filled(20000, 200)),
            'probe' => {
              'kind': 'audio',
              'durationUs': 199900000,
              'width': 0,
              'height': 0,
              'hasAudio': true,
            },
            _ => null,
          };
        });
    source = _Fake('/tmp/sound.webm');
    final store = _NoDisk();
    c = EditorController(await store.create('P'), store, MediaEngine());
  });

  Future<void> open(WidgetTester t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => FindSoundPage(controller: c, source: source),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'song');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
  }

  testWidgets('a part of a found song lands on the timeline', (t) async {
    await open(t);
    expect(find.text('A band · 3:20'), findsOneWidget);

    await t.tap(find.text('A song'));
    await t.pumpAndSettle();
    final listen = calls.lastWhere((m) => m.method == 'listen');
    expect((listen.arguments as Map)['path'], 'https://stream/x');

    await t.tap(find.byTooltip('Add'));
    await t.pump();
    expect(find.text('Cancel'), findsOneWidget);
    source.done.complete(source.file);
    await t.pumpAndSettle();
    expect(find.text('0:00 to 3:20'), findsOneWidget);

    // Drag the end to the middle, then the start: the length stays.
    final slider = t.getRect(find.byType(RangeSlider));
    await t.dragFrom(
      Offset(slider.right - 24, slider.center.dy),
      Offset(-(slider.width - 48) / 2, 0),
    );
    await t.pumpAndSettle();
    await t.dragFrom(
      Offset(slider.left + 24, slider.center.dy),
      Offset((slider.width - 48) / 4, 0),
    );
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Add'));
    await t.pumpAndSettle();
    final media = c.project.media.single;
    expect(media.name, 'A song');
    expect(media.sourceAuthor, 'A band');
    expect(media.sourceUrl, 'https://youtube/x');
    final track = c.timeline.tracks.firstWhere((t) => t.clips.isNotEmpty);
    expect(track.kind, TrackKind.audio);
    final clip = track.clips.single;
    expect(clip.sourceIn / second, closeTo(50, 8));
    expect(clip.duration / second, closeTo(100, 8));
    expect(find.text('Open'), findsOneWidget, reason: 'the page is closed');
    c.dispose();
  });

  testWidgets('a download can be cancelled, also by leaving', (t) async {
    await open(t);
    await t.tap(find.byTooltip('Add'));
    await t.pump();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(source.cancelled, 1);
    expect(find.byType(SnackBar), findsNothing);
    await t.tap(find.byTooltip('Add'));
    await t.pump();
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(source.cancelled, 2);
    expect(c.project.media, isEmpty);
    c.dispose();
  });

  testWidgets('a failed search says why', (t) async {
    source.problem = PlatformException(code: 'failed', message: 'No internet');
    await open(t);
    expect(find.text('No internet'), findsOneWidget);
    c.dispose();
  });
}
