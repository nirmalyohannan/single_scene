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
  Future<String> importFile(
    String id,
    File source,
    String name, {
    bool keepSource = false,
  }) async => '/project/$name';
}

class _Fake implements AudioSourceProvider {
  _Fake(this.file);
  final String file;
  // Made during the test, so that it follows the test's clock.
  late Completer<String> done;
  var cancelled = 0;
  var cleared = 0;
  PlatformException? problem;

  @override
  Stream<(String, double)> get progress => const Stream.empty();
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
          const FoundSound(
            id: 'y',
            title: 'Another song',
            duration: 100 * second,
            address: 'https://youtube/y',
          ),
        ];
  @override
  Future<String> download(FoundSound sound) => (done = Completer()).future;
  @override
  Future<void> cancel(FoundSound sound) async {
    cancelled++;
    done.completeError(PlatformException(code: 'cancelled'));
  }

  @override
  Future<void> clear() async => cleared++;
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
    await t.pump(const Duration(seconds: 1));
    final add = find.widgetWithText(FilledButton, 'Add');
    expect(t.widget<FilledButton>(add).enabled, isFalse, reason: 'on its way');
    source.done.complete(source.file);
    await t.pumpAndSettle();
    // It plays without being asked to.
    final listen = calls.lastWhere((m) => m.method == 'listen');
    expect((listen.arguments as Map)['path'], source.file);
    expect(find.byTooltip('Stop'), findsOneWidget);
    expect(find.text('0:00 to 3:20'), findsOneWidget);

    // Halve it at the end, then put its middle in the middle.
    final slider = t.getRect(find.byType(RangeSlider));
    await t.dragFrom(
      Offset(slider.right - 24, slider.center.dy),
      Offset(-(slider.width - 48) / 2, 0),
    );
    await t.pumpAndSettle();
    await t.tapAt(Offset(slider.center.dx, slider.top - 28));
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

  testWidgets('closing the sheet stops fetching or playing', (t) async {
    await open(t);
    await t.tap(find.text('A song'));
    await t.pump(const Duration(seconds: 1));
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();
    expect(find.byType(PartSheet), findsNothing);
    expect(source.cancelled, 1);

    await t.tap(find.text('Another song'));
    await t.pump(const Duration(seconds: 1));
    source.done.complete(source.file);
    await t.pumpAndSettle();
    calls.clear();
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();
    expect(calls.map((m) => m.method), contains('stopListening'));
    expect(source.cancelled, 1);
    expect(source.cleared, 0, reason: 'it may be opened again');
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(source.cleared, 1);
    expect(c.project.media, isEmpty);
    c.dispose();
  });

  testWidgets('a failed download can be tried again', (t) async {
    await open(t);
    await t.tap(find.text('A song'));
    await t.pump(const Duration(seconds: 1));
    source.done.completeError(
      PlatformException(code: 'failed', message: 'No internet'),
    );
    await t.pumpAndSettle();
    expect(find.text('No internet'), findsOneWidget);
    await t.tap(find.text('Try again'));
    await t.pump();
    source.done.complete(source.file);
    await t.pumpAndSettle();
    expect(find.byTooltip('Stop'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    expect(source.cancelled, 0);
    c.dispose();
  });

  test('asking twice fetches once, and again after a failure', () async {
    final answers = [
      () => throw PlatformException(code: 'failed'),
      () => '/cache/x.webm',
    ];
    var asked = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('single_scene/youtube'),
          (_) async => answers[asked++](),
        );
    final phone = YouTubeOnPhone();
    final sound = (await source.search('')).first;
    await expectLater(phone.download(sound), throwsA(isA<PlatformException>()));
    final both = [phone.download(sound), phone.download(sound)];
    expect(await Future.wait(both), ['/cache/x.webm', '/cache/x.webm']);
    expect(asked, 2);
    c.dispose();
  }, timeout: const Timeout(Duration(seconds: 5)));

  testWidgets('a failed search says why', (t) async {
    source.problem = PlatformException(code: 'failed', message: 'No internet');
    await open(t);
    expect(find.text('No internet'), findsOneWidget);
    c.dispose();
  });
}
