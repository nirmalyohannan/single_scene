import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:scene_bridge/client.dart';
import 'package:scene_core/scene_core.dart';

import '../editor/editor_controller.dart';
import '../editor/sounds_sheet.dart' show soundEffects;
import 'background.dart';
import 'chat.dart';
import 'edit_instructions.dart';

/// A model and an effort, or null for the AI tool's own choice.
typedef AiChoice = ({String? model, String? effort});

extension CommonEfforts on AiTool {
  /// The efforts that every model of this tool has.
  List<String> get commonEfforts => [
    for (final e in models.firstOrNull?.efforts ?? const <String>[])
      if (models.every((m) => m.efforts.contains(e))) e,
  ];
}

class _Turn {
  _Turn(
    this.id,
    this.controller,
    this.chat,
    this.reply,
    this.host,
    this.target,
  );
  final String id;
  final EditorController controller;
  final Chat chat;
  final ChatMessage reply;
  final ToolHost host;

  /// The timeline to edit.
  final String target;

  /// Whether prompts come from AI apps on the computer, until it is stopped.
  bool get isDesktop => chat.provider == desktopProvider;

  /// Which edits are undone together. A desktop app does not say where its
  /// requests begin, so there a pause starts a new group.
  late String group = isDesktop ? randomId() : id;
  final sinceCall = Stopwatch();

  /// Set if a copy was made: it, the original, and the revision after copying.
  ({String copy, String original, int revision})? copied;
}

/// The connection to the computer and the request it is working on.
///
/// Belongs to the app, not to a screen, so a request goes on after the user
/// leaves the editor or closes the app.
class AiSession extends ChangeNotifier {
  AiSession({
    required this.chats,
    required this._background,
    required this._pairingFile,
    required this._choicesFile,
  }) {
    _background.onStop = stop;
  }

  final ChatStore chats;
  final Background _background;
  final File _pairingFile;
  final File _choicesFile;

  PhoneClient? _client;
  Pairing? _pairing;
  Map<String, AiTool> _tools = const {};
  var _computer = '';
  String? _provider;
  final _choices = <String, AiChoice>{};
  _Turn? _turn;
  Timer? _saveTimer;
  Timer? _idle;
  Future<void> _saving = Future.value();
  final _released = <EditorController>{};

  bool get paired => _pairing != null;
  Pairing? get pairing => _pairing;
  bool get connected => _client?.connected ?? false;

  /// The computer's name, once it was reached.
  String get computer => _computer;

  /// The AI tools on the computer, by id.
  Map<String, AiTool> get providers => _tools;

  /// The AI tool to use.
  AiTool? get provider => _tools[_provider] ?? _tools.values.firstOrNull;

  /// The model and effort to use with an AI tool, where it still has them.
  AiChoice choiceFor(AiTool tool) {
    final choice = _choices[tool.id];
    final model = tool.models.where((m) => m.id == choice?.model).firstOrNull;
    return (
      model: model?.id,
      effort: (model?.efforts ?? tool.commonEfforts).contains(choice?.effort)
          ? choice?.effort
          : null,
    );
  }

  Future<void> chooseProvider(String id) {
    _provider = id;
    return _saveChoices();
  }

  Future<void> choose(String provider, AiChoice choice) {
    _choices[provider] = choice;
    return _saveChoices();
  }

  Future<void> _saveChoices() async {
    notifyListeners();
    await _choicesFile.writeAsString(
      jsonEncode({
        'provider': _provider,
        'tools': {
          for (final MapEntry(:key, value: (:model, :effort))
              in _choices.entries)
            key: {'model': model, 'effort': effort},
        },
      }),
    );
  }

  bool get busy => _turn != null;
  Chat? get runningChat => _turn?.chat;
  String? get busyChatId => _turn?.chat.id;
  String? get busyProjectId => _turn?.controller.project.id;
  String? get busyTimelineId => _turn?.target;

  /// The open project the AI is editing, to show it again on return.
  EditorController? controllerFor(String projectId) {
    final controller = _turn?.controller;
    if (controller == null || controller.project.id != projectId) return null;
    _released.remove(controller);
    return controller;
  }

  /// Closes a project, once the AI no longer needs it.
  void release(EditorController controller) {
    if (_turn?.controller != controller) return controller.dispose();
    _released.add(controller);
    unawaited(controller.suspend());
  }

  // Pairing

  Future<void> load() async {
    try {
      final json = jsonDecode(await _choicesFile.readAsString()) as Map;
      _provider = json['provider'] as String?;
      for (final MapEntry(:key, :value) in (json['tools'] as Map).entries) {
        _choices[key as String] = (
          model: (value as Map)['model'] as String?,
          effort: value['effort'] as String?,
        );
      }
    } on Object {
      // Nothing chosen yet.
    }
    try {
      _pairing = Pairing.decode(await _pairingFile.readAsString());
    } on Object {
      return; // Not paired yet.
    }
    _connect();
  }

  bool isPairedWith(String code) => _pairing?.encode() == code;

  /// Throws [FormatException] if [code] is not a pairing code.
  Future<void> pair(String code) async {
    final pairing = Pairing.decode(code.trim());
    if (pairing.fingerprint != _pairing?.fingerprint) stop();
    await _pairingFile.writeAsString(pairing.encode(), flush: true);
    await _disconnect();
    _pairing = pairing;
    _connect();
    notifyListeners();
  }

  Future<void> unpair() async {
    stop();
    await _disconnect();
    _pairing = null;
    if (_pairingFile.existsSync()) await _pairingFile.delete();
    notifyListeners();
  }

  void _connect() {
    _client = PhoneClient(
      pairing: _pairing!,
      tools: ToolHost.tools,
      runTool: _runTool,
    )..events.listen(_onEvent);
    _client!.start();
  }

  Future<void> _disconnect() async {
    final client = _client;
    _client = null;
    _tools = const {};
    _computer = '';
    await client?.close();
  }

  void retryNow() => _client?.retryNow();

  /// Deletes a chat, also what the AI tool on the computer keeps of it.
  Future<void> deleteChat(String projectId, Chat chat) async {
    if (chat case Chat(:final provider?, :final sessionId?)
        when chat.computer == _pairing?.fingerprint) {
      _client?.forget(provider, sessionId);
    }
    await chats.delete(projectId, chat.id);
  }

  /// Whether a request can go on for long with the screen off.
  Future<bool> mayRunInBackground() => _background.isAllowed();
  Future<void> askToRunInBackground() => _background.askToBeAllowed();

  // Requests

  /// Sends a request about the open timeline.
  ///
  /// With [useCopy] the AI edits a copy, and the app refuses its changes to
  /// every other timeline.
  void send(
    EditorController controller,
    Chat chat,
    String text, {
    required String provider,
    required bool useCopy,
    List<EditInstruction> instructions = const [],
    List<MediaItem> references = const [],
  }) {
    final client = _client;
    if (client == null || _turn != null) return;
    final id = randomId();
    final computer = _pairing!.fingerprint;
    if (chat.provider != provider ||
        chat.computer != computer ||
        // A day earlier than the computer deletes it.
        DateTime.now().difference(chat.updated) >
            sessionLife - const Duration(days: 1)) {
      chat.sessionId = null;
    }
    chat
      ..provider = provider
      ..computer = computer
      ..references.addAll(references);

    final original = controller.timeline;
    ({String copy, String original, int revision})? copied;
    if (useCopy && !chat.timelineIds.contains(original.id)) {
      final made = controller.run([
        CommandCall('timeline_clone', {
          'timelineId': original.id,
          'name': '${original.name} AI',
        }),
      ], group: id);
      if (made == null) return;
      copied = (
        copy: made.createdIds.first,
        original: original.id,
        revision: made.revision,
      );
      chat.timelineIds.add(copied.copy);
      controller.openTimeline(copied.copy, position: controller.position.value);
    }
    final target = controller.timeline;
    final prompt = [
      if (chat.sessionId == null && chat.messages.isNotEmpty) _earlier(chat),
      _context(controller, target, useCopy: useCopy),
      ?_attached(chat.sessionId == null ? chat.references : references),
      if (instructions.isNotEmpty)
        '${['[Instructions the user chose:', for (final i in instructions) '${i.title}: ${i.text}'].join('\n')}]',
      if (text.isNotEmpty) text,
    ].join('\n\n');

    final reply = ChatMessage(fromUser: false, turnId: id);
    chat.messages
      ..add(
        ChatMessage(
          fromUser: true,
          turnId: id,
          text: text,
          done: true,
          instructions: [for (final i in instructions) i.title],
          references: [for (final r in references) r.id],
        ),
      )
      ..add(reply);
    _turn = _Turn(
      id,
      controller,
      chat,
      reply,
      ToolHost(
        controller.editor,
        readOnlyTimelines: {
          if (useCopy)
            for (final t in controller.project.timelines)
              if (!chat.timelineIds.contains(t.id)) t.id,
        },
      ),
      target.id,
    )..copied = copied;
    _watchIdle();
    unawaited(_background.begin(controller.project.name));
    final tool = _tools[provider];
    final choice = tool == null ? null : choiceFor(tool);
    client.prompt(
      turnId: id,
      provider: provider,
      text: prompt,
      sessionId: chat.sessionId,
      model: choice?.model,
      effort: choice?.effort,
    );
    _save(now: true);
    notifyListeners();
  }

  static String _context(
    EditorController c,
    Timeline target, {
    required bool useCopy,
  }) {
    final selected = c.selected?.$2.id;
    return [
      if (c.timeline.id == target.id)
        '[From the app: timeline "${target.name}" (id ${target.id}) is open, '
            'playhead at frame '
            '${target.frameRate.floorFrame(c.position.value)}.'
      else
        '[From the app: the timeline to edit is "${target.name}" '
            '(id ${target.id}).',
      if (selected != null) 'Clip $selected is selected.',
      if (useCopy)
        'Edit this timeline. It is a copy made for you; the others are '
            'read-only.]'
      else
        'Edit this timeline unless asked otherwise.]',
    ].join(' ');
  }

  static String? _attached(List<MediaItem> references) {
    if (references.isEmpty) return null;
    final list = [
      for (final r in references)
        r.kind == MediaKind.image
            ? '${r.id} (photo)'
            : '${r.id} (video, '
                  '${(r.duration / ticksPerSecond).toStringAsFixed(1)} s)',
    ].join(', ');
    return '[References the user attached, for view_reference: $list]';
  }

  /// For an AI tool that does not know this conversation.
  static String _earlier(Chat chat) {
    final text = [
      for (final m in chat.messages)
        if (m.text.isNotEmpty || m.instructions.isNotEmpty)
          '${m.fromUser ? 'User' : 'You'}: '
              '${[...m.instructions, m.text].join('. ')}',
    ].join('\n');
    const limit = 6000;
    final recent = text.length > limit
        ? text.substring(text.length - limit)
        : text;
    return '[Earlier in this conversation:\n$recent]';
  }

  void stop() {
    final turn = _turn;
    if (turn == null) return;
    _client?.stop(turn.id);
    // For desktop apps this is the normal end.
    _finish(turn, turn.isDesktop ? null : 'Stopped');
  }

  /// Desktop apps never say that they are done, and the phone should not stay
  /// awake for nothing.
  void _watchIdle() {
    _idle?.cancel();
    final turn = _turn;
    if (turn == null || !turn.isDesktop) return;
    _idle = Timer(const Duration(minutes: 30), () {
      if (_turn != turn) return;
      turn.reply.text = 'Ended after 30 minutes without use';
      stop();
    });
  }

  Future<List<Map<String, Object?>>> _runTool(
    String name,
    Map<String, Object?> args, {
    required String turnId,
    required String callId,
  }) async {
    final turn = _turn;
    if (turn == null || turn.id != turnId) {
      throw const EditException('The request ended');
    }
    _watchIdle();
    if (turn.isDesktop && turn.sinceCall.elapsed > const Duration(minutes: 1)) {
      turn.group = randomId();
    }
    turn.sinceCall
      ..reset()
      ..start();
    switch (name) {
      case ToolHost.viewFrames:
        return _viewFrames(turn, args);
      case ToolHost.contactSheet:
        return _contactSheet(turn, args);
      case ToolHost.transcript:
        return _transcript(turn, args);
      case ToolHost.viewReference:
        return _viewReference(turn, args);
    }
    final c = turn.controller;
    final before = c.editor.revision;
    final result = name == ToolHost.addSoundEffect
        ? await _addEffect(turn, args)
        : turn.host.call(name, args, turnId: turn.group, callId: callId);
    if (c.editor.revision != before) {
      turn.reply.edits++;
      c.editedOutside();
      _save(now: true);
      notifyListeners();
    }
    return [
      _text(jsonEncode(result)),
      if (turn.isDesktop && name == 'get_project')
        _text(
          _context(
            c,
            c.project.timelines.where((t) => t.id == turn.target).firstOrNull ??
                c.timeline,
            useCopy: turn.host.readOnlyTimelines.isNotEmpty,
          ),
        ),
    ];
  }

  static Map<String, Object?> _text(String text) => {
    'type': 'text',
    'text': text,
  };

  static Map<String, Object?> _picture(Uint8List jpeg) => {
    'type': 'image',
    'data': base64Encode(jpeg),
    'mimeType': 'image/jpeg',
  };

  static Future<List<Map<String, Object?>>> _viewFrames(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final (timeline, frames) = turn.host.framesToView(args);
    final pictures = await turn.controller.stills(
      timeline,
      frames,
      longest: switch (frames.length) {
        1 => 1024,
        <= 4 => 640,
        _ => 384,
      },
    );
    return [
      for (final (i, picture) in pictures.indexed) ...[
        _text('Frame ${frames[i]}'),
        _picture(picture),
      ],
    ];
  }

  static Future<List<Map<String, Object?>>> _contactSheet(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final (timeline, times) = turn.host.sheetToView(args);
    final edited = args['timelineId'] != null;
    final labels = [
      for (final t in times)
        [
          '${(t / ticksPerSecond).toStringAsFixed(2)}s',
          if (edited) 'f${timeline.frameRate.floorFrame(t)}',
        ].join(' '),
    ];
    return [
      _sheetText(timeline, labels),
      _picture(await turn.controller.contactSheet(timeline, times, labels)),
    ];
  }

  static Map<String, Object?> _sheetText(
    Timeline timeline,
    List<String> labels,
  ) => _text(
    '${timeline.name}, '
    '${(timeline.duration / ticksPerSecond).toStringAsFixed(2)} s. '
    'Left to right, then down: ${labels.join(', ')}',
  );

  static Future<List<Map<String, Object?>>> _viewReference(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final reference = turn.chat.references.firstWhere(
      (r) => r.id == args['referenceId'],
      orElse: () =>
          throw EditException('No reference "${args['referenceId']}"'),
    );
    final whole = ToolHost.timelineOf(reference);
    if (reference.kind == MediaKind.image) {
      final [picture] = await turn.controller.stills(
        whole,
        [0],
        longest: 1024,
        reference: reference,
      );
      return [_picture(picture)];
    }
    final (timeline, times) = ToolHost.partToView(whole, args);
    final labels = [
      for (final t in times) '${(t / ticksPerSecond).toStringAsFixed(2)}s',
    ];
    return [
      _sheetText(timeline, labels),
      _picture(
        await turn.controller.contactSheet(
          timeline,
          times,
          labels,
          reference: reference,
        ),
      ),
    ];
  }

  static Future<Map<String, Object?>> _addEffect(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final (:timeline, :name, :frame, :volume) = turn.host.effectToAdd(args);
    final clip = await turn.controller.placeEffect(
      timeline.id,
      name,
      frame,
      title: soundEffects[name]!,
      volume: volume,
      group: turn.group,
    );
    return {
      'revision': turn.controller.editor.revision,
      'createdIds': [clip],
    };
  }

  static Future<List<Map<String, Object?>>> _transcript(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final words = await turn.controller.wordsOf(
      turn.host.sourceToView(args),
      language: args['language'] as String?,
    );
    return [
      _text(
        words.isEmpty
            ? 'No speech was found'
            : jsonEncode([
                for (final (at, word) in words)
                  [(at / ticksPerSecond * 100).round() / 100, word],
              ]),
      ),
    ];
  }

  void _onEvent(BridgeEvent event) {
    final turn = _turn;
    switch (event) {
      case BridgeStatus(:final connected, :final providers, :final computer):
        if (connected) {
          _tools = providers;
          _computer = computer;
        }
      case TurnText(:final turnId, :final text) when turnId == turn?.id:
        turn!.reply.text += text;
        _save();
      case TurnSession(:final turnId, :final sessionId) when turnId == turn?.id:
        turn!.chat.sessionId = sessionId;
        _save();
      case TurnDone(:final turnId, :final error) when turnId == turn?.id:
        _finish(turn!, error);
      default:
        return; // From a request that already ended.
    }
    notifyListeners();
  }

  void _finish(_Turn turn, String? error) {
    _idle?.cancel();
    final controller = turn.controller;
    final copied = turn.copied;
    if (copied != null && controller.editor.revision == copied.revision) {
      // Nothing was edited, so the copy is of no use.
      controller.editor.undoGroup(turn.id);
      turn.chat.timelineIds.remove(copied.copy);
      controller
        ..editedOutside()
        ..openTimeline(copied.original);
    }
    turn.reply
      ..done = true
      ..error = error;
    // The AI tool may have lost the conversation. Next time, start a new one
    // that includes what was said.
    if (error != null && turn.reply.text.isEmpty && turn.reply.edits == 0) {
      turn.chat.sessionId = null;
    }
    _save(now: true);
    _turn = null;
    if (_released.remove(controller)) controller.dispose();
    unawaited(_saving.then((_) => _background.end()));
    notifyListeners();
  }

  /// Saves the running chat. Text arrives in small pieces, so it can wait.
  void _save({bool now = false}) {
    final turn = _turn;
    if (turn == null) return;
    if (!now) {
      _saveTimer ??= Timer(const Duration(seconds: 1), () => _save(now: true));
      return;
    }
    _saveTimer?.cancel();
    _saveTimer = null;
    turn.chat.updated = DateTime.now();
    final project = turn.controller.project.id;
    _saving = _saving
        .then((_) => chats.save(project, turn.chat))
        .catchError((Object _) {});
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    unawaited(_disconnect());
    super.dispose();
  }
}
