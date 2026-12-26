import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/ai/ai_session.dart';
import 'package:single_scene/ai/background.dart';
import 'package:single_scene/ai/chat.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/editor_page.dart';
import 'package:single_scene/editor/preview_view.dart';
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/theme.dart';

void main() {
  testWidgets('the picture grows by its arrow and by a swipe', (t) async {
    final folder = Directory.systemTemp.createTempSync();
    addTearDown(() => folder.deleteSync(recursive: true));
    final sizes = <Object?>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('single_scene/engine'),
      (call) async {
        if (call.method == 'openPreview') return 1;
        if (call.method == 'speechLanguages') return <String>[];
        if (call.method == 'resizePreview') {
          sizes.add((call.arguments as Map)['width']);
        }
        return null;
      },
    );
    t.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    const media = MediaItem(
      id: 'm',
      kind: MediaKind.image,
      path: '/none',
      name: 'Photo',
      duration: 0,
      width: 1080,
      height: 1920,
    );
    final timeline = Timeline(
      id: 't',
      name: 'Main',
      width: 1080,
      height: 1920,
      frameRate: const FrameRate(30),
      tracks: [
        Track(
          id: 'v',
          kind: TrackKind.video,
          clips: [
            Clip(id: 'c', mediaId: 'm', start: 0, duration: 3 * ticksPerSecond),
          ],
        ),
      ],
    );
    final background = Background();
    await t.pumpWidget(
      MaterialApp(
        theme: sceneTheme(),
        home: EditorPage(
          project: Project(
            id: 'p',
            name: 'P',
            media: const [media],
            timelines: [timeline],
          ),
          store: ProjectStore(folder),
          engine: MediaEngine(),
          ai: AiSession(
            chats: ChatStore(folder),
            background: background,
            pairingFile: File('${folder.path}/pairing'),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    double width() => t.getSize(find.byType(PreviewView)).width;
    double height() => t.getSize(find.byType(PreviewView)).height;
    final small = height();
    expect(find.text('Split').hitTestable(), findsOneWidget);

    await t.tap(find.byTooltip('Large picture'));
    await t.pumpAndSettle();
    expect(width(), 360);
    expect(height(), greaterThan(small * 1.6));
    expect(find.text('Split').hitTestable(), findsNothing);
    expect(find.text('Export').hitTestable(), findsOneWidget);
    expect(find.byTooltip('Play').hitTestable(), findsOneWidget);
    expect(sizes, [1080]);

    await t.tap(find.text('Edit'));
    await t.pumpAndSettle();
    expect(height(), small);
    expect(sizes, [1080, 540]);

    // A short pull goes back, a long one stays.
    await t.timedDrag(
      find.byType(PreviewView),
      const Offset(0, 60),
      const Duration(seconds: 1),
    );
    await t.pumpAndSettle();
    expect(height(), small);
    await t.timedDrag(
      find.byType(PreviewView),
      const Offset(0, 220),
      const Duration(seconds: 1),
    );
    await t.pumpAndSettle();
    expect(width(), 360);
    await t.fling(find.byType(PreviewView), const Offset(0, -80), 900);
    await t.pumpAndSettle();
    expect(height(), small);

    // The back button leaves the large picture first.
    await t.tap(find.byTooltip('Large picture'));
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(height(), small);
    expect(t.takeException(), isNull);
  });
}
