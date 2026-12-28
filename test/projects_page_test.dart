import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' hide Clip;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/ai/ai_session.dart';
import 'package:single_scene/ai/background.dart';
import 'package:single_scene/ai/chat.dart';
import 'package:single_scene/data/covers.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/data/space.dart';
import 'package:single_scene/editor/editor_page.dart';
import 'package:single_scene/editor/work_on.dart';
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/projects/project_tile.dart';
import 'package:single_scene/projects/projects_page.dart';
import 'package:single_scene/settings/settings_page.dart';
import 'package:single_scene/smart/smart_models.dart';
import 'package:single_scene/theme.dart';
import 'package:single_scene/editor/timeline_view.dart';

Project project(String id, {bool empty = false}) => Project(
  id: id,
  name: 'Film $id',
  media: const [
    MediaItem(
      id: 'm',
      kind: MediaKind.image,
      path: '/m',
      name: 'Photo',
      duration: 0,
      width: 1080,
      height: 1920,
    ),
  ],
  timelines: [
    Timeline(
      id: 't',
      name: 'T',
      width: 1080,
      height: 1920,
      frameRate: const FrameRate(30),
      tracks: [
        Track(
          id: 'v',
          kind: TrackKind.video,
          clips: [
            if (!empty)
              const Clip(
                id: 'c',
                mediaId: 'm',
                start: 0,
                duration: 4 * ticksPerSecond,
              ),
          ],
        ),
      ],
    ),
  ],
);

/// Projects without files, because widget tests cannot wait for those.
class _Projects extends ProjectStore {
  _Projects() : super(Directory('/nowhere'));
  final deleted = <String>{};
  ProjectView view = ProjectView.grid;

  @override
  Future<List<ProjectSummary>> list() async => [
    for (final id in ['a', 'b'])
      if (!deleted.contains(id)) ProjectSummary(id, 'Film $id', DateTime(2026)),
  ];
  @override
  Future<Project> load(String id) async => project(id);
  @override
  Future<void> save(Project project) async {}
  @override
  Future<void> delete(String id) async => deleted.add(id);
  @override
  Future<ProjectView> loadView() async => view;
  @override
  Future<void> saveView(ProjectView view) async => this.view = view;
  @override
  Future<bool> loadProxyChoice() async => false;
}

void main() {
  const channel = MethodChannel('single_scene/engine');
  late Completer<String> export;
  late int previews;
  late _Projects store;
  late MediaEngine engine;
  late AiSession ai;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SmartModels.forget();
    previews = 0;
    store = _Projects();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'openPreview':
          return ++previews;
        case 'closePreview':
          previews = 0;
        case 'encoderFor':
          return {'mime': 'video/hevc', 'bitRate': 20000000};
        case 'export':
          return export.future;
        case 'cancelExport':
          export.completeError(PlatformException(code: 'cancelled'));
        case 'appSpace':
          return {
            'app': 100000000,
            'data': 50000000,
            'temporary': 20000000,
            'free': 7000000000,
            'version': '1.0.0',
          };
      }
      return null;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('single_scene/background'),
      (_) async => null,
    );
    engine = MediaEngine();
    ai = AiSession(
      chats: ChatStore(Directory('/nowhere')),
      background: Background(),
      pairingFile: File('/nowhere/a'),
      choicesFile: File('/nowhere/b'),
      memories: Directory('/nowhere/c'),
    );
  });

  Future<void> open(WidgetTester t) async {
    export = Completer(); // In the zone of the test.
    t.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: sceneTheme(),
        home: ProjectsPage(store: store, engine: engine, ai: ai),
      ),
    );
    await t.pump();
    await t.pump();
  }

  /// The border of a busy project never stands still.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> progress(double part) => TestDefaultBinaryMessengerBinding
      .instance
      .defaultBinaryMessenger
      .handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('exportProgress', part)),
        (_) {},
      );

  Finder tile(String id) => find.widgetWithText(ProjectTile, 'Film $id');

  Future<void> startExport(WidgetTester t) async {
    await t.tap(tile('a'));
    await settle(t);
    await t.tap(find.text('Export'));
    await settle(t);
    await t.tap(find.text('Export').last);
    await settle(t);
  }

  testWidgets('an export goes on while another project is open', (t) async {
    await open(t);
    await startExport(t);
    await t.tap(find.text('Run in background'));
    await settle(t);
    await progress(0.4);
    await t.pump();
    expect(
      find.descendant(of: tile('a'), matching: find.text('Exporting 40%')),
      findsOneWidget,
    );
    expect(previews, 0);

    // Another project opens, but cannot export at the same time.
    await t.tap(tile('b'));
    await settle(t);
    expect(previews, 1);
    await t.tap(find.text('Export'));
    await settle(t);
    await t.tap(find.text('Export').last);
    await settle(t);
    expect(
      find.textContaining('Exporting is still going on in "Film a"'),
      findsOneWidget,
    );

    await t.binding.handlePopRoute(); // Closes the sheet.
    await settle(t);

    export.complete('content://a');
    await settle(t);
    await t.pump(const Duration(seconds: 1));
    // The first project is closed now, and the preview of this one stays.
    expect(previews, isNot(0));
    expect(find.byType(EditorPage, skipOffstage: false), findsOneWidget);

    await t.tap(find.byType(BackButton));
    await settle(t);
    expect(find.byType(ProjectsPage, skipOffstage: false), findsOneWidget);
    expect(find.byType(EditorPage, skipOffstage: false), findsNothing);
    expect(
      find.descendant(of: tile('a'), matching: find.textContaining('Saved to')),
      findsOneWidget,
    );
    await t.pumpAndSettle();
  });

  testWidgets('its tile leads back to a running export', (t) async {
    await open(t);
    await startExport(t);
    await t.tap(find.text('Run in background'));
    await settle(t);
    // It cannot be deleted now.
    await t.tap(
      find.descendant(
        of: tile('a'),
        matching: find.byType(PopupMenuButton<VoidCallback>),
      ),
    );
    await settle(t);
    await t.tap(find.text('Delete'));
    await settle(t);
    expect(find.text('Delete Film a?'), findsNothing);
    expect(store.deleted, isEmpty);

    await t.tap(tile('a'));
    await settle(t);
    expect(find.text('Export T'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await settle(t);
    expect(find.text('Export cancelled'), findsOneWidget);
    expect(engine.work.parked, isNull);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(previews, isNot(0), reason: 'the editor is back');
    await t.pumpAndSettle();
  });

  testWidgets('one thing after another keeps its project open', (t) async {
    await open(t);
    await t.tap(tile('a'));
    await settle(t);
    final c = t
        .widget<TimelineView>(find.byType(TimelineView).first)
        .controller;
    final first = Completer<void>();
    final second = Completer<void>();
    unawaited(() async {
      await workOn(c, 'Following the object', () => first.future);
      await workOn(c, 'Removing the object', () => second.future);
      c.report('It is gone');
    }());
    await settle(t);
    expect(find.text('Following the object'), findsOneWidget);
    await t.tap(find.text('Run in background'));
    await settle(t);
    first.complete();
    await settle(t);
    await t.pump(const Duration(seconds: 1));
    expect(
      find.descendant(
        of: tile('a'),
        matching: find.text('Removing the object'),
      ),
      findsOneWidget,
    );
    expect(find.byType(EditorPage, skipOffstage: false), findsOneWidget);
    second.complete();
    await settle(t);
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Film a: It is gone'), findsOneWidget);
    expect(find.byType(EditorPage, skipOffstage: false), findsNothing);
    await t.pumpAndSettle();
  });

  testWidgets('projects can be shown in three ways', (t) async {
    await open(t);
    final grid = t.getSize(tile('a'));
    for (final (name, view) in [
      ('List', ProjectView.list),
      ('Large', ProjectView.large),
    ]) {
      await t.tap(find.byTooltip('View'));
      await t.pumpAndSettle();
      await t.tap(find.text(name));
      await t.pumpAndSettle();
      expect(store.view, view);
      expect(t.getSize(tile('a')).width, greaterThan(grid.width));
    }
  });

  testWidgets('settings show the storage and delete a project', (t) async {
    await open(t);
    await t.tap(find.byTooltip('Settings'));
    await t.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(find.text('150 MB used, 7.0 GB free'), findsOneWidget);
    await t.tap(find.text('150 MB used, 7.0 GB free'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byTooltip('Delete Film b'), 200);
    await t.tap(find.byTooltip('Delete Film b'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(store.deleted, isEmpty);
    await t.tap(find.byTooltip('Delete Film b'));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete'));
    await t.pumpAndSettle();
    expect(store.deleted, {'b'});
    expect(find.byTooltip('Delete Film b'), findsNothing);
  });

  group('with files', () {
    late Directory dir;
    late ProjectStore files;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('space_test');
      files = ProjectStore(Directory('${dir.path}/projects'));
    });
    tearDown(() => dir.delete(recursive: true));

    void write(String path, int bytes) => File('${dir.path}/$path')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List.filled(bytes, 1));

    test('measures what everything takes', () async {
      await files.save(project('a'));
      await files.save(project('b'));
      write('projects/a/media/x.mp4', 1000);
      write('projects/b/media/x.mp4', 9000);
      write('projects/b/proxies/x.mp4', 500);
      write('models/tracker/model', 700);
      final space = await Space.measure(files, engine);
      expect([for (final p in space.projects) p.project.id], ['b', 'a']);
      expect(space.projects.first.copies, 500);
      expect(space.projects.first.all, greaterThan(9500));
      expect(space.models, 700);
      expect(space.all, 150000000, reason: 'as Android measures it');
    });

    test('a cover is made once, and again after a change', () async {
      var made = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            made++;
            return call.method == 'stills'
                ? [
                    Uint8List.fromList([made]),
                  ]
                : null;
          });
      final covers = Covers(files, engine);
      Future<File?> cover() async => covers.of((await files.list()).single);
      await files.save(project('a'));
      final json = File('${files.folder('a').path}/project.json');
      json.setLastModifiedSync(DateTime(2026));
      final first = await cover();
      expect(first!.readAsBytesSync(), [1]);
      expect((await cover())!.path, first.path);
      expect(made, 1);
      json.setLastModifiedSync(DateTime(2026, 2));
      final second = await cover();
      expect(second!.path, isNot(first.path));
      expect(first.existsSync(), isFalse);
      // Nothing to show any more.
      await files.save(project('a', empty: true));
      json.setLastModifiedSync(DateTime(2026, 3));
      expect(await cover(), isNull);
      expect(second.existsSync(), isFalse);
    });

    test('the way projects are shown is kept', () async {
      expect(await files.loadView(), ProjectView.grid);
      await files.saveView(ProjectView.list);
      expect(await files.loadView(), ProjectView.list);
      expect(await files.list(), isEmpty);
    });
  });
}
