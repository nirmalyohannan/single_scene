import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/editor_controller.dart';
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/photos/find_photo_page.dart';
import 'package:single_scene/photos/web_photos.dart';

FoundPhoto photo(int i, {int width = 3000, int height = 2000}) => FoundPhoto(
  title: 'Photo $i',
  file: Uri.https('a.example', '/$i.jpg'),
  small: Uri.https('b.example', '/$i'),
  page: Uri.https('www.a.example', '/page$i'),
  width: width,
  height: height,
  author: 'Ann',
  licence: 'CC BY 4.0',
  reusable: true,
);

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

class _Fake implements PhotoSource {
  final asked = <(String, PhotoFilter, int)>[];
  List<PhotoBatch> batches = [];
  PhotoException? problem;
  var closed = 0;

  @override
  Future<PhotoBatch> search(String words, PhotoFilter filter, int from) async {
    asked.add((words, filter, from));
    if (problem case final problem?) throw problem;
    return batches.isEmpty
        ? (photos: <FoundPhoto>[], next: null)
        : batches.removeAt(0);
  }

  @override
  Future<Uint8List> small(FoundPhoto photo) async => Uint8List(0);
  @override
  Future<String> fetch(FoundPhoto photo, void Function(double) _) async =>
      problem != null ? throw problem! : '/tmp/0.jpg';
  @override
  Future<void> close() async => closed++;
}

void main() {
  String tile(Map<String, Object?> facts, String size) =>
      '<a class="iusc" m="${const HtmlEscape().convert(jsonEncode(facts))}" '
      'href="/images?$size"></a>';

  test('reads what Bing finds', () {
    final batch = WebPhotos.readBing(
      '<div>${tile({'murl': 'http://a.example/x.jpg?a=1&b=2', 'turl': 'https://ts1.mm.bing.net/th?id=1&pid=15.1', 'purl': 'https://www.a.example/page', 't': "Tom &amp; Ann's \"hill\""}, 'exph=2000&amp;expw=3000')}'
      '${tile({'murl': 'file:///etc/hosts', 'turl': 'https://b.example/'}, '')}'
      '<a class="iusc" m="not json"></a></div>',
      35,
    );
    final found = batch.photos.single;
    expect('${found.file}', 'https://a.example/x.jpg?a=1&b=2');
    expect(found.title, 'Tom & Ann\'s "hill"');
    expect((found.width, found.height), (3000, 2000));
    expect(found.site, 'a.example');
    expect(found.credit, isEmpty);
    // Every place counts, also those that could not be read.
    expect(batch.next, 38);
    expect(WebPhotos.readBing('<p>Nothing</p>', 35).next, isNull);
  });

  test('Commons tells the maker and the licence', () {
    final named = Uri.parse(
      'https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/'
      'First_hill%2C_%C3%96.jpg/1280px-First.jpg',
    );
    expect(WebPhotos.commonsName(named), 'First hill, Ö.jpg');
    for (final other in [
      'https://upload.wikimedia.org/wikipedia/en/a/ab/Logo.png',
      'https://a.example/wikipedia/commons/a/ab/Fake.png',
      'https://upload.wikimedia.org/wikipedia/commons/a/ab/%FF.png',
    ]) {
      expect(WebPhotos.commonsName(Uri.parse(other)), isNull, reason: other);
    }
    expect(
      WebPhotos.commonsAddress(['A.jpg', 'B & C.jpg'])
          .queryParameters['titles'],
      'File:A.jpg|File:B & C.jpg',
    );
    final facts = WebPhotos.readCommons(
      jsonEncode({
        'query': {
          'pages': [
            {'title': 'File:Gone.jpg', 'missing': true},
            {
              'title': 'File:First hill, Ö.jpg',
              'imageinfo': [
                {
                  'url': 'https://upload.wikimedia.org/First.jpg',
                  'thumburl':
                      'https://thumb.wikimedia.org/First/500px-First.jpg',
                  'descriptionurl': 'https://commons.wikimedia.org/wiki/File:F',
                  'width': 4000,
                  'height': 3000,
                  'extmetadata': {
                    'Artist': {'value': '<a href="//x">Ann\n Lee</a>'},
                    'LicenseShortName': {'value': 'CC BY-SA 4.0'},
                  },
                },
              ],
            },
          ],
        },
      }),
    );
    final first = facts[WebPhotos.commonsName(named)]!;
    expect(facts, hasLength(1));
    expect(first.title, 'First hill, Ö');
    expect(first.credit, 'Ann Lee, CC BY-SA 4.0');
    // Larger than 4K helps nobody, and originals are often refused.
    expect('${first.file}', contains('/3840px-'));
    expect('${first.copy}', contains('/1920px-'));
    expect('${first.small}', contains('/500px-'));
    expect(
      () => WebPhotos.readCommons('{"error":{"code":"busy"}}'),
      throwsFormatException,
    );
  });

  test('filters reach the search, always without adult pictures', () {
    final address = WebPhotos.bingAddress(
      'fire & ice',
      const PhotoFilter(large: true, cutOut: true, shape: PhotoShape.tall),
      70,
    );
    expect(address.queryParameters, containsPair('q', 'fire & ice'));
    expect(address.queryParameters, containsPair('first', '70'));
    expect(address.queryParameters, containsPair('adlt', 'strict'));
    expect(
      address.queryParameters['qft'],
      ' filterui:imagesize-wallpaper filterui:aspect-tall '
      'filterui:photo-transparent',
    );
    expect(
      WebPhotos.bingAddress(
        'x',
        const PhotoFilter(reusable: true),
        0,
      ).queryParameters['qft'],
      ' filterui:license-L2_L3',
    );
  });

  test('a search goes on until there are enough, without repeats', () async {
    final source = _Fake()
      ..batches = [
        (
          photos: [
            photo(1),
            photo(2, width: 800, height: 600),
            photo(3, width: 2000, height: 3000),
          ],
          next: 35,
        ),
        (photos: [photo(1), photo(4)], next: 70),
        (photos: [photo(1), photo(4)], next: 105),
      ];
    final search = PhotoSearch(
      source,
      'hill',
      const PhotoFilter(large: true, shape: PhotoShape.wide),
    );
    await search.more();
    expect([for (final p in search.photos) p.title], ['Photo 1', 'Photo 4']);
    expect([for (final a in source.asked) a.$3], [0, 35, 70]);
    expect(search.hasMore, isFalse);
  });

  group('fetching', () {
    late HttpServer server;
    late Directory dir;
    late WebPhotos web;
    late void Function(HttpRequest) answer;

    HttpOverrides? before;

    setUp(() async {
      // The test framework answers every request with 400 otherwise.
      before = HttpOverrides.current;
      HttpOverrides.global = null;
      dir = await Directory.systemTemp.createTemp('photos');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) => answer(r));
      web = WebPhotos(() async => Directory('${dir.path}/photos'));
    });
    tearDown(() async {
      HttpOverrides.global = before;
      await web.close();
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    FoundPhoto there() => FoundPhoto(
      title: 'x',
      file: Uri.parse('http://127.0.0.1:${server.port}/x'),
      small: Uri.parse('http://127.0.0.1:${server.port}/s'),
      page: Uri.parse('https://a.example/page'),
    );

    test('a photo becomes a file, which goes when the page closes', () async {
      String? referer;
      answer = (r) {
        referer = r.headers.value('referer');
        r.response
          ..headers.contentType = ContentType('image', 'png')
          ..contentLength = 4
          ..add([1, 2, 3, 4])
          ..close();
      };
      final parts = <double>[];
      final path = await web.fetch(there(), parts.add);
      expect(path, endsWith('.png'));
      expect(await File(path).readAsBytes(), [1, 2, 3, 4]);
      expect(referer, 'https://a.example/page');
      expect(parts.last, 1);
      await web.close();
      expect(File(path).existsSync(), isFalse);
    });

    test('pages and refusals are not taken for photos', () async {
      answer = (r) => r.response
        ..headers.contentType = ContentType.html
        ..write('<p>Log in</p>')
        ..close();
      await expectLater(
        web.fetch(there(), (_) {}),
        throwsA(isA<PhotoException>()),
      );
      answer = (r) => r.response
        ..statusCode = 403
        ..close();
      await expectLater(
        web.fetch(there(), (_) {}),
        throwsA(isA<PhotoException>()),
      );
    });

    test('a copy is taken if the photo is refused', () async {
      answer = (r) {
        if (r.uri.path == '/x') r.response.statusCode = 429;
        r.response
          ..headers.contentType = ContentType('image', 'jpeg')
          ..add([7])
          ..close();
      };
      final x = there();
      await expectLater(
        web.fetch(x, (_) {}),
        throwsA(
          isA<PhotoException>().having(
            (e) => e.message,
            'text',
            contains('pause'),
          ),
        ),
      );
      final path = await web.fetch(
        FoundPhoto(
          title: 'x',
          file: x.file,
          small: x.small,
          page: x.page,
          copy: x.small,
        ),
        (_) {},
      );
      expect(await File(path).readAsBytes(), [7]);
    });

    test('nobody there', () async {
      final gone = there();
      await server.close(force: true);
      await expectLater(
        web.fetch(gone, (_) {}),
        throwsA(
          isA<PhotoException>().having((e) => e.message, 'message', isNotEmpty),
        ),
      );
    });
  });

  group('the page', () {
    late EditorController c;
    late _Fake source;
    String? copied;

    setUp(() async {
      final messenger =
          TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('single_scene/engine'),
        (call) async => call.method == 'probe'
            ? {
                'kind': 'image',
                'durationUs': 0,
                'width': 2999,
                'height': 1999,
                'hasAudio': false,
              }
            : null,
      );
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      source = _Fake()
        ..batches = [
          (photos: [for (var i = 0; i < 20; i++) photo(i)], next: null),
        ];
      final store = _NoDisk();
      c = EditorController(await store.create('P'), store, MediaEngine());
    });

    Future<void> search(WidgetTester t) async {
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => FindPhotoPage(controller: c, source: source),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await t.tap(find.text('Open'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'hill');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
    }

    testWidgets('a photo goes to the end, with where it is from', (t) async {
      await search(t);
      await t.tap(find.bySemanticsLabel('Photo 1'));
      await t.pumpAndSettle();
      // The size is that of the file.
      expect(find.text('2999 × 1999 · a.example'), findsOneWidget);
      await t.tap(find.byTooltip('Copy the credit'));
      await t.pump();
      expect(copied, 'Photo 1, Ann, CC BY 4.0, https://www.a.example/page1');
      await t.pump(const Duration(seconds: 10));
      await t.tap(find.text('Add at the end'));
      await t.pumpAndSettle();
      expect(find.text('Open'), findsOneWidget);
      expect(source.closed, 1);
      final media = c.project.media.single;
      expect(media.kind, MediaKind.image);
      expect(media.sourceUrl, 'https://www.a.example/page1');
      expect(media.sourceAuthor, 'Ann, CC BY 4.0');
      expect(c.mainTrack.clips.single.mediaId, media.id);
    });

    testWidgets('on top it gets a layer of its own', (t) async {
      await search(t);
      await t.tap(find.bySemanticsLabel('Photo 2'));
      await t.pumpAndSettle();
      await t.tap(find.text('Put on top'));
      await t.pumpAndSettle();
      expect(c.mainTrack.clips, isEmpty);
      final layer = c.timeline.tracks.firstWhere((t) => t.clips.isNotEmpty);
      expect(layer.kind, TrackKind.video);
    });

    testWidgets('filters search again, and problems are told', (t) async {
      await search(t);
      source.problem = const PhotoException('The site does not answer');
      await t.tap(find.text('Free to reuse'));
      await t.pumpAndSettle();
      expect(source.asked.last.$2.reusable, isTrue);
      expect(find.text('The site does not answer'), findsOneWidget);
    });

    testWidgets('a photo that cannot be had cannot be added', (t) async {
      await search(t);
      source.problem = const PhotoException('This site does not give it');
      await t.tap(find.bySemanticsLabel('Photo 1'));
      await t.pumpAndSettle();
      expect(find.text('This site does not give it'), findsOneWidget);
      final add = t.widget<FilledButton>(find.byType(FilledButton));
      expect(add.enabled, isFalse);
      source.problem = null;
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(find.byType(FilledButton)).enabled, isTrue);
    });
  });
}
