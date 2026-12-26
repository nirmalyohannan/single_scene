import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_bridge/client.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/ai/ai_session.dart';
import 'package:single_scene/ai/ai_settings_page.dart';
import 'package:single_scene/ai/auto_edit_page.dart';
import 'package:single_scene/ai/background.dart';
import 'package:single_scene/ai/chat.dart';
import 'package:single_scene/ai/edit_instructions.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/editor_controller.dart';
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/projects/projects_page.dart';
import 'package:single_scene/theme.dart';
import 'package:single_scene/widgets/working_border.dart';

/// A session with a computer, without a network.
class _Ai extends AiSession {
  _Ai(Directory folder)
    : super(
        chats: _NoChats(folder),
        background: Background(),
        pairingFile: File('/nowhere/a'),
        choicesFile: File('/nowhere/b'),
      );

  final sent = <(String, List<EditInstruction>)>[];
  AiChoice choice = (model: null, effort: null);
  String? working;

  @override
  bool get paired => true;
  @override
  bool connected = true;
  @override
  String get computer => 'Studio';
  @override
  Pairing get pairing =>
      const Pairing(hosts: ['10.0.0.2'], port: 1, token: 't', fingerprint: 'f');
  @override
  String? get busyProjectId => working;
  @override
  Map<String, AiTool> get providers => const {
    'claude': AiTool(
      id: 'claude',
      label: 'Claude Code',
      models: [
        AiModel('haiku', 'Haiku', efforts: ['low', 'xhigh']),
        AiModel('opus', 'Opus', efforts: ['low', 'xhigh']),
      ],
    ),
  };
  @override
  AiTool? get provider => providers.values.first;
  @override
  AiChoice choiceFor(AiTool tool) => choice;
  @override
  Future<void> choose(String provider, AiChoice choice) async {
    this.choice = choice;
    notifyListeners();
  }

  @override
  void send(
    EditorController controller,
    Chat chat,
    String text, {
    required String provider,
    required bool useCopy,
    List<EditInstruction> instructions = const [],
    List<MediaItem> references = const [],
  }) => sent.add((text, instructions));

  void change(VoidCallback what) {
    what();
    notifyListeners();
  }
}

class _NoChats extends ChatStore {
  _NoChats(super.projects);
  @override
  Future<List<Chat>> list(String projectId) async => [];
}

class _Projects extends ProjectStore {
  _Projects() : super(Directory('/nowhere'));
  @override
  Future<List<ProjectSummary>> list() async => [
    for (final id in ['a', 'b'])
      ProjectSummary(id, 'Film $id', DateTime(2026)),
  ];
}

void main() {
  late _Ai ai;

  setUp(() {
    for (final name in ['engine', 'background']) {
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
          .setMockMethodCallHandler(
            MethodChannel('single_scene/$name'),
            (_) async => null,
          );
    }
    ai = _Ai(Directory('/nowhere'));
  });

  Future<void> show(WidgetTester t, Widget page) =>
      t.pumpWidget(MaterialApp(theme: sceneTheme(), home: page));

  testWidgets('instructions are chosen from a list and sent', (t) async {
    final store = _Projects();
    final c = EditorController(
      Project(
        id: 'p',
        name: 'P',
        timelines: [
          Timeline(
            id: 't',
            name: 'Main',
            width: 1080,
            height: 1920,
            frameRate: const FrameRate(30),
            tracks: [Track(id: 'v', kind: TrackKind.video)],
          ),
        ],
      ),
      store,
      MediaEngine(),
    );
    await show(t, AutoEditPage(session: ai, controller: c));
    await t.pumpAndSettle();
    expect(find.text('Auto Edit'), findsOneWidget);
    await t.tap(find.byTooltip('Send'));
    expect(ai.sent, isEmpty);

    await t.tap(find.byTooltip('Add to the request'));
    await t.pumpAndSettle();
    await t.tap(find.text('Instructions'));
    await t.pumpAndSettle();
    await t.tap(find.text('Travel'));
    await t.tap(find.text('Editing style'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cinematic'));
    await t.pumpAndSettle();
    await t.tap(find.text('Add 2'));
    await t.pumpAndSettle();
    expect(find.text('Travel'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'Short, please');
    await t.tap(find.byTooltip('Send'));
    expect(ai.sent.single.$1, 'Short, please');
    expect(ai.sent.single.$2.map((i) => i.title), ['Travel', 'Cinematic']);

    ai.change(() => ai.connected = false);
    await t.pumpAndSettle();
    expect(find.text('Your computer does not answer'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('the settings choose model and effort', (t) async {
    await show(t, AiSettingsPage(session: ai));
    expect(find.text('Studio'), findsOneWidget);
    await t.tap(find.text('Opus'));
    await t.pumpAndSettle();
    await t.tap(find.text('Very high'));
    await t.pumpAndSettle();
    expect(ai.choice, (model: 'opus', effort: 'xhigh'));
    await t.tap(find.text('Connect to another computer'));
    await t.pumpAndSettle();
    expect(find.text('Pairing code'), findsOneWidget);
  });

  testWidgets('the project that the AI edits is marked', (t) async {
    await show(
      t,
      ProjectsPage(store: _Projects(), engine: MediaEngine(), ai: ai),
    );
    await t.pumpAndSettle();
    expect(find.byType(WorkingBadge), findsNothing);
    ai.change(() => ai.working = 'b');
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(t.binding.hasScheduledFrame, isTrue, reason: 'it moves');
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Film b'),
        matching: find.byType(WorkingBadge),
      ),
      findsOneWidget,
    );
    ai.change(() => ai.working = null);
    await t.pumpAndSettle();
    expect(find.byType(WorkingBadge), findsNothing);
  });

  test('every instruction has its own title', () {
    final titles = [
      for (final list in editInstructions.values)
        for (final i in list) i.title,
    ];
    expect(titles.toSet(), hasLength(titles.length));
  });
}
