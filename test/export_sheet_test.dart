import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/data/exports.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/export_player.dart';
import 'package:single_scene/editor/export_sheet.dart';
import 'package:single_scene/editor/tool_search.dart';
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/widgets/scene_icons.dart';

/// Keeps exports in memory, because widget tests cannot wait for files.
class _Store extends ProjectStore {
  _Store() : super(Directory('/nowhere'));
  List<PastExport> kept = [];
  @override
  Future<List<PastExport>> loadExports(String id) async => kept;
  @override
  Future<void> saveExports(String id, List<PastExport> all) async => kept = all;
}

void main() {
  /// The videos in the gallery, by address, and how large they are.
  final gallery = <String, int>{};
  late _Store store;
  setUp(() {
    gallery.clear();
    store = _Store();
  });

  final calls = <Map<Object?, Object?>>[];
  String? failAt;

  Timeline timeline(String name, {bool empty = false}) => Timeline(
    id: name,
    name: name,
    width: 1080,
    height: 1920,
    frameRate: const FrameRate(30),
    tracks: [
      Track(
        id: 'v$name',
        kind: TrackKind.video,
        clips: [
          if (!empty)
            Clip(
              id: 'c$name',
              mediaId: 'm',
              start: 0,
              duration: ticksPerSecond,
              flipX: true,
            ),
        ],
      ),
    ],
  );

  Future<void> open(WidgetTester tester) async {
    calls.clear();
    tester.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('single_scene/engine'),
      (call) async {
        switch (call.method) {
          case 'encoderFor':
            return {'mime': 'video/hevc', 'bitRate': 20000000};
          case 'export':
            final args = call.arguments as Map;
            calls.add(args);
            if ('${args['name']}'.endsWith(failAt ?? '?')) {
              throw PlatformException(code: 'cancelled');
            }
            final address = 'content://${args['name']}';
            gallery[address] = 5000000;
            return address;
          case 'savedVideos':
            return [
              for (final a in (call.arguments as Map)['addresses'] as List)
                if (gallery[a] case final bytes?)
                  {'bytes': bytes, 'name': '$a.mp4'}
                else
                  null,
            ];
        }
        return null;
      },
    );
    final all = [
      timeline('A'),
      timeline('B'),
      timeline('C'),
      timeline('Empty', empty: true),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ExportSheet(
            engine: MediaEngine(),
            exports: Exports(store, MediaEngine(), 'p'),
            project: Project(
              id: 'p',
              name: 'P',
              media: const [
                MediaItem(
                  id: 'm',
                  kind: MediaKind.video,
                  path: '/m',
                  name: 'm',
                  duration: ticksPerSecond,
                  width: 1080,
                  height: 1920,
                ),
              ],
              timelines: all,
            ),
            timeline: all.first,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('exports the chosen timelines one after another', (tester) async {
    failAt = null;
    await open(tester);
    expect(find.text('Empty'), findsNothing);
    await tester.tap(find.text('B'));
    await tester.tap(find.text('C'));
    await tester.pump();
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    expect([for (final c in calls) c['name']], ['P - A', 'P - B', 'P - C']);
    // The phone keeps its service running until the last one.
    expect([for (final c in calls) c['more']], [true, true, false]);
    expect(find.text('Saved 3 videos to Movies/Single Scene'), findsOneWidget);
  });

  testWidgets('a cancelled export ends the rest', (tester) async {
    failAt = 'B';
    await open(tester);
    await tester.tap(find.text('B'));
    await tester.tap(find.text('C'));
    await tester.pump();
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    expect(calls, hasLength(2));
    expect(find.text('Export cancelled. 1 of 3 were saved'), findsOneWidget);
  });

  testWidgets('earlier exports are shown while they are there', (tester) async {
    failAt = null;
    await open(tester);
    expect(find.text('Previous exports'), findsNothing);
    await tester.tap(find.text('B'));
    await tester.pump();
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    expect([for (final e in store.kept) e.name], ['B', 'A']);
    expect(find.text('Previous exports'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Play ')), findsNWidgets(2));

    // One is deleted in the gallery while the sheet is open.
    gallery.remove('content://P - B');
    await tester.tap(find.bySemanticsLabel(RegExp('^Play B')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(ExportPlayer), findsNothing);
    expect(find.textContaining('not in the gallery any more'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Play ')), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel(RegExp('^Play A')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ExportPlayer), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    // It can come back from the bin.
    expect(store.kept, hasLength(2));
  });

  test('a video of another phone is not taken for an export', () {
    final export = PastExport.fromJson(
      PastExport(
        address: 'content://1',
        name: 'A',
        at: DateTime(2027),
        duration: 5,
        bytes: 10,
        fileName: 'P - A.mp4',
        hdr: true,
      ).toJson(),
    );
    expect(export.hdr, isTrue);
    expect(export.at, DateTime(2027));
    expect(export.isSame((bytes: 10, name: 'Renamed.mp4')), isTrue);
    expect(export.isSame((bytes: 9, name: 'P - A.mp4')), isTrue);
    expect(export.isSame((bytes: 9, name: 'Holiday.mp4')), isFalse);
  });

  test('exports are kept with their project', () async {
    final root = await Directory.systemTemp.createTemp('exports');
    addTearDown(() => root.delete(recursive: true));
    final real = ProjectStore(root);
    final id = (await real.create('P')).id;
    final one = PastExport(
      address: 'content://1',
      name: 'A',
      at: DateTime(2027),
      duration: 5,
    );
    await real.saveExports(id, [one]);
    expect((await real.loadExports(id)).single.address, 'content://1');
    await File('${real.folder(id).path}/exports.json').writeAsString('{');
    expect(await real.loadExports(id), isEmpty);
    await real.delete(id);
    await real.saveExports(id, [one]);
    expect(real.folder(id).existsSync(), isFalse);
  });

  test('arranges only the tools that are known', () {
    List<String> of(List<String> items, List<String> order) =>
        arranged(items, order, (t) => t);
    expect(of(['a', 'b', 'c', 'd'], []), ['a', 'b', 'c', 'd']);
    expect(of(['a', 'b', 'c', 'd'], ['c', 'gone', 'a']), ['c', 'b', 'a', 'd']);
  });

  testWidgets('finds a tool by name', (tester) async {
    var used = 0;
    var order = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => ToolSearch(
                onOrder: (ids) => order = ids,
                tools: [
                  ToolItem(Icons.abc, 'Split', () => used++),
                  ToolItem(Icons.abc, 'Stickers', () => used += 10),
                  const ToolItem(Icons.abc, 'Paste', null),
                ],
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.timedDrag(
      find.byIcon(SceneIcons.drag).first,
      const Offset(0, 90),
      const Duration(milliseconds: 500),
    );
    await tester.pumpAndSettle();
    expect(order.first, 'Stickers');
    expect(order.toSet(), {'Split', 'Stickers', 'Paste'});
    await tester.enterText(find.byType(TextField), 'stick');
    await tester.pump();
    expect(find.text('Split'), findsNothing);
    await tester.tap(find.text('Stickers'));
    await tester.pumpAndSettle();
    expect(used, 10);
    expect(find.byType(TextField), findsNothing);
  });
}
