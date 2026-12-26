import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/editor/export_sheet.dart';
import 'package:single_scene/editor/tool_search.dart';
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/widgets/scene_icons.dart';

void main() {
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
            return 'content://${args['name']}';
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
