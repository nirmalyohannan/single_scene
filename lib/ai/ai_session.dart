import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:scene_bridge/client.dart';
import 'package:scene_core/scene_core.dart';

import '../editor/editor_controller.dart';
import 'background.dart';
import 'chat.dart';

class _Turn {
  _Turn(this.id, this.controller, this.chat, this.reply, this.host);
  final String id;
  final EditorController controller;
  final Chat chat;
  final ChatMessage reply;
  final ToolHost host;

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
  }) {
    _background.onStop = stop;
  }

  final ChatStore chats;
  final Background _background;
  final File _pairingFile;

  PhoneClient? _client;
  Pairing? _pairing;
  Map<String, String> _providers = const {};
  _Turn? _turn;
  Timer? _saveTimer;
  Future<void> _saving = Future.value();
  final _released = <EditorController>{};

  bool get paired => _pairing != null;
  bool get connected => _client?.connected ?? false;

  /// Id and label of the AI tools on the computer.
  Map<String, String> get providers => _providers;
  bool get busy => _turn != null;
  Chat? get runningChat => _turn?.chat;
  String? get busyChatId => _turn?.chat.id;
  String? get busyProjectId => _turn?.controller.project.id;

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
      _pairing = Pairing.decode(await _pairingFile.readAsString());
    } on Object {
      return; // Not paired yet.
    }
    _connect();
  }

  /// Throws [FormatException] if [code] is not a pairing code.
  Future<void> pair(String code) async {
    final pairing = Pairing.decode(code.trim());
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
    _providers = const {};
    await client?.close();
  }

  void retryNow() => _client?.retryNow();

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
  }) {
    final client = _client;
    if (client == null || _turn != null) return;
    final id = randomId();
    if (chat.provider != provider) chat.sessionId = null;
    chat.provider = provider;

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
      text,
    ].join('\n\n');

    final reply = ChatMessage(fromUser: false, turnId: id);
    chat.messages
      ..add(ChatMessage(fromUser: true, turnId: id, text: text, done: true))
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
    )..copied = copied;
    unawaited(_background.begin(controller.project.name));
    client.prompt(
      turnId: id,
      provider: provider,
      text: prompt,
      sessionId: chat.sessionId,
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
      '[From the app: timeline "${target.name}" (id ${target.id}) is open, '
          'playhead at frame '
          '${target.frameRate.floorFrame(c.position.value)}.',
      if (selected != null) 'Clip $selected is selected.',
      if (useCopy)
        'Edit this timeline. It is a copy made for you; the others are '
            'read-only.]'
      else
        'Edit this timeline unless asked otherwise.]',
    ].join(' ');
  }

  /// For an AI tool that does not know this conversation.
  static String _earlier(Chat chat) {
    final text = [
      for (final m in chat.messages)
        if (m.text.isNotEmpty) '${m.fromUser ? 'User' : 'You'}: ${m.text}',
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
    _finish(turn, 'Stopped');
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
    if (name == ToolHost.viewFrames) return _view(turn, args);
    final before = turn.controller.editor.revision;
    final result = turn.host.call(name, args, turnId: turnId, callId: callId);
    if (turn.controller.editor.revision != before) {
      turn.reply.edits++;
      turn.controller.editedOutside();
      _save(now: true);
      notifyListeners();
    }
    return [
      {'type': 'text', 'text': jsonEncode(result)},
    ];
  }

  Future<List<Map<String, Object?>>> _view(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    if (!turn.chat.showsVideo) {
      throw const EditException(
        'The user has not allowed you to see the video. They can turn on '
        '"Show frames to AI" in this chat.',
      );
    }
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
        {'type': 'text', 'text': 'Frame ${frames[i]}'},
        {
          'type': 'image',
          'data': base64Encode(picture),
          'mimeType': 'image/jpeg',
        },
      ],
    ];
  }

  void _onEvent(BridgeEvent event) {
    final turn = _turn;
    switch (event) {
      case BridgeStatus(:final connected, :final providers):
        if (connected) _providers = providers;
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
