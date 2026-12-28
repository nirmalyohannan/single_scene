import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_bridge/client.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/ai/ai_session.dart';
import 'package:single_scene/ai/ai_settings_page.dart';
import 'package:single_scene/ai/attachment.dart';
import 'package:single_scene/ai/auto_edit_page.dart';
import 'package:single_scene/ai/background.dart';
import 'package:single_scene/ai/chat.dart';
import 'package:single_scene/ai/edit_instructions.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/editor_controller.dart';
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/projects/project_tile.dart';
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
        memories: Directory('/nowhere/c'),
      );

  final sent = <(String, List<EditInstruction>)>[];
  AiChoice choice = (model: null, effort: null);
  String? working;

  @override
  bool paired = true;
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
  bool get busy => working != null;
  String? problem;
  @override
  Map<String, AiTool> get providers => {
    'claude': AiTool(
      id: 'claude',
      label: 'Claude Code',
      problem: problem,
      models: const [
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
    required bool useCopy,
    List<EditInstruction> instructions = const [],
    List<Attachment> attachments = const [],
  }) => sent.add((text, instructions));

  void change(VoidCallback what) {
    what();
    notifyListeners();
  }
}

class _NoChats extends ChatStore {
  _NoChats(super.projects);
  @override
  Future<List<Chat>> list(String projectId) async => [
    if (projectId == 'with chats')
      for (final name in ['First', 'Second'])
        Chat(
          id: name,
          updated: DateTime(2026),
          messages: [
            ChatMessage(fromUser: true, turnId: name, text: name, done: true),
            ChatMessage(
              fromUser: false,
              turnId: name,
              text: '$name **answer**',
              done: true,
              ai: 'Claude Code · Opus',
            ),
          ],
        ),
  ];
  @override
  Future<void> tidy(String projectId) async {}
}

class _Projects extends ProjectStore {
  _Projects() : super(Directory('/nowhere'));
  @override
  Future<List<ProjectSummary>> list() async => [
    for (final id in ['a', 'b']) ProjectSummary(id, 'Film $id', DateTime(2026)),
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

    // It is clear why nothing can be sent.
    bool canSend() =>
        t
            .widget<IconButton>(
              find.ancestor(
                of: find.byTooltip('Send'),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed !=
        null;
    expect(canSend(), isTrue);
    ai.change(() => ai.working = 'other');
    await t.pumpAndSettle();
    expect(
      find.text('The AI is still working in another project'),
      findsOneWidget,
    );
    expect(canSend(), isFalse);
    ai.change(() {
      ai.working = null;
      ai.problem = 'Claude Code is not signed in';
    });
    await t.pumpAndSettle();
    expect(find.text('Claude Code is not signed in'), findsOneWidget);
    expect(canSend(), isFalse);

    ai.change(() => ai.connected = false);
    await t.pumpAndSettle();
    expect(find.text('Your computer does not answer'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('chats can be read without a computer', (t) async {
    ai.paired = false;
    final c = EditorController(
      Project(
        id: 'with chats',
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
      _Projects(),
      MediaEngine(),
    );
    await show(t, AutoEditPage(session: ai, controller: c));
    await t.pumpAndSettle();
    expect(find.text('First answer'), findsOneWidget);
    expect(find.text('Claude Code · Opus'), findsOneWidget);
    expect(find.text('Connect to your computer'), findsOneWidget);
    expect(find.byTooltip('Send'), findsNothing);
    await t.tap(find.text('Or use an API key'));
    await t.pumpAndSettle();
    expect(find.text('Use an API key'), findsOneWidget);
    expect(t.widget<TextField>(find.byType(TextField)).obscureText, isTrue);
    await t.pageBack();
    await t.pumpAndSettle();

    // Deleting another chat stays in this one.
    await t.tap(find.byTooltip('Earlier chats'));
    await t.pumpAndSettle();
    await t.tap(find.text('Second'));
    await t.pumpAndSettle();
    expect(find.text('Second answer'), findsOneWidget);
    await t.tap(find.byTooltip('Earlier chats'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Delete chat').first);
    await t.pumpAndSettle();
    expect(find.text('Second answer'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('the settings choose model and effort', (t) async {
    t.view.physicalSize = const Size(1200, 3000);
    addTearDown(t.view.reset);
    await show(t, AiSettingsPage(session: ai));
    expect(find.text('Studio'), findsOneWidget);
    await t.tap(find.text('Opus'));
    await t.pumpAndSettle();
    // Reaching the computer from elsewhere is explained.
    await t.tap(find.text('Use it away from home'));
    await t.pumpAndSettle();
    expect(find.textContaining('Install Tailscale'), findsOneWidget);
    await t.tap(find.text('Use it away from home'));
    await t.pumpAndSettle();
    final page = find.byType(Scrollable).first;
    await t.scrollUntilVisible(find.text('Very high'), 200, scrollable: page);
    await t.pumpAndSettle();
    await t.tap(find.text('Very high'));
    await t.pumpAndSettle();
    expect(ai.choice, (model: 'opus', effort: 'xhigh'));
    await t.scrollUntilVisible(
      find.text('Connect to another computer'),
      -200,
      scrollable: page,
    );
    await t.pumpAndSettle();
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
        of: find.widgetWithText(ProjectTile, 'Film b'),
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
