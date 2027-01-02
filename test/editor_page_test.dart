import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/widgets/sample_card.dart';
import 'package:single_scene/grading/scopes.dart';
import 'package:single_scene/ai/ai_session.dart';
import 'package:single_scene/ai/background.dart';
import 'package:single_scene/ai/chat.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/ai_tools.dart';
import 'package:single_scene/editor/layer_panel.dart';
import 'package:single_scene/editor/editor_page.dart';
import 'package:single_scene/editor/preview_view.dart';
import 'package:single_scene/editor/timeline_view.dart';
import 'package:single_scene/editor/volume_graph.dart';
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/smart/smart_models.dart';
import 'package:single_scene/theme.dart';
import 'package:single_scene/widgets/panel_tabs.dart';
import 'package:single_scene/widgets/scene_icons.dart';

void main() {
  final sizes = <Object?>[];
  final scenes = <Map<Object?, Object?>>[];

  Future<void> open(WidgetTester t, {bool smart = false}) async {
    sizes.clear();
    scenes.clear();
    final base = Directory.systemTemp.createTempSync();
    addTearDown(() => base.deleteSync(recursive: true));
    addTearDown(SmartModels.forget);
    final folder = Directory('${base.path}/app')..createSync();
    if (smart) {
      for (final m in SmartModel.values) {
        Directory('${base.path}/models/${m.name}').createSync(recursive: true);
      }
    }
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('single_scene/engine'),
      (call) async {
        if (call.method == 'openPreview') return 1;
        if (call.method == 'modelSupport') return smart ? 'yes' : 'memory';
        if (call.method == 'setScene') scenes.add(call.arguments as Map);
        if (call.method == 'touchObject') return Uint8List(16);
        if (call.method == 'remake') {
          throw PlatformException(code: 'failed', message: 'No room');
        }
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
            choicesFile: File('${folder.path}/choices'),
            memories: Directory('${folder.path}/memories'),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  /// Chooses a tab of the open panel.
  Future<void> tab(WidgetTester t, String name) async {
    final tab = find.widgetWithText(ChoiceChip, name, skipOffstage: false);
    await t.ensureVisible(tab);
    await t.pumpAndSettle();
    await t.tap(tab);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('a clip at a cut can be trimmed by its handle', (t) async {
    await open(t);
    // Move to 1 s and cut there.
    await t.dragFrom(const Offset(300, 600), const Offset(-60, 0));
    await t.pumpAndSettle();
    await t.tap(find.text('Split'));
    await t.pumpAndSettle();
    final clips = find.bySemanticsLabel('Clip Photo');
    expect(clips, findsNWidgets(2));
    expect(find.bySemanticsLabel('Transition'), findsOneWidget);
    final cut = t.getTopLeft(clips.last).dx;
    await t.tapAt(t.getTopLeft(clips.last) + const Offset(60, 20));
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('Transition'), findsNothing);
    final length = t.getSize(clips.last).width;
    await t.timedDragFrom(
      Offset(cut + 8, t.getCenter(clips.last).dy),
      const Offset(30, 0),
      const Duration(milliseconds: 500),
    );
    await t.pumpAndSettle();
    expect(t.getSize(clips.last).width, closeTo(length - 12, 3));
    // The first 18 pixels only start the drag.
    expect(t.getTopLeft(clips.last).dx, closeTo(cut, 1), reason: 'it follows');
  });

  testWidgets('a clip cannot be split at its ends', (t) async {
    await open(t);
    bool usable() =>
        t
            .widget<TextButton>(
              find.ancestor(
                of: find.text('Split'),
                matching: find.byType(TextButton),
              ),
            )
            .style!
            .foregroundColor!
            .resolve({}) ==
        Colors.white;
    expect(usable(), isFalse, reason: 'at the start');
    final clip = find.bySemanticsLabel('Clip Photo');
    await t.tapAt(t.getTopLeft(clip) + const Offset(60, 20));
    await t.pumpAndSettle();
    await t.dragFrom(const Offset(300, 600), const Offset(-60, 0));
    await t.pumpAndSettle();
    expect(usable(), isTrue);
    await t.dragFrom(const Offset(300, 600), const Offset(-600, 0));
    await t.pumpAndSettle();
    expect(usable(), isFalse, reason: 'at the end');
    await t.tap(find.text('Split'));
    await t.pump();
    expect(find.textContaining('Move the playhead away'), findsOneWidget);
    await t.pumpAndSettle(const Duration(seconds: 5));
    expect(clip, findsOneWidget);
    expect(find.bySemanticsLabel('Transition'), findsNothing);
  });

  /// Holds [clip] and drags it, without letting go.
  Future<TestGesture> hold(WidgetTester t, Finder clip, Offset by) async {
    final finger = await t.startGesture(
      t.getTopLeft(clip) + const Offset(60, 20),
    );
    await t.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(by / 10);
      await t.pump(const Duration(milliseconds: 16));
    }
    return finger;
  }

  testWidgets('a clip can be dragged to a new track and back', (t) async {
    await open(t);
    await t.dragFrom(const Offset(300, 600), const Offset(-60, 0));
    await t.pumpAndSettle();
    await t.tap(find.text('Split'));
    await t.pumpAndSettle();
    final clips = find.bySemanticsLabel('Clip Photo');
    final main = t.getCenter(clips.first).dy;
    var finger = await hold(t, clips.last, const Offset(0, -40));
    expect(find.text('New video track'), findsOneWidget);
    await finger.up();
    await t.pumpAndSettle();
    expect(find.byTooltip('Video track'), findsNWidgets(2));
    // Layers are listed from the top.
    expect(t.getCenter(clips.first).dy, closeTo(main, 1));
    expect(t.getCenter(clips.last).dy, closeTo(main + 54, 1));

    // Over the start of the other clip, it goes in front of it.
    finger = await hold(t, clips.first, const Offset(-90, 60));
    await finger.up();
    await t.pumpAndSettle();
    expect(clips, findsNWidgets(2));
    expect(t.getCenter(clips.first).dy, closeTo(main + 54, 1));
    expect(t.getCenter(clips.last).dy, closeTo(main + 54, 1));
    expect(
      find.text('Empty: drag a clip here, or tap to add to it'),
      findsOneWidget,
    );
    await t.tap(find.byTooltip('Undo'));
    await t.pumpAndSettle();
    expect(t.getCenter(clips.first).dy, closeTo(main, 1));
  });

  testWidgets('empty tracks can be added and chosen', (t) async {
    await open(t);
    await t.tap(find.text('Audio track'));
    await t.tap(find.text('Video track'));
    await t.pumpAndSettle();
    expect(find.text('New clips go here, at the playhead'), findsOneWidget);
    // Sound cannot take a picture: the clip stays.
    final clip = find.bySemanticsLabel('Clip Photo');
    final before = t.getCenter(clip);
    final finger = await hold(t, clip, const Offset(0, 70));
    await finger.up();
    await t.pumpAndSettle();
    expect(t.getCenter(clip), before);
    await t.tap(find.byTooltip('Audio track'));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete track'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Audio track'), findsNothing);
  });

  testWidgets('the ways to add media are in a grid', (t) async {
    await open(t);
    expect(find.text('YouTube video'), findsNothing);
    Future<void> media() async {
      await t.tap(find.text('Media'));
      await t.pumpAndSettle();
    }

    await media();
    const ways = [
      'Gallery',
      'Media pool',
      'Camera',
      'Files',
      'Voice',
      'Sounds',
      'YouTube video',
      'YouTube sound',
      'Web photos',
    ];
    for (final way in ways) {
      expect(find.text(way).hitTestable(), findsOneWidget);
    }
    // More than one row, and the other tools stay.
    expect({
      for (final w in ways) t.getCenter(find.text(w)).dy,
    }, hasLength(greaterThan(1)));
    expect(find.text('Split'), findsOneWidget);
    expect(find.byType(TimelineView).hitTestable(), findsNothing);
    // It goes with a second tap, and with the phone's Back button, which does
    // not leave the project.
    await media();
    expect(find.text('YouTube video'), findsNothing);
    await media();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('YouTube video'), findsNothing);
    expect(find.byType(TimelineView).hitTestable(), findsOneWidget);
    // Using one shows the timeline that it adds to.
    await media();
    await t.tap(find.text('Sounds'));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(20, 20));
    await t.pumpAndSettle();
    expect(find.text('YouTube video'), findsNothing);
    await t.scrollUntilVisible(
      find.text('Find tool'),
      100,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('tools')),
        matching: find.byType(Scrollable),
      ),
    );
    await t.ensureVisible(find.text('Find tool'));
    await t.pumpAndSettle();
    await t.tap(find.text('Find tool'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'voi');
    await t.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Voice'), findsOneWidget);
  });

  testWidgets('scopes need no selected clip', (t) async {
    await open(t);
    await t.tap(find.byTooltip('Timelines'));
    await t.pumpAndSettle();
    await t.tap(find.text('Scopes'));
    await t.pumpAndSettle();
    await t.tap(find.text('Waveform'));
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(ScopeView), findsOneWidget);
  });

  testWidgets('a selection is chosen, graded and deleted', (t) async {
    await open(t);
    await t.tap(find.bySemanticsLabel('Clip Photo'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.text('Selection'),
      60,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('tools')),
        matching: find.byType(Scrollable),
      ),
    );
    await t.tap(find.text('Selection'));
    await t.pumpAndSettle();
    expect(find.text('Effects'), findsNothing);
    // The way back to the timeline never scrolls away.
    final back = t.getTopLeft(find.text('Timeline'));
    await t.drag(find.byKey(const ValueKey('tools')), const Offset(-300, 0));
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text('Timeline')), back);
    await t.tap(find.text('Circle'));
    await t.pumpAndSettle();
    expect(find.text('Show it in red'), findsOneWidget);
    await t.tap(find.text('Colour').first);
    await t.pumpAndSettle();
    expect(find.text('Hold to see the original'), findsOneWidget);
    // Those are for a whole clip.
    expect(find.byTooltip('Use on all clips'), findsNothing);
    expect(find.text('Log'), findsNothing);
    await t.ensureVisible(find.text('Effects', skipOffstage: false));
    await t.pumpAndSettle();
    await t.tap(find.text('Effects'));
    await t.pumpAndSettle();
    await t.tap(find.text('Pixels'));
    await t.pumpAndSettle();
    final cards = t.widget<SampleCards>(find.byType(SampleCards)).cards;
    expect(
      [
        for (final c in cards)
          if (c.selected) c.name,
      ],
      ['Pixels'],
    );
    expect(cards.map((c) => c.name), isNot(contains('Shake')));
    final effects = find.ancestor(
      of: find.byType(SampleCards),
      matching: find.byType(ListView),
    );
    await t.drag(effects.first, const Offset(0, -300));
    await t.pumpAndSettle();
    expect(find.byType(Slider), findsOneWidget);
    await t.ensureVisible(find.byTooltip('Selections', skipOffstage: false));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Selections'));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete Circle'));
    await t.pumpAndSettle();
    expect(find.text('People'), findsOneWidget);
    expect(find.text('Effects'), findsNothing);
  });

  testWidgets('every timeline keeps its zoom', (t) async {
    await open(t);
    double zoom() => t.getSize(find.bySemanticsLabel('Clip Photo').first).width;
    final usual = zoom();
    await t.tap(find.byTooltip('Timelines'));
    await t.pumpAndSettle();
    await t.tap(find.text('Clone this timeline'));
    await t.pumpAndSettle();
    final a = await t.startGesture(const Offset(150, 650));
    final b = await t.startGesture(const Offset(210, 650));
    for (var i = 0; i < 6; i++) {
      await a.moveBy(const Offset(-10, 0));
      await b.moveBy(const Offset(10, 0));
    }
    await a.up();
    await b.up();
    await t.pumpAndSettle();
    final wide = zoom();
    expect(wide, greaterThan(usual * 1.3));
    await t.tap(find.text('Main'));
    await t.pumpAndSettle();
    expect(zoom(), usual);
    await t.tap(find.text('Main copy'));
    await t.pumpAndSettle();
    expect(zoom(), wide);
  });

  testWidgets('a pinch up and down changes the height of the tracks', (
    t,
  ) async {
    await open(t);
    Size size() => t.getSize(find.bySemanticsLabel('Clip Photo').first);
    final usual = size();
    expect(usual.height, 50);
    final at = t.getCenter(find.bySemanticsLabel('Clip Photo').first);
    Future<void> pinch(Offset from, Offset by) async {
      final a = await t.startGesture(at - from);
      final b = await t.startGesture(at + from);
      await t.pump();
      for (var i = 0; i < 6; i++) {
        await a.moveBy(-by);
        await b.moveBy(by);
        await t.pump();
      }
      await a.up();
      await b.up();
      await t.pumpAndSettle();
    }

    // Not quite straight, as fingers are.
    await pinch(const Offset(3, 30), const Offset(1, 5));
    final tall = size();
    expect(tall.height, greaterThan(usual.height * 1.5));
    expect(tall.width, usual.width);
    await pinch(const Offset(30, 3), const Offset(5, 1));
    expect(size().height, tall.height);
    expect(size().width, greaterThan(usual.width * 1.2));
    // Never too small to use.
    for (var i = 0; i < 4; i++) {
      await pinch(const Offset(3, 60), const Offset(0, -8));
    }
    expect(size().height, closeTo(54 * 0.7 - 4, 0.01));
  });

  testWidgets('the picture grows by its arrow and by a swipe', (t) async {
    await open(t);
    double width() => t.getSize(find.byType(PreviewView)).width;
    double height() => t.getSize(find.byType(PreviewView)).height;
    final small = height();
    expect(find.text('Split').hitTestable(), findsOneWidget);

    await t.tap(find.byTooltip('Large picture'));
    await t.pumpAndSettle();
    expect(width(), 360);
    expect(height(), greaterThan(small * 1.6));
    expect(find.text('Split').hitTestable(), findsNothing);
    expect(find.text('Export').hitTestable(), findsNothing);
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

  testWidgets('an open tool stays in the toolbar and is marked', (t) async {
    await open(t, smart: true);
    await t.tapAt(
      t.getTopLeft(find.bySemanticsLabel('Clip Photo')) + const Offset(60, 20),
    );
    await t.pumpAndSettle();
    final row = find.byKey(const ValueKey('tools'));
    Finder tool(String name) =>
        find.descendant(of: row, matching: find.text(name));
    bool marked(String name) =>
        t.getSemantics(tool(name)).flagsCollection.isSelected ==
        Tristate.isTrue;
    expect(marked('Adjust'), isFalse);
    await t.tap(tool('Adjust'));
    await t.pumpAndSettle();
    expect(marked('Adjust'), isTrue);
    expect(marked('Colour'), isFalse);
    // The one at the right edge is not pushed out by the Timeline button.
    expect(find.text('Timeline'), findsOneWidget);
    await t.tap(tool('Colour'));
    await t.pumpAndSettle();
    expect(marked('Colour'), isTrue);
    expect(marked('Adjust'), isFalse);
    expect(t.getBottomRight(tool('Colour')).dx, lessThanOrEqualTo(360));
    // The one that the edge cuts through comes into view.
    final scroll = find.descendant(of: row, matching: find.byType(Scrollable));
    await t.scrollUntilVisible(tool('Mask'), 40, scrollable: scroll);
    await t.pumpAndSettle();
    final place = t.state<ScrollableState>(scroll).position;
    place.jumpTo(place.pixels + t.getCenter(tool('Mask')).dx - 355);
    await t.pump();
    await t.tapAt(t.getCenter(tool('Mask')) - const Offset(8, 0));
    await t.pumpAndSettle();
    expect(marked('Mask'), isTrue);
    final box = find.ancestor(
      of: tool('Mask'),
      matching: find.byType(TextButton),
    );
    expect(t.getBottomRight(box).dx, lessThanOrEqualTo(360.5));
    // A second tap goes back to the timeline.
    await t.tap(tool('Mask'));
    await t.pumpAndSettle();
    expect(marked('Mask'), isFalse);
    expect(find.text('Timeline'), findsNothing);
    expect(find.bySemanticsLabel('Clip Photo'), findsOneWidget);
    // One with many parts opens at the first that can be used.
    await t.scrollUntilVisible(tool('AI tools'), 40, scrollable: scroll);
    await t.pumpAndSettle();
    await t.tap(tool('AI tools'));
    await t.pumpAndSettle();
    expect(marked('AI tools'), isTrue);
    expect(t.getBottomRight(tool('AI tools')).dx, lessThanOrEqualTo(360));
    expect(find.text('Cut out people'), findsOneWidget);
    await tab(t, 'Blur behind');
    expect(find.text('Blur the background'), findsOneWidget);
    // It is there again the next time.
    await t.tap(tool('AI tools'));
    await t.pumpAndSettle();
    expect(find.text('Blur the background'), findsNothing);
    await t.tap(tool('AI tools'));
    await t.pumpAndSettle();
    expect(find.text('Blur the background'), findsOneWidget);
  });

  testWidgets('an object is selected by touching it', (t) async {
    await open(t, smart: true);
    await t.tapAt(
      t.getTopLeft(find.bySemanticsLabel('Clip Photo')) + const Offset(60, 20),
    );
    await t.pumpAndSettle();
    Future<void> tool(String name) async {
      await t.scrollUntilVisible(
        find.text(name),
        80,
        scrollable: find
            .ancestor(of: find.text('Split'), matching: find.byType(Scrollable))
            .first,
      );
      await t.tap(find.text(name));
      await t.pumpAndSettle();
    }

    await tool('Selection');
    Future<void> press(String label) async {
      await Scrollable.ensureVisible(
        t.element(find.text(label)),
        alignment: 0.5,
      );
      await t.pumpAndSettle();
      await t.tap(find.text(label));
    }

    await t.scrollUntilVisible(
      find.text('Object'),
      80,
      scrollable: find.descendant(
        of: find.byType(SampleCards),
        matching: find.byType(Scrollable),
      ),
    );
    await press('Object');
    await t.pumpAndSettle();
    expect(find.textContaining('Tap the object'), findsOneWidget);
    expect(find.text('Use it'), findsNothing);
    await t.tapAt(t.getCenter(find.byType(PreviewView)));
    // Pictures and files are made outside of the test's own time.
    Future<void> wait() async {
      for (var i = 0; i < 5; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pumpAndSettle();
    }

    await wait();
    await press('Use it');
    await wait();
    expect(
      find.text(
        'Object 1, followed in every frame. Tap "Object" to '
        'choose another.',
      ),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('an object is erased by touching it', (t) async {
    await open(t, smart: true);
    await t.tapAt(
      t.getTopLeft(find.bySemanticsLabel('Clip Photo')) + const Offset(60, 20),
    );
    await t.pumpAndSettle();
    final row = t.element(
      find
          .ancestor(of: find.text('Split'), matching: find.byType(Scrollable))
          .first,
    );
    await t.scrollUntilVisible(
      find.text('AI tools'),
      80,
      scrollable: find.byElementPredicate((e) => e == row),
    );
    await Scrollable.ensureVisible(
      t.element(find.text('AI tools')),
      alignment: 0.5,
    );
    await t.pumpAndSettle();
    await t.tap(find.text('AI tools'));
    await t.pumpAndSettle();
    await tab(t, 'Enlarge');
    expect(find.text('2× the size'), findsOneWidget);
    expect(find.text('4× the size'), findsNothing);
    expect(scenes.last['range'], [0, 3000000]);
    await tab(t, 'Erase object');
    await t.pumpAndSettle();
    expect(find.textContaining('Tap the object'), findsOneWidget);
    // Only this clip is played now.
    expect(find.text('Editing this clip'), findsOneWidget);
    expect(scenes.last['range'], [0, 3000000]);
    expect(find.text('Other shapes'), findsNothing);
    Future<void> wait() async {
      for (var i = 0; i < 12; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    await t.tapAt(t.getCenter(find.byType(PreviewView)));
    await wait();
    await t.tap(find.text('Remove it'));
    await wait();
    // It did not work, but the object stays known to try again.
    expect(find.text('No room'), findsOneWidget);
    expect(find.text('Remove Object 1'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('panels have icons, and a double tap resets a slider', (t) async {
    await open(t);
    final c = t.widget<TimelineView>(find.byType(TimelineView)).controller;
    c.select(c.mainTrack.clips.first.id);
    await t.pumpAndSettle();
    Future<void> doubleTap(String label) async {
      final slider = find.byWidgetPredicate(
        (w) => w is Slider && w.label == label,
      );
      await t.tap(slider);
      await t.pump(const Duration(milliseconds: 80));
      await t.tap(slider);
      await t.pumpAndSettle();
    }

    /// The chips of the panel's parts, which all have an icon.
    void hasIcons(String first) {
      final chips = t.widgetList<ChoiceChip>(
        find.descendant(
          of: find
              .ancestor(
                of: find.widgetWithText(ChoiceChip, first),
                matching: find.byType(ListView),
              )
              .first,
          matching: find.byType(ChoiceChip, skipOffstage: false),
          skipOffstage: false,
        ),
      );
      expect(chips.length, greaterThan(2));
      expect(chips.every((chip) => chip.avatar is Icon), isTrue);
    }

    await t.tap(find.text('Adjust'));
    await t.pumpAndSettle();
    hasIcons('Picture');
    final tabs = find.byWidgetPredicate((w) => w is PanelTabs);
    await t.tap(find.descendant(of: tabs, matching: find.text('Perspective')));
    await t.pumpAndSettle();
    c.setProps({ClipProp.tiltY: 30});
    await t.pumpAndSettle();
    await t.tap(find.text('Make it flat'));
    await t.pumpAndSettle();
    expect(c.selected!.$2.props, isEmpty);
    await t.tap(find.descendant(of: tabs, matching: find.text('Picture')));
    await t.pumpAndSettle();
    c.setProps({ClipProp.rotation: 40});
    await t.pumpAndSettle();
    await doubleTap('Turn');
    expect(c.selected!.$2.props, isEmpty);

    await t.tap(find.text('Colour').last);
    await t.pumpAndSettle();
    hasIcons('Filters');
    final light = find.widgetWithText(ChoiceChip, 'Light');
    await t.dragUntilVisible(
      light,
      find.widgetWithText(ChoiceChip, 'LUT'),
      const Offset(-60, 0),
    );
    await t.ensureVisible(light);
    await t.pumpAndSettle();
    await t.tap(light);
    await t.pumpAndSettle();
    c.editGrade('grade_set', {'exposure': 1.0});
    await t.pumpAndSettle();
    await doubleTap('Exposure');
    expect(c.selected!.$2.grade.isNone, isTrue);
    c.undo();
    expect(c.selected!.$2.grade.props, {GradeProp.exposure: 1});
    await t.pumpAndSettle();
  });

  testWidgets('a text gets any colour, a shadow and a style', (t) async {
    await open(t);
    final c = t.widget<TimelineView>(find.byType(TimelineView)).controller;
    c.addText('Hello');
    await t.pumpAndSettle();
    TextContent text() => c.selected!.$2.text!;
    await t.tap(find.text('Edit text'));
    await t.pumpAndSettle();
    final tabs = find.byWidgetPredicate((w) => w is PanelTabs);
    Future<void> tab(String name) async {
      final chip = find.descendant(
        of: tabs,
        matching: find.text(name, skipOffstage: false),
        skipOffstage: false,
      );
      await t.ensureVisible(chip);
      await t.pumpAndSettle();
      await t.tap(chip);
      await t.pumpAndSettle();
    }

    await tab('Colour');
    await t.tap(find.bySemanticsLabel('Letters, any colour'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '#3366CC');
    await t.pumpAndSettle();
    expect(text().color, '#3366CC');
    await t.drag(find.bySemanticsLabel('Hue'), const Offset(60, 0));
    await t.pumpAndSettle();
    expect(text().color, isNot('#3366CC'));
    await t.tap(find.byTooltip('Done'));
    await t.pumpAndSettle();
    // All of that was one step.
    c.undo();
    expect(text().color, '#FFFFFF');

    await tab('Shadow');
    await t.tap(find.bySemanticsLabel('Colour #FF3B30'));
    await t.pumpAndSettle();
    expect(text().shadowColor, '#B0FF3B30');
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    expect(text().shadow, isFalse);
    expect(find.text('Blur'), findsNothing);

    await tab('Styles');
    await t.tap(find.text('Save this'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Mine');
    // Files are only written outside of the test's own time.
    await t.runAsync(() async {
      await t.tap(find.widgetWithText(FilledButton, 'Done'));
      await t.pump();
      for (var i = 0; i < 50 && c.textStyles.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await t.pump();
      }
    });
    await t.pumpAndSettle();
    expect(find.text('Mine'), findsOneWidget);
    await t.ensureVisible(find.text('Label'));
    await t.pumpAndSettle();
    await t.tap(find.text('Label'));
    await t.pumpAndSettle();
    expect(text().background, '#FFCC00');
    expect(text().text, 'Hello');
    await t.ensureVisible(find.text('Mine'));
    await t.pumpAndSettle();
    await t.tap(find.text('Mine'));
    await t.pumpAndSettle();
    expect((text().background, text().shadow), (null, false));
  });

  testWidgets('the volume follows a line with nodes', (t) async {
    await open(t);
    final c = t.widget<TimelineView>(find.byType(TimelineView)).controller;
    final media = c
        .run([
          const CommandCall('media_add', {
            'kind': 'audio',
            'path': '/none.m4a',
            'name': 'Song',
            'durationTicks': 10 * ticksPerSecond,
          }),
        ])!
        .createdIds
        .single;
    final clip = c
        .edit('clip_add', {
          'trackId': c.edit('track_add', {'kind': 'audio'})!.createdIds.single,
          'mediaId': media,
          'startFrame': 0,
        })!
        .createdIds
        .single;
    c.select(clip);
    await t.pumpAndSettle();
    await t.tap(find.text('Adjust'));
    await t.pumpAndSettle();
    await tab(t, 'Volume');
    final corner = t.getTopLeft(find.byType(VolumeGraph));
    final box = corner & Size(t.getSize(find.byType(VolumeGraph)).width, 150);
    Animated volume() => c.selected!.$2.prop(ClipProp.volume);
    Offset at(double x, double volume) => Offset(
      box.left + box.width * x,
      box.top + 10 + (box.height - 20) * (1 - volume / 2),
    );

    // The whole line, as long as it has no nodes.
    await t.dragFrom(at(0.5, 1), at(0, 0.5) - at(0, 1));
    await t.pumpAndSettle();
    expect(volume().moves, isFalse);
    expect(volume().fixed, closeTo(0.5, 0.02));
    c.undo();
    await t.pumpAndSettle();
    expect(volume().fixed, 1);

    await t.tapAt(at(0.25, 1));
    await t.pumpAndSettle();
    await t.tapAt(at(0.75, 1));
    await t.pumpAndSettle();
    expect([for (final k in volume().keys) k.value], [1, 1]);
    expect(volume().keys.first.at / ticksPerSecond, closeTo(2.5, 0.05));
    // A node goes where the finger goes, but not past its neighbour.
    await t.dragFrom(at(0.75, 1), at(0.1, 0.4) - at(0.75, 1));
    await t.pumpAndSettle();
    final [a, b] = volume().keys;
    expect(b.at - a.at, c.timeline.frameRate.toTicks(1));
    expect(b.value, closeTo(0.4, 0.02));
    // That was one step.
    c.undo();
    await t.pumpAndSettle();
    expect([for (final k in volume().keys) k.value], [1, 1]);
    // Between two nodes, both move.
    await t.dragFrom(at(0.5, 1), at(0, 1.5) - at(0, 1));
    await t.pumpAndSettle();
    expect(
      [for (final k in volume().keys) k.value],
      [closeTo(1.5, 0.02), closeTo(1.5, 0.02)],
    );
    await t.tapAt(at(0.75, 1.5));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Remove node'));
    await t.pumpAndSettle();
    expect(volume().keys, hasLength(1));
    await t.ensureVisible(find.text('Remove all nodes'));
    await t.pumpAndSettle();
    await t.tap(find.text('Remove all nodes'));
    await t.pumpAndSettle();
    expect((volume().moves, volume().fixed), (false, 1));
  });

  testWidgets('a clip gets an intro and an outro', (t) async {
    await open(t);
    final c = t.widget<TimelineView>(find.byType(TimelineView)).controller;
    c.select(c.mainTrack.clips.first.id);
    await t.pumpAndSettle();
    final tool = find.text('In and out');
    await t.scrollUntilVisible(
      tool,
      80,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('tools')),
        matching: find.byType(Scrollable),
      ),
    );
    await t.ensureVisible(tool);
    await t.pumpAndSettle();
    await t.tap(tool);
    await t.pumpAndSettle();
    expect(find.text('Appearing takes'), findsNothing);
    await t.tap(find.text('Fade').first);
    await t.pumpAndSettle();
    expect(c.selected!.$2.intro!.kind, TransitionKind.dissolve);
    expect(c.selected!.$2.outro, isNull);
    expect(find.text('Appearing takes'), findsOneWidget);
    await t.tap(find.text('None').first);
    await t.pumpAndSettle();
    expect(c.selected!.$2.intro, isNull);
  });

  testWidgets('adjustments are pasted in the parts that are chosen', (t) async {
    await open(t);
    await t.tap(find.text('Split'));
    await t.pumpAndSettle();
    await t.dragFrom(const Offset(300, 600), const Offset(-60, 0));
    await t.pumpAndSettle();
    await t.tap(find.text('Split'));
    await t.pumpAndSettle();
    final c = t.widget<TimelineView>(find.byType(TimelineView)).controller;
    final [first, second] = c.mainTrack.clips;
    c.edit('grade_set', {'clipId': first.id, 'exposure': 1.0});
    c.edit('clip_set', {'clipId': first.id, 'flipX': true});
    c.select(first.id);
    c.copy();
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Copied.'), findsOneWidget);
    // Not for the copied clip itself.
    expect(find.text('Paste adjustments', skipOffstage: false), findsNothing);
    c.select(second.id);
    await t.pumpAndSettle();
    final row = find.descendant(
      of: find.byKey(const ValueKey('tools')),
      matching: find.byType(Scrollable),
    );
    final tool = find.text('Paste adjustments');
    await t.scrollUntilVisible(tool, 80, scrollable: row);
    await t.ensureVisible(tool);
    await t.pumpAndSettle();
    await t.tap(tool);
    await t.pumpAndSettle();
    // Only what the copied clip has.
    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    await t.tap(find.text('Crop, corners and mirror'));
    await t.pump();
    await t.tap(find.text('Paste').last);
    await t.pumpAndSettle();
    final pasted = c.mainTrack.clips.last;
    expect(pasted.grade.props, {GradeProp.exposure: 1});
    expect(pasted.flipX, isFalse);
  });

  testWidgets('smart tools say why they cannot run', (t) async {
    await open(t);
    final row = find.descendant(
      of: find.byKey(const ValueKey('tools')),
      matching: find.byType(Scrollable),
    );
    Future<void> group(String name) async {
      await t.drag(row, const Offset(2000, 0));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text(name), 80, scrollable: row);
      await Scrollable.ensureVisible(t.element(find.text(name)));
      await t.pumpAndSettle();
      await t.tap(find.text(name));
      await t.pumpAndSettle();
    }

    Future<void> tapClip() async {
      await t.tapAt(
        t.getTopLeft(find.bySemanticsLabel('Clip Photo')) +
            const Offset(60, 20),
      );
      await t.pumpAndSettle();
    }

    // They all need a clip, so they come and go with the selection.
    expect(find.text('AI tools', skipOffstage: false), findsNothing);
    await t.drag(row, const Offset(-2000, 0));
    await t.pumpAndSettle();
    expect(find.text('Find tool'), findsOneWidget);
    expect(find.text('AI tools', skipOffstage: false), findsNothing);
    await tapClip();
    await group('AI tools');
    expect(find.text('Cut out'), findsOneWidget);
    // It works on every phone. Its better way needs the model, so only that
    // one is grey.
    expect(find.text('Cut out people'), findsOneWidget);
    expect(
      find.textContaining('needs more memory', skipOffstage: false),
      findsOneWidget,
    );
    await t.tap(find.text('Quick'));
    await t.pumpAndSettle();
    expect(t.widget<Switch>(find.byType(Switch)).value, isTrue);
    // A photo does not shake, whatever the phone can do.
    await tab(t, 'Stabilise');
    expect(find.text('This is only for videos'), findsOneWidget);
    await tab(t, 'Erase object');
    expect(
      find.textContaining('needs more memory', skipOffstage: false),
      findsNWidgets(2),
    );
    expect(find.textContaining('Tap the object'), findsNothing);
    // What was open stays.
    expect(find.text('Cut out people'), findsOneWidget);
    // They go away with the clip.
    final c = t.widget<AiPanel>(find.byType(AiPanel)).controller;
    c.select(null);
    await t.pumpAndSettle();
    expect(find.text('Cut out'), findsNothing);
    expect(find.text('AI tools', skipOffstage: false), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('a selected clip gets the marker, Media comes first', (t) async {
    await open(t);
    final row = find.descendant(
      of: find.byKey(const ValueKey('tools')),
      matching: find.byType(Scrollable),
    );
    void mediaFirst() => expect(
      t.getCenter(find.text('Media')).dx,
      lessThan(t.getCenter(find.text('Split')).dx),
    );
    mediaFirst();
    // Lower to look at, as easy to hit.
    final export = find.widgetWithText(FilledButton, 'Export');
    expect(t.getSize(export).height, 48);
    expect(
      t
          .getSize(find.descendant(of: export, matching: find.byType(Material)))
          .height,
      34,
    );
    await t.tapAt(
      t.getTopLeft(find.bySemanticsLabel('Clip Photo')) + const Offset(60, 20),
    );
    await t.pumpAndSettle();
    mediaFirst();
    await t.scrollUntilVisible(find.text('Clip marker'), 80, scrollable: row);
    await Scrollable.ensureVisible(t.element(find.text('Clip marker')));
    await t.pumpAndSettle();
    await t.tap(find.text('Clip marker'));
    await t.pumpAndSettle();
    final c = t.widget<TimelineView>(find.byType(TimelineView)).controller;
    expect(c.timeline.markers, isEmpty);
    expect(c.selected!.$2.markers, hasLength(1));

    await t.tap(find.byIcon(SceneIcons.marker));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Jump');
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(c.selected!.$2.markers.single.name, 'Jump');
    await t.tap(find.byIcon(SceneIcons.marker));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(TextButton, 'Delete').last);
    await t.pumpAndSettle();
    expect(c.selected!.$2.markers, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('what lies on top is added from one tool', (t) async {
    await open(t);
    expect(find.text('Stickers'), findsNothing);
    await t.scrollUntilVisible(
      find.text('Layers'),
      80,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('tools')),
        matching: find.byType(Scrollable),
      ),
    );
    await t.tap(find.text('Layers'));
    await t.pumpAndSettle();
    for (final layer in ['Text', 'Stickers', 'Draw', 'Colour layer']) {
      expect(
        find.widgetWithText(ChoiceChip, layer, skipOffstage: false),
        findsOneWidget,
      );
    }
    final c = t.widget<LayerPanel>(find.byType(LayerPanel)).controller;
    expect(find.text('Write text'), findsOneWidget);
    await tab(t, 'Stickers');
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('Arrow'));
    await t.pumpAndSettle();
    // It is on the picture, and there can be more.
    expect(c.timeline.tracks.expand((track) => track.clips), hasLength(2));
    expect(find.bySemanticsLabel('Arrow'), findsOneWidget);
    // Drawing takes the panel's place, and ends at the timeline.
    await tab(t, 'Draw');
    await t.tap(find.text('Start drawing'));
    await t.pumpAndSettle();
    expect(find.byType(LayerPanel), findsNothing);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(find.byType(TimelineView).hitTestable(), findsOneWidget);
    await t.tap(find.text('Layers'));
    await t.pumpAndSettle();
    await tab(t, 'Colour layer');
    await t.tap(find.text('Add a colour layer'));
    await t.pumpAndSettle();
    // It is graded at once.
    expect(find.text('Timeline'), findsOneWidget);
    expect(find.text('Editing this clip'), findsOneWidget);
  });
}
