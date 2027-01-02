import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/audio/audio_source.dart';
import 'package:single_scene/audio/find_sound_page.dart';
import 'package:single_scene/audio/playlists.dart';
import 'package:single_scene/audio/review_page.dart';
import 'package:single_scene/audio/search_filter.dart';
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
  Future<List<Playlist>> loadPlaylists() async => const [];
  @override
  Future<void> savePlaylists(List<Playlist> all) async {}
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
  Future<List<FoundSound>> search(
    String words, [
    SearchFilter filter = const SearchFilter(),
  ]) async {
    filters.add(filter);
    return problem != null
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
  }

  final filters = <SearchFilter>[];
  @override
  Future<List<VideoQuality>> qualities(FoundSound video) async => qualitiesHad;
  List<VideoQuality> qualitiesHad = const [];
  final asked = <VideoQuality?>[];
  @override
  Future<String> download(FoundSound sound, [VideoQuality? quality]) {
    asked.add(quality);
    return (done = Completer()).future;
  }

  @override
  Future<void> cancel(FoundSound sound, [VideoQuality? quality]) async {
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
  var video = false;

  setUp(() async {
    calls.clear();
    video = false;
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('single_scene/engine'), (
          call,
        ) async {
          calls.add(call);
          return switch (call.method) {
            'waveform' => Uint8List.fromList(List.filled(20000, 200)),
            'probe' => {
              'kind': video ? 'video' : 'audio',
              'durationUs': 199900000,
              'width': video ? 1920 : 0,
              'height': video ? 1080 : 0,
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
                builder: (_) =>
                    FindSoundPage(controller: c, source: source, video: video),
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

  /// A film of 60 seconds with sound, and a song under it.
  void film() {
    final ids = [
      for (final (kind, name) in [('video', 'film'), ('audio', 'song')])
        c
            .run([
              CommandCall('media_add', {
                'kind': kind,
                'path': '/$name',
                'name': name,
                'durationTicks': 60 * second,
                'hasAudio': true,
              }),
            ])!
            .createdIds
            .single,
    ];
    c.edit('clip_add', {'trackId': c.mainTrack.id, 'mediaId': ids.first});
    final track = c.edit('track_add', {'kind': 'audio'})!.createdIds.single;
    c.edit('clip_add', {
      'trackId': track,
      'mediaId': ids.last,
      'startFrame': 0,
    });
  }

  /// A tap at this part of a line.
  Future<void> tapLine(WidgetTester t, String label, double part) async {
    final line = find.bySemanticsLabel(label);
    await t.ensureVisible(line);
    await t.pumpAndSettle();
    final box = t.getRect(line);
    await t.tapAt(Offset(box.left + box.width * part, box.center.dy));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder what) async {
    await t.ensureVisible(what);
    await t.pumpAndSettle();
    await t.tap(what);
    await t.pumpAndSettle();
  }

  Future<void> close(WidgetTester t) async {
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
  }

  /// Nothing settles while a bar moves.
  Future<void> tapLineWhileFetching(WidgetTester t) async {
    await t.tap(find.bySemanticsLabel('Place in your video'));
    await t.pump();
  }

  final add = find.widgetWithText(FilledButton, 'Add');

  testWidgets('a part of a found song lands on the timeline', (t) async {
    await open(t);
    expect(find.text('A band · 3:20'), findsOneWidget);

    await t.tap(find.text('A song'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(t.widget<FilledButton>(add).enabled, isFalse, reason: 'on its way');
    source.done.complete(source.file);
    await t.pumpAndSettle();
    // It plays without being asked to.
    expect(calls.map((m) => m.method), contains('play'));
    expect(find.text('0:00 to 3:19'), findsOneWidget);

    // Halve it at the end, then move the start.
    final slider = find.byType(RangeSlider);
    await t.ensureVisible(slider);
    await t.pumpAndSettle();
    final box = t.getRect(slider);
    await t.dragFrom(
      Offset(box.right - 24, box.center.dy),
      Offset(-(box.width - 48) / 2, 0),
    );
    await t.pumpAndSettle();
    await t.dragFrom(
      Offset(box.left + 24, box.center.dy),
      Offset((box.width - 48) / 4, 0),
    );
    await t.pumpAndSettle();
    await t.tap(add);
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

  testWidgets('sound and video are lined up before it is added', (t) async {
    film();
    c.seek(10 * second);
    final before = c.project;
    await open(t);
    await t.tap(find.text('A song'));
    await t.pump(const Duration(seconds: 1));
    source.done.complete(source.file);
    await t.pumpAndSettle();
    // The rest of the video is what it is for.
    expect(find.textContaining('0:00 to 0:50'), findsOneWidget);
    Clip tried() => c.shown.tracks.last.clips.single;
    expect(tried().start, 10 * second);
    expect(tried().duration, 50 * second);
    expect(c.project, same(before), reason: 'nothing is added yet');

    // Together: one clock for both.
    await tapLine(t, 'Place in the chosen part', .5);
    expect(c.position.value / second, closeTo(35, .2));
    expect(tried().start, 10 * second);
    await tapLine(t, 'Place in your video', .25);
    expect(c.position.value / second, closeTo(15, .2));
    expect(tried().start, 10 * second);

    // Alone: the sound is pulled along under a video that stands still.
    await tap(t, find.byTooltip('They move together. Tap to move one alone'));
    await tapLine(t, 'Place in the chosen part', .2);
    expect(c.position.value / second, closeTo(15, .2));
    expect(tried().start / second, closeTo(5, .3));
    final start = tried().start;
    // And the other way around, the moment of the sound stays.
    await tapLine(t, 'Place in your video', .5);
    expect(c.position.value / second, closeTo(30, .2));
    expect((tried().start - start) / second, closeTo(15, .3));
    final now = tried().start;
    await tap(t, find.text('+1'));
    expect(tried().start - now, c.timeline.frameRate.toTicks(1));
    await tap(t, find.byTooltip('Start at this moment of your video'));
    expect(tried().start / second, closeTo(30, .2));

    // What is left of the sound stays where it is.
    await tapLine(t, 'Place in your video', .75);
    await tap(t, find.byTooltip('They move alone. Tap to move both together'));
    final placed = tried();
    await tapLine(t, 'Place in the chosen part', .5);
    final cut = c.position.value - placed.start;
    await tap(t, find.text('Begin at this moment'));
    expect((tried().start - placed.start - cut) / second, closeTo(0, .05));
    expect(
      (tried().sourceIn - placed.sourceIn - cut) / second,
      closeTo(0, .05),
    );
    await tapLine(t, 'Place in the chosen part', .5);
    final half = tried().duration / 2;
    await tap(t, find.text('End at this moment'));
    expect((tried().duration - half) / second, closeTo(0, .1));
    await tap(t, find.byTooltip('Play from where the sound starts'));
    await tap(t, find.byTooltip('Start at this moment of your video'));
    final chosen = tried().start;

    // The film is silent here, and only here.
    await tap(t, find.widgetWithText(FilterChip, 'Video'));
    expect(c.shown.tracks.first.muted, isTrue);
    expect(c.shown.tracks[1].muted, isFalse);
    expect(c.project, same(before));

    await t.tap(add);
    await t.pumpAndSettle();
    final sounds = c.timeline.tracks.where((t) => t.kind == TrackKind.audio);
    expect(sounds, hasLength(2));
    final added = sounds
        .expand((t) => t.clips)
        .singleWhere((k) => k.mediaId == c.project.media.last.id);
    expect(added.start, chosen);
    expect(c.timeline.tracks.any((t) => t.muted), isFalse);
    expect(c.shown, same(c.timeline));
    c.undo();
    expect(
      c.timeline.tracks.expand((t) => t.clips).map((k) => k.mediaId),
      isNot(contains(c.project.media.last.id)),
      reason: 'one step back',
    );
    expect(c.project.media, hasLength(3), reason: 'files stay');
    c.dispose();
  });

  testWidgets('leaving stops fetching and puts all back', (t) async {
    film();
    c.seek(10 * second);
    await open(t);
    await t.tap(find.text('A song'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    // The video can be watched meanwhile.
    await tapLineWhileFetching(t);
    expect(c.position.value / second, closeTo(30, .2));
    await t.tap(find.byType(BackButton));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(ReviewPage), findsNothing);
    expect(source.cancelled, 1);
    expect(c.position.value, 10 * second);
    expect(c.shown, same(c.timeline));

    await t.tap(find.text('Another song'));
    await t.pump(const Duration(seconds: 1));
    source.done.complete(source.file);
    await t.pumpAndSettle();
    calls.clear();
    await close(t);
    expect(calls.map((m) => m.method), contains('pause'));
    expect(source.cancelled, 1);
    expect(source.cleared, 0, reason: 'it may be opened again');
    await close(t);
    expect(source.cleared, 1);
    expect(c.project.media, hasLength(2));
    c.dispose();
  });

  testWidgets('a video is fetched in the size to add', (t) async {
    film();
    video = true;
    VideoQuality size(int lines) => VideoQuality(
      lines: lines,
      rate: 30,
      bytes: lines * 100000,
      picture: '$lines',
      sound: '140',
    );
    source.qualitiesHad = [size(2160), size(1080), size(360)];
    await open(t);
    await tap(t, find.widgetWithText(ChoiceChip, '4K'));
    await tap(t, find.text('Free to reuse'));
    expect(source.filters.last.lines, FoundLines.fourK);
    expect(source.filters.last.reusable, isTrue);

    await t.tap(find.text('A song'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(source.asked.single!.lines, 360, reason: 'enough to choose with');
    source.done.complete('/tmp/small.mp4');
    await t.pumpAndSettle();
    expect(c.shown.width, 1920, reason: 'by itself');
    expect(c.shown.tracks, hasLength(1));
    await tap(t, find.text('Over your video'));
    expect(c.shown.tracks.first.clips, isNotEmpty);
    expect(c.shown.tracks.last.clips.single.mediaId, 'trial');
    await tap(t, find.textContaining('2160p'));

    await t.tap(add);
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Fetching 2160p…'), findsOneWidget);
    expect(source.asked.last!.lines, 2160);
    source.done.complete('/tmp/large.mp4');
    await t.pumpAndSettle();
    final added = c.project.media.last;
    expect(added.kind, MediaKind.video);
    expect(added.path, '/project/large.mp4');
    final over = c.timeline.tracks.where((t) => t.kind == TrackKind.video);
    expect(over, hasLength(2));
    expect(over.last.clips.single.mediaId, added.id);
    expect(over.last.clips.single.start, 0);
    c.dispose();
  });

  testWidgets('a sound is kept in playlists and used from there', (t) async {
    await open(t);
    await tap(t, find.byTooltip('Save to a playlist').first);
    await tap(t, find.text('New playlist'));
    await t.enterText(find.byType(TextField).last, 'Travel');
    await tap(t, find.text('Create'));
    expect(c.playlists.all!.single.sounds.single.title, 'A song');
    expect(source.asked, isEmpty, reason: 'nothing is downloaded');
    // Another one, which has the same name.
    await tap(t, find.text('New playlist'));
    await t.enterText(find.byType(TextField).last, 'travel');
    await tap(t, find.text('Create'));
    expect(find.text('There is one with that name already'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'Calm');
    await tap(t, find.text('Create'));
    await tap(t, find.widgetWithText(CheckboxListTile, 'Calm'));
    expect(c.playlists.all!.last.sounds, isEmpty);
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();
    expect(find.byTooltip('In a playlist'), findsOneWidget);

    await tap(t, find.byTooltip('Playlists'));
    await tap(t, find.byTooltip('Change Calm'));
    await tap(t, find.text('Rename'));
    await t.enterText(find.byType(TextField).last, 'Quiet');
    await tap(t, find.text('Rename').last);
    await tap(t, find.byTooltip('Change Quiet'));
    await tap(t, find.text('Delete'));
    expect(c.playlists.all!.map((p) => p.name), ['Travel']);

    await tap(t, find.text('Travel'));
    await t.tap(find.text('A song'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    source.done.complete(source.file);
    await t.pumpAndSettle();
    await t.tap(add);
    await t.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget, reason: 'back in the editor');
    expect(c.project.media.single.sourceUrl, 'https://youtube/x');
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
    expect(t.widget<FilledButton>(add).enabled, isTrue);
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
