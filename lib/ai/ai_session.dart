import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:scene_bridge/client.dart';
import 'package:scene_core/scene_core.dart';

import '../audio/audio_source.dart';
import '../audio/playlists.dart';
import '../audio/search_filter.dart';
import '../audio/youtube.dart';
import '../editor/editor_controller.dart';
import '../editor/depth_tools.dart' show blurBehind;
import '../editor/follow.dart';
import '../editor/follow_panels.dart' show hideObject;
import '../editor/improver.dart';
import '../editor/object_picker.dart';
import '../editor/placement.dart';
import '../engine/media_engine.dart';
import '../engine/work.dart';
import '../grading/auto_grade.dart';
import '../grading/looks.dart';
import '../grading/scopes.dart';
import '../grading/style_match.dart';
import '../photos/web_photos.dart';
import '../widgets/notice.dart';
import '../editor/shared_edits.dart';
import '../editor/silence.dart';
import '../editor/sounds_sheet.dart' show soundEffects;
import '../editor/text_styles.dart';
import '../smart/smart_models.dart';
import 'attachment.dart';
import 'background.dart';
import 'chat.dart';
import 'claude_api.dart';
import 'edit_instructions.dart';
import 'secrets.dart';

part 'app_tools.dart';

/// A model and an effort, or null for the AI tool's own choice.
typedef AiChoice = ({String? model, String? effort});

extension CommonEfforts on AiTool {
  /// The efforts that every model of this tool has.
  List<String> get commonEfforts => [
    for (final e in models.firstOrNull?.efforts ?? const <String>[])
      if (models.every((m) => m.efforts.contains(e))) e,
  ];
}

String effortLabel(String effort) => switch (effort) {
  'none' => 'None',
  'low' => 'Low',
  'medium' => 'Medium',
  'high' => 'High',
  'xhigh' => 'Very high',
  'max' => 'Highest',
  _ => effort,
};

class _Turn {
  _Turn(
    this.id,
    this.controller,
    this.chat, {
    required this.computer,
    required this.provider,
    required this.choice,
    required this.request,
    required this.reply,
    required this.host,
    required this.target,
    required this.context,
    required this.words,
  }) : requestId = id;
  final String id;
  final EditorController controller;
  final Chat chat;

  /// What answers it, where, and how.
  final String computer;
  final String provider;
  final AiChoice choice;

  final ChatMessage request;
  final ChatMessage reply;
  final ToolHost host;

  /// The timeline to edit.
  final String target;

  /// What the app says about the project, and what the user asks.
  final String context;
  final String words;

  /// The computer's name for it. Differs from [id] if it had to be sent again.
  String requestId;

  /// Whether a model is looking at the footage for it.
  bool searching = false;

  /// Whether the AI was asked to go on with a conversation it remembers.
  bool resumes = false;

  (String, String) get memoryKey => (computer, provider);

  /// Whether prompts come from AI apps on the computer, until it is stopped.
  bool get isDesktop => provider == desktopProvider;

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
    required this._memories,
    this._secrets = const Secrets(),
    this._apiServer,
    this.youTube,
    this.photos,
  }) {
    _background.onStop = stop;
  }

  final ChatStore chats;
  final Background _background;
  final File _pairingFile;
  final File _choicesFile;

  /// Where conversations with the user's own API key are kept.
  final Directory _memories;
  final Secrets _secrets;
  final Uri? _apiServer;

  /// Replaced in tests.
  final AudioSourceProvider Function(Pairing?)? youTube;
  final PhotoSource Function()? photos;

  /// Finds photos for the running request.
  PhotoSource? _photos;

  /// Photos that were found lately, and their ids.
  final _foundPhotos = <String, FoundPhoto>{};
  final _photoIds = <Uri, String>{};
  ClaudeApi? _api;
  List<AiModel>? _apiModels;
  String? _apiProblem;
  static const _keyName = 'claude-api-key';

  PhoneClient? _client;
  Pairing? _pairing;
  Map<String, AiTool> _tools = const {};
  var _computer = '';
  String? _provider;
  final _choices = <String, AiChoice>{};

  /// How the computer tells this phone from others.
  String _deviceId = randomId();
  String? _deviceName;
  _Turn? _turn;
  Timer? _saveTimer;
  Timer? _idle;
  Future<void> _saving = Future.value();
  final _released = <EditorController>{};

  bool get paired => _pairing != null;
  bool get hasKey => _api != null;

  /// The end of the key, to tell it from others.
  String get keyEnd {
    final key = _api?.key ?? '';
    return key.length < 20 ? '' : key.substring(key.length - 4);
  }

  Pairing? get pairing => _pairing;
  bool get connected => _client?.connected ?? false;

  /// The computer's name, once it was reached.
  String get computer => _computer;

  /// The AI tools on the computer, and the user's own API key, by id.
  Map<String, AiTool> get providers => {
    ..._tools,
    if (hasKey)
      apiProvider: AiTool(
        id: apiProvider,
        label: 'Claude with your key',
        models: _apiModels ?? const [],
        ready: _apiModels != null,
        problem: _apiProblem,
      ),
  };

  /// Whether requests go straight to the service instead of the computer.
  bool get usesKey => provider?.id == apiProvider;

  /// Whether the AI in use can get a request now.
  bool get reachable => connected || usesKey;

  /// Whether there is any AI to ask.
  bool get isSetUp => paired || hasKey;

  /// The AI tool to use: the chosen one, even if it has a problem now, so that
  /// another never answers unexpectedly. The key, which costs money, is only
  /// used if it was chosen or if there is no computer.
  AiTool? get provider =>
      providers[_provider] ??
      _tools.values.where((t) => t.problem == null).firstOrNull ??
      (paired ? null : providers[apiProvider]);

  /// Whether a request can be sent now.
  bool get canSend =>
      reachable && !busy && provider != null && provider!.problem == null;

  /// The AI tool with the chosen model and effort, for the user.
  String describe(AiTool tool) {
    final (:model, :effort) = choiceFor(tool);
    return [
      tool.label,
      ?tool.models.where((m) => m.id == model).firstOrNull?.label,
      if (effort != null) effortLabel(effort),
    ].join(' · ');
  }

  /// The model and effort to use with an AI tool, where it still has them.
  AiChoice choiceFor(AiTool tool) {
    final choice = _choices[tool.id];
    // It did not say yet what it has. The choice was right before.
    if (choice != null && !tool.ready) return choice;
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
        'device': _deviceId,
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
  bool get runsOnDesktop => _turn?.isDesktop ?? false;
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
      if (json['device'] case final String id) {
        _deviceId = id;
      } else {
        await _saveChoices();
      }
    } on Object {
      await _saveChoices(); // Nothing chosen yet.
    }
    try {
      _deviceName = await _background.deviceName();
    } on PlatformException {
      // The computer calls it "Phone".
    } on MissingPluginException {
      // Only Android has this.
    }
    try {
      if (await _secrets.load(_keyName) case final key?) _openApi(key);
    } on PlatformException {
      // As if there was none.
    } on MissingPluginException {
      // Only Android has this.
    }
    try {
      _pairing = Pairing.decode(await _pairingFile.readAsString());
    } on Object {
      return; // Not paired yet.
    }
    _connect();
  }

  // The user's own key

  /// Keeps [key] if the service accepts it, and uses it from now on. Throws an
  /// [ApiProblem] if not.
  Future<void> useKey(String key) async {
    final trimmed = key.trim();
    // Anything else would also not be allowed in a request.
    if (!RegExp(r'^[\x21-\x7e]{8,}$').hasMatch(trimmed)) {
      throw const ApiProblem('This is not an API key');
    }
    final api = _newApi(trimmed);
    final List<AiModel> models;
    try {
      models = await api.models();
    } finally {
      api.close();
    }
    try {
      await _secrets.save(_keyName, trimmed);
    } on PlatformException catch (e) {
      throw ApiProblem(e.message ?? 'The key could not be saved');
    }
    if (usesKey) stop();
    _openApi(trimmed, models: models);
    await chooseProvider(apiProvider);
  }

  Future<void> removeKey() async {
    if (_turn?.provider == apiProvider) stop();
    await _secrets.delete(_keyName);
    _api?.close();
    _api = null;
    // They have pictures of the footage, and only this key could go on.
    if (_memories.existsSync()) await _memories.delete(recursive: true);
    if (_provider == apiProvider) _provider = null;
    await _saveChoices();
  }

  ClaudeApi _newApi(String key) => ClaudeApi(
    key: key,
    tools: ToolHost.tools,
    runTool: _runTool,
    folder: _memories,
    server: _apiServer,
  );

  void _openApi(String key, {List<AiModel>? models}) {
    _api?.close();
    final api = _api = _newApi(key)..events.listen(_onEvent);
    _apiModels = models;
    _apiProblem = null;
    unawaited(api.tidy().onError<FileSystemException>((_, _) {}));
    if (models == null) unawaited(_askForModels());
  }

  /// Without a network, the names are asked for again later.
  Future<void> _askForModels() async {
    final api = _api;
    if (api == null || _apiModels != null && _apiProblem == null) return;
    try {
      final models = await api.models();
      if (api != _api) return;
      _apiModels = models;
      _apiProblem = null;
    } on ApiProblem catch (e) {
      if (api != _api) return;
      // Others may be over by the time of a request.
      if (e.status == 401 || e.status == 403) {
        _apiModels = const [];
        _apiProblem = e.message;
      }
    }
    notifyListeners();
  }

  bool isPairedWith(String code) => _pairing?.encode() == code;

  /// Throws [FormatException] if [code] is not a pairing code.
  Future<void> pair(String code) async {
    final pairing = Pairing.decode(code.trim());
    if (pairing.fingerprint != _pairing?.fingerprint) _stopComputer();
    await _pairingFile.writeAsString(pairing.encode(), flush: true);
    await _disconnect();
    _pairing = pairing;
    _connect();
    notifyListeners();
  }

  void _stopComputer() {
    if (_turn != null && _turn?.provider != apiProvider) stop();
  }

  Future<void> unpair() async {
    _stopComputer();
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
      deviceId: _deviceId,
      deviceName: _deviceName,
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

  void retryNow() {
    _client?.retryNow();
    unawaited(_askForModels());
  }

  /// Deletes a chat, also what the AI tool on the computer keeps of it.
  Future<void> deleteChat(String projectId, Chat chat) async {
    for (final key in chat.memories.keys.toList()) {
      _forget(chat, key);
    }
    await chats.delete(projectId, chat.id);
  }

  /// Another computer deletes it by itself, after [sessionLife].
  void _forget(Chat chat, (String, String) key) {
    final memory = chat.memories.remove(key);
    final (computer, provider) = key;
    if (provider == apiProvider) {
      if (memory != null) _api?.forget(memory.sessionId);
      return;
    }
    if (memory != null && computer == _pairing?.fingerprint) {
      _client?.forget(provider, memory.sessionId);
    }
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
    required bool useCopy,
    List<EditInstruction> instructions = const [],
    List<Attachment> attachments = const [],
  }) {
    final tool = provider;
    if (!canSend || tool == null) return;
    final id = randomId();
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
    final request = ChatMessage(
      fromUser: true,
      turnId: id,
      text: text,
      done: true,
      instructions: [for (final i in instructions) i.title],
      attachments: [for (final a in attachments) a.id],
    );
    final reply = ChatMessage(fromUser: false, turnId: id, ai: describe(tool));
    chat.attachments.addAll(attachments);
    chat.messages
      ..add(request)
      ..add(reply);
    final turn = _turn = _Turn(
      id,
      controller,
      chat,
      computer: tool.id == apiProvider ? 'phone' : _pairing!.fingerprint,
      provider: tool.id,
      choice: choiceFor(tool),
      request: request,
      reply: reply,
      host: ToolHost(
        controller.editor,
        readOnlyTimelines: {
          if (useCopy)
            for (final t in controller.project.timelines)
              if (!chat.timelineIds.contains(t.id)) t.id,
        },
      ),
      target: target.id,
      context: _context(controller, target, useCopy: useCopy),
      words: [
        if (instructions.isNotEmpty)
          '${['[Instructions the user chose:', for (final i in instructions) '${i.title}: ${i.text}'].join('\n')}]',
        if (text.isNotEmpty)
          text
        else if (instructions.isEmpty)
          '[The user sent only the files.]',
      ].join('\n\n'),
    )..copied = copied;
    _watchIdle();
    unawaited(_background.begin(controller.project.name));
    _ask(turn);
    _save(now: true);
    notifyListeners();
  }

  /// Sends the request, with what this AI does not know of the chat.
  void _ask(_Turn turn) {
    final chat = turn.chat;
    if (chat.memories[turn.memoryKey]?.isOld ?? false) {
      _forget(chat, turn.memoryKey);
    }
    final memory = chat.memories[turn.memoryKey];
    final before = chat.messages.indexOf(turn.request);
    final missed = chat.messages.sublist(
      (memory?.seen ?? 0).clamp(0, before),
      before,
    );
    final files = {
      for (final m in [...missed, turn.request]) ...m.attachments,
    };
    turn.resumes = memory != null;
    final text = [
      ?_earlier(missed, chat, isNew: memory == null),
      turn.context,
      ?_attached(chat, files),
      turn.words,
    ].join('\n\n');
    if (turn.provider == apiProvider) {
      _api?.prompt(
        turnId: turn.requestId,
        text: text,
        sessionId: memory?.sessionId,
        model: turn.choice.model ?? _standardModel,
        effort: turn.choice.effort,
      );
      return;
    }
    _client?.prompt(
      turnId: turn.requestId,
      provider: turn.provider,
      text: text,
      sessionId: memory?.sessionId,
      model: turn.choice.model,
      effort: turn.choice.effort,
      project: turn.controller.project.name,
    );
  }

  /// The key may not have access to the usual one.
  String get _standardModel {
    final models = _apiModels ?? const [];
    return models.isEmpty || models.any((m) => m.id == ClaudeApi.standardModel)
        ? ClaudeApi.standardModel
        : models.first.id;
  }

  String get standardModelLabel =>
      (_apiModels ?? const [])
          .where((m) => m.id == _standardModel)
          .firstOrNull
          ?.label ??
      'Opus';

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

  static String? _attached(Chat chat, Set<String> ids) {
    final list = [
      for (final a in chat.attachments)
        if (ids.contains(a.id)) a.facts,
    ];
    if (list.isEmpty) return null;
    return '[Files the user attached, for open_attachment: ${list.join(', ')}]';
  }

  /// What was said without this AI, as text.
  static String? _earlier(
    List<ChatMessage> messages,
    Chat chat, {
    required bool isNew,
  }) {
    final said = [
      for (final m in messages)
        if ([
              ...m.instructions,
              for (final a in chat.attachments)
                if (m.attachments.contains(a.id)) 'File ${jsonEncode(a.name)}',
              if (m.text.trim().isNotEmpty) m.text.trim(),
              if (m.edits > 0) '(${m.edits} edits made)',
              if (m.error != null) '(ended early)',
            ]
            case final parts when parts.isNotEmpty)
          '${m.fromUser ? 'User' : 'AI'}: ${parts.join('. ')}',
    ];
    if (said.isEmpty) return null;
    // The newest matter most.
    const limit = 24000;
    var from = said.length;
    for (var size = 0; from > 0; from--) {
      size += said[from - 1].length;
      if (size > limit) break;
    }
    if (from == said.length) {
      from--;
      said[from] = said[from].substring(said[from].length - limit);
    }
    return [
      isNew
          ? '[Earlier in this conversation. You may have been another AI then:'
          : '[Since your last answer, the user went on with another AI:',
      if (from > 0) '($from older messages are left out)',
      ...said.skip(from),
      ']',
    ].join('\n');
  }

  void stop() {
    final turn = _turn;
    if (turn == null) return;
    if (turn.provider == apiProvider) {
      _api?.stop(turn.requestId);
    } else {
      _client?.stop(turn.requestId);
    }
    // For desktop apps this is the normal end.
    _finish(turn, turn.isDesktop ? null : _stopped);
  }

  static const _stopped = 'Stopped';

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
    if (turn == null || turn.requestId != turnId) {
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
      case ToolHost.openAttachment:
        return _openAttachment(turn, args);
      case ToolHost.searchWebPhotos:
        return _searchWebPhotos(turn, args);
    }
    final c = turn.controller;
    final before = c.editor.revision;
    final result = switch (name) {
      ToolHost.addSoundEffect => await _addEffect(turn, args),
      ToolHost.attachmentToProject => await _useAttachment(turn, args),
      ToolHost.searchYouTube => await _searchYouTube(args),
      ToolHost.addFromYouTube => await _addFromYouTube(turn, args),
      ToolHost.listPlaylists => await _listPlaylists(turn),
      ToolHost.saveToPlaylist => await _saveToPlaylist(turn, args),
      ToolHost.findObject => await _findObject(turn, args),
      ToolHost.findDepth => await _findDepth(turn, args),
      ToolHost.stabilise => await _stabilise(turn, args),
      ToolHost.followObject => await _follow(turn, args),
      ToolHost.keepInMiddle => await _keepInMiddle(turn, args),
      ToolHost.hideObject => await _hide(turn, args),
      ToolHost.removeObject => await _removeObject(turn, args),
      ToolHost.improveClip => await _improveClip(turn, args),
      ToolHost.findPeople => await _findPeople(turn, args),
      ToolHost.splitSound => await _splitSound(turn, args),
      _ =>
        await (_appTool(turn, name, args) ??
            Future.sync(
              () => turn.host.call(
                name,
                args,
                turnId: turn.group,
                callId: callId,
              ),
            )),
    };
    if (c.editor.revision != before) {
      turn.reply.edits++;
      c.editedOutside();
      _save(now: true);
      notifyListeners();
    }
    return [
      _text(jsonEncode(result)),
      // An app on the computer does not get the request from the phone.
      if (turn.isDesktop && name == 'get_project')
        _text(
          [
            _context(
              c,
              c.project.timelines
                      .where((t) => t.id == turn.target)
                      .firstOrNull ??
                  c.timeline,
              useCopy: turn.host.readOnlyTimelines.isNotEmpty,
            ),
            ?_attached(turn.chat, {
              for (final a in turn.chat.attachments) a.id,
            }),
            if (turn.request.instructions.isNotEmpty) turn.words,
          ].join('\n\n'),
        ),
    ];
  }

  static Map<String, Object?> _text(String text) => {
    'type': 'text',
    'text': text,
  };

  static Map<String, Object?> _picture(
    Uint8List file, [
    String kind = 'image/jpeg',
  ]) => {'type': 'image', 'data': base64Encode(file), 'mimeType': kind};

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

  static Attachment _attachment(_Turn turn, Map<String, Object?> args) =>
      turn.chat.attachments.firstWhere(
        (a) => a.id == args['attachmentId'],
        orElse: () =>
            throw EditException('No attachment "${args['attachmentId']}"'),
      );

  static Future<List<Map<String, Object?>>> _openAttachment(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final a = _attachment(turn, args);
    if (!File(a.path).existsSync()) {
      throw const EditException('The file is no longer on the phone');
    }
    int number(String name, int least) => switch (args[name]) {
      null => least,
      final int n when n >= least => n,
      _ => throw EditException('"$name" must be a whole number from $least'),
    };
    switch (a.kind) {
      case AttachmentKind.photo:
        final [picture] = await turn.controller.stills(
          ToolHost.timelineOf(a.media!),
          [0],
          longest: 1024,
          reference: a.media,
        );
        return [_picture(picture)];
      case AttachmentKind.video:
        final (timeline, times) = ToolHost.partToView(
          ToolHost.timelineOf(a.media!),
          args,
        );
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
              reference: a.media,
            ),
          ),
        ];
      case AttachmentKind.sound:
        return [
          _text(
            'A sound: ${a.facts}. get_transcript with its attachmentId gives '
            'the words in it, attachment_to_project makes it usable in edits.',
          ),
        ];
      case AttachmentKind.pdf:
        const most = 3;
        final first = number('page', 1);
        final pages = await turn.controller.pagesOf(
          a,
          first: first - 1,
          count: most,
        );
        if (first > pages.count) {
          throw EditException('It has only ${pages.count} pages');
        }
        final last = first + pages.pictures.length - 1;
        return [
          _text(
            'Pages $first to $last of ${pages.count}.'
            '${last < pages.count ? ' Go on with page ${last + 1}.' : ''}',
          ),
          ...pages.pictures.map(_picture),
        ];
      case AttachmentKind.text || AttachmentKind.document:
        const most = 20000;
        final text = await turn.controller.textIn(a);
        if (text.isEmpty) return [_text('It has no text.')];
        final from = number('fromCharacter', 0);
        if (from >= text.length) {
          throw EditException('It has only ${text.length} characters');
        }
        final to = min(from + most, text.length);
        return [
          _text(text.substring(from, to)),
          if (to < text.length)
            _text(
              '[This was up to character $to of ${text.length}. Go on with '
              'fromCharacter $to.]',
            ),
        ];
      case AttachmentKind.other:
        throw EditException(
          'The app cannot read this kind of file. Only this is known: '
          '${a.facts}',
        );
    }
  }

  static Future<Map<String, Object?>> _useAttachment(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final a = _attachment(turn, args);
    final (kind, id) = await turn.controller.useAttachment(
      a,
      group: turn.group,
    );
    return {'revision': turn.controller.editor.revision, kind: id};
  }

  /// What was found lately, by id: adding it needs its title and author.
  final _found = <String, FoundSound>{};

  AudioSourceProvider get _youTube =>
      youTube?.call(_pairing) ?? youTubeWith(_pairing);

  Future<Map<String, Object?>> _searchYouTube(Map<String, Object?> args) async {
    T choose<T>(String name, Map<String, T> all) =>
        all[args[name] ?? 'any'] ??
        (throw EditException('"$name" must be one of ${all.keys.join(', ')}'));
    final query = args['query'];
    if (query is! String || query.trim().isEmpty) {
      throw const EditException('"query" is empty');
    }
    final filter = SearchFilter(
      lines: choose('resolution', const {
        'any': FoundLines.any,
        'hd': FoundLines.hd,
        '4k': FoundLines.fourK,
      }),
      length: choose('length', {for (final l in FoundLength.values) l.name: l}),
      reusable: args['reusable'] == true,
    );
    final found = await _asked(() => _youTube.search(query.trim(), filter));
    for (final f in found) {
      _found[f.id] = f;
    }
    return {
      'results': [for (final f in found) _about(f)],
    };
  }

  static String _videoId(Map<String, Object?> args) =>
      switch (args['videoId']) {
        final String id when RegExp(r'^[\w-]{11}$').hasMatch(id) => id,
        _ => throw const EditException(
          '"videoId" is an id from search_youtube',
        ),
      };

  static String _addressOf(String id) => 'https://www.youtube.com/watch?v=$id';

  Future<FoundSound> _foundAs(String id) async =>
      _found[id] ??
      (await _asked(() => _youTube.search(_addressOf(id))))
          .where((f) => f.id == id)
          .firstOrNull ??
      (throw const EditException('There is no such video'));

  static Map<String, Object?> _about(FoundSound f) => {
    'id': f.id,
    'title': f.title,
    'author': ?f.author,
    'seconds': (f.duration / ticksPerSecond).round(),
  };

  Future<Map<String, Object?>> _listPlaylists(_Turn turn) async {
    final List<Playlist> all;
    try {
      all = await turn.controller.playlists.load();
    } on Object {
      throw const EditException('The playlists could not be read');
    }
    for (final f in all.expand((p) => p.sounds)) {
      _found.putIfAbsent(f.id, () => f);
    }
    return {
      'playlists': [
        for (final p in all)
          {'name': p.name, 'sounds': p.sounds.map(_about).toList()},
      ],
    };
  }

  Future<Map<String, Object?>> _saveToPlaylist(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final name = args['playlist'];
    if (name is! String ||
        name.trim().isEmpty ||
        name.trim().length > Playlists.longestName) {
      throw const EditException(
        '"playlist" must be a name of up to ${Playlists.longestName} letters',
      );
    }
    final found = await _foundAs(_videoId(args));
    if (_turn != turn) throw const EditException('The request ended');
    try {
      await turn.controller.playlists.add(name, [found]);
    } on Object {
      throw const EditException('The playlist could not be saved');
    }
    return {'playlist': name.trim(), 'saved': _about(found)};
  }

  Future<Map<String, Object?>> _addFromYouTube(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final id = _videoId(args);
    final video = switch (args['kind']) {
      'sound' => false,
      'video' => true,
      _ => throw const EditException('"kind" must be sound or video'),
    };
    final c = turn.controller;
    final address = _addressOf(id);
    final known = c.project.media.where(
      (m) =>
          m.sourceUrl == address &&
          (m.kind == MediaKind.video) == video &&
          args['lines'] == null,
    );
    // Fetching it again would only fill the phone.
    if (known.firstOrNull case final media?) {
      return {'revision': c.editor.revision, 'mediaId': media.id};
    }
    final source = _youTube;
    final found = await _foundAs(id);
    VideoQuality? size;
    if (video) {
      final lines = switch (args['lines']) {
        null => min(c.timeline.width, c.timeline.height),
        final int n => n,
        _ => throw const EditException('"lines" must be a whole number'),
      };
      size = VideoQuality.fitting(
        await _asked(() => source.qualities(found)),
        lines,
      );
      if (size == null) {
        throw const EditException(
          'This video cannot be fetched without losing quality',
        );
      }
    }
    if (_turn != turn) throw const EditException('The request ended');
    void cancel() => unawaited(source.cancel(found, size));
    _fetching.add(cancel);
    final String file;
    try {
      file = await _asked(() => source.download(found, size));
    } finally {
      _fetching.remove(cancel);
      // It may have taken longer than the phone waits for an answer.
      _watchIdle();
    }
    if (_turn != turn) throw const EditException('The request ended');
    final media = await c.keepFound(
      file,
      title: found.title,
      address: address,
      author: found.author,
      group: turn.group,
    );
    return {
      'revision': c.editor.revision,
      'mediaId': media,
      'seconds': c.project.mediaById(media).duration / ticksPerSecond,
      'resolution': ?size?.label,
    };
  }

  /// These end the downloads that the AI waits for.
  final _fetching = <void Function()>{};

  static Future<T> _asked<T>(Future<T> Function() ask) async {
    try {
      return await ask();
    } on PlatformException catch (e) {
      throw EditException(
        e.code == 'cancelled' ? 'Cancelled' : e.message ?? 'YouTube failed',
      );
    }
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

  static Future<Map<String, Object?>> _findObject(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final (timeline, track, clip) = turn.host.clipToSearch(args);
    final (frame, x, y) = switch ((args['atFrame'], args['x'], args['y'])) {
      (final int frame, final num x, final num y) => (frame, x, y),
      _ => throw const EditException('It needs "atFrame", "x" and "y"'),
    };
    final at = timeline.frameRate.toTicks(frame);
    if (at < clip.start || at >= clip.end) {
      throw const EditException('The clip is not seen at that frame');
    }
    final view = Size(timeline.width.toDouble(), timeline.height.toDouble());
    final point = Placement.of(
      clip,
      c.project.mediaById(clip.mediaId),
      timeline,
      at,
    ).inside(Offset(x * view.width, y * view.height), view);
    if (point == null) {
      throw const EditException('The clip is not at that point of the frame');
    }
    final moment = ObjectPicker.momentOf(c.project, clip, at);
    var place = ObjectPicker.onPicture(clip, point);
    // The AI saw the steady picture, but the file is as filmed.
    if (steadyOf(c.project, clip) case final steady?) {
      final shown = place;
      place = await _search(
        turn,
        null,
        () => c.engine.filmedPlace(steady, moment, shown),
      );
    }
    final id = await _search(
      turn,
      SmartModel.tracker,
      () => c.objects.followAt(
        c.project,
        track,
        clip,
        moment,
        [(place, true)],
        group: turn.group,
        name: args['name'] as String?,
      ),
    );
    return {'revision': c.editor.revision, 'objectId': id};
  }

  static Future<Map<String, Object?>> _stabilise(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final (timeline, track, clip) = turn.host.clipToSearch(args);
    if (c.project.mediaById(clip.mediaId).kind != MediaKind.video) {
      throw const EditException('Only videos can shake');
    }
    final id = await _search(
      turn,
      null,
      () => c.objects.findCamera(c.project, track, clip, group: turn.group),
    );
    c.editor.apply([
      CommandCall('clip_steady', {
        'timelineId': timeline.id,
        'clipId': clip.id,
        'cameraId': id,
        'strength': ?args['strength'],
        'still': ?args['still'],
      }),
    ], group: turn.group);
    final now = _clipNow(c, timeline.id, clip.id);
    final zoom = await _search(
      turn,
      null,
      () => c.engine.steadyZoom(steadyOf(c.project, now)!),
    );
    return {
      'revision': c.editor.revision,
      'cameraId': id,
      'enlargedBy': double.parse(zoom.toStringAsFixed(3)),
    };
  }

  static Clip _clipNow(EditorController c, String timelineId, String clipId) =>
      c.project
          .timelineById(timelineId)
          .tracks
          .expand((t) => t.clips)
          .firstWhere(
            (x) => x.id == clipId,
            orElse: () => throw const EditException('The clip is gone'),
          );

  /// The object that [args] names, if it is in the footage of [clip].
  static Finding _objectIn(
    EditorController c,
    Clip clip,
    Map<String, Object?> args,
  ) => c.project.findings.firstWhere(
    (f) =>
        f.id == args['objectId'] &&
        f.kind == FindingKind.object &&
        f.mediaId == clip.mediaId,
    orElse: () => throw const EditException(
      'That object is not known in the footage of this clip. Use object_find '
      'first',
    ),
  );

  static Future<Map<String, Object?>> _follow(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final frame = args['atFrame'];
    if (frame is! int) throw const EditException('It needs "atFrame"');
    final (timeline, over) = turn.host.clipToMove(args);
    final at = timeline.frameRate.toTicks(frame);
    final (track, under) =
        Follower.below(c.project, timeline, over, at) ??
        (throw const EditException('No video is below the clip at that frame'));
    Follower follower() =>
        Follower(c.engine, c.project, c.project.timelineById(timeline.id));
    final List<CommandCall> edits;
    if (args['objectId'] == null) {
      final id = await _search(
        turn,
        null,
        () => c.objects.findCamera(c.project, track, under, group: turn.group),
      );
      edits = await _search(
        turn,
        null,
        () => follower().attachToScene(
          over,
          under,
          c.project.findings.firstWhere((f) => f.id == id),
          at: at,
        ),
      );
    } else {
      edits = await _search(
        turn,
        null,
        () => follower().attachToObject(
          over,
          under,
          _objectIn(c, under, args),
          at: at,
          sized: args['changeSize'] == true,
        ),
      );
    }
    c.editor.apply(edits, group: turn.group);
    return {'revision': c.editor.revision};
  }

  static Future<Map<String, Object?>> _keepInMiddle(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final (timeline, _, clip) = turn.host.clipToSearch(args);
    final closeness = args['closeness'] ?? 1.3;
    if (closeness is! num || closeness < 1 || closeness > 3) {
      throw const EditException('"closeness" is from 1 to 3');
    }
    final edits = await _search(
      turn,
      null,
      () => Follower(c.engine, c.project, timeline).keepInMiddle(
        clip,
        _objectIn(c, clip, args),
        closeness: closeness.toDouble(),
      ),
    );
    c.editor.apply(edits, group: turn.group);
    return {'revision': c.editor.revision};
  }

  static Future<Map<String, Object?>> _hide(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final (timeline, _, clip) = turn.host.clipToSearch(args);
    final edits = await _search(
      turn,
      null,
      () => hideObject(
        c,
        timeline.id,
        clip.id,
        _objectIn(c, clip, args),
        round: args['shape'] != 'rectangle',
        hiding: args['how'] == 'pixels' ? Hiding.pixels : Hiding.blur,
        group: turn.group,
      ),
    );
    c.editor.apply(edits, group: turn.group);
    return {
      'revision': c.editor.revision,
      'areaId': edits.first.args['areaId'],
    };
  }

  static Future<Map<String, Object?>> _findDepth(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final (timeline, track, clip) = turn.host.clipToSearch(args);
    final id = await _search(
      turn,
      SmartModel.depth,
      () => c.objects.findDepth(c.project, track, clip, group: turn.group),
    );
    c.editor.apply(blurBehind(timeline.id, clip.id, id), group: turn.group);
    return {'revision': c.editor.revision, 'depthId': id};
  }

  static Future<Map<String, Object?>> _removeObject(
    _Turn turn,
    Map<String, Object?> args,
  ) {
    final (_, _, clip) = turn.host.clipToSearch(args);
    final project = turn.controller.project;
    final object = project.findings
        .where((f) => f.id == args['objectId'] && f.kind == FindingKind.object)
        .firstOrNull;
    if (object == null ||
        object.mediaId != clip.mediaId ||
        !object.covers(clip, project.mediaById(clip.mediaId))) {
      throw const EditException(
        'That object is not known in this whole clip. Use object_find first',
      );
    }
    return _improve(turn, args, Improvement.erase, object: object);
  }

  static Future<Map<String, Object?>> _improveClip(
    _Turn turn,
    Map<String, Object?> args,
  ) {
    final (timeline, track, clip) = turn.host.clipToSearch(
      args,
      sound: args['what'] == 'clear_speech',
    );
    final kind = switch (args['what']) {
      'brighter' => Improvement.brighten,
      'no_haze' => Improvement.clear,
      'smooth_slow_motion' => Improvement.smooth,
      'clear_speech' => Improvement.speech,
      _ => null,
    };
    if (kind != null) {
      final part = footageOf(turn.controller.project, track, clip);
      if (kind == Improvement.smooth) {
        if (part.media.kind != MediaKind.video) {
          throw const EditException('Only videos can be slow');
        }
        final problem = ImproveTool.slow.problemWith(part.media, clip);
        if (problem != null) throw EditException(problem);
      }
      _checkTime(improvingTime(kind, part, timeline, clip));
      final strength = args['strength'] ?? 1;
      if (strength is! num || strength <= 0 || strength > 1) {
        throw const EditException('"strength" is from 0.1 to 1');
      }
      return _improve(turn, args, kind, strength: strength.toDouble());
    }
    switch (args['what']) {
      case 'less_noise':
        return _improve(turn, args, Improvement.denoise);
      case 'more_pixels':
        final part = footageOf(turn.controller.project, track, clip);
        final scale = args['times'] ?? 2;
        final possible = scalesFor(part.media);
        if (possible.isEmpty) {
          throw const EditException('Its footage is large enough already');
        }
        if (!possible.contains(scale)) {
          throw EditException('"times" can be ${possible.join(' or ')} here');
        }
        _checkTime(enlargingTime(part, timeline));
        return _improve(turn, args, Improvement.enlarge, scale: scale as int);
    }
    throw const EditException('"what" is not one of the possible values');
  }

  /// The computer does not wait for longer than ten minutes.
  static void _checkTime(Duration time) {
    if (time.inMinutes < 8) return;
    throw EditException(
      'This would take about ${time.inMinutes} minutes. The user can start it '
      'under "AI tools" in the editor, or use a shorter clip',
    );
  }

  static Future<Map<String, Object?>> _findPeople(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final (timeline, track, clip) = turn.host.clipToSearch(args);
    switch (args['what']) {
      case 'edges':
        final id = await _search(
          turn,
          SmartModel.cutter,
          () => c.objects.findEdges(c.project, track, clip, group: turn.group),
        );
        c.editor.apply([
          CommandCall('clip_only_people', {
            'timelineId': timeline.id,
            'clipId': clip.id,
            'on': true,
            'peopleId': id,
          }),
        ], group: turn.group);
        return {'revision': c.editor.revision, 'peopleId': id};
      case 'body':
        final ids = await _search(
          turn,
          SmartModel.body,
          () => c.objects.findBody(c.project, track, clip, group: turn.group),
        );
        return {
          'revision': c.editor.revision,
          'objectIds': {
            for (final MapEntry(:key, :value) in ids.entries)
              key.toLowerCase(): value,
          },
        };
    }
    throw const EditException('"what" is edges or body');
  }

  static Future<Map<String, Object?>> _splitSound(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final (timeline, track, clip) = turn.host.clipToSearch(args, sound: true);
    _checkTime(splittingTime(footageOf(c.project, track, clip)));
    final edits = await _search(
      turn,
      SmartModel.splitter,
      () => splitSound(c, timeline, track, clip, group: turn.group),
    );
    c.editor.apply(edits, group: turn.group);
    final now = c.project.timelines.firstWhere((t) => t.id == timeline.id);
    final clips = {
      for (final t in now.tracks)
        for (final x in t.clips) x.mediaId: x.id,
    };
    return {
      'revision': c.editor.revision,
      for (final part in const ['speech', 'music', 'effects'])
        '${part}ClipId': clips[edits.single.args['${part}Id']],
    };
  }

  static Future<Map<String, Object?>> _improve(
    _Turn turn,
    Map<String, Object?> args,
    Improvement kind, {
    Finding? object,
    int scale = 1,
    double strength = 1,
  }) async {
    final c = turn.controller;
    final (timeline, track, clip) = turn.host.clipToSearch(
      args,
      sound: kind == Improvement.speech,
    );
    final (edits, id) = await _search(
      turn,
      modelFor(kind, c.project.mediaById(clip.mediaId)),
      () => improve(
        c,
        timeline,
        track,
        clip,
        kind,
        group: turn.group,
        object: object,
        scale: scale,
        strength: strength,
      ),
    );
    c.editor.apply(edits, group: turn.group);
    return {'revision': c.editor.revision, 'mediaId': id};
  }

  /// Runs [work], which can need a [model], and stops it when the turn ends.
  static Future<T> _search<T>(
    _Turn turn,
    SmartModel? model,
    Future<T> Function() work,
  ) async {
    final c = turn.controller;
    if (model != null && !c.models.possible) {
      throw const EditException('This phone cannot run that model');
    }
    if (model != null && !c.models.has(model)) {
      throw EditException(
        'The model is not on the phone yet. Ask the user whether to download '
        '"${model.title}" (${model.size}). If they agree, do it with '
        'smart_models, download ${model.name}. They can also do it in the list '
        'of projects, Settings, Smart tools',
      );
    }
    // The user's own work first. Stopping the AI must not stop that.
    await c.engine.work.idle();
    if (turn.reply.done) throw const EditException('It was stopped');
    turn.searching = true;
    try {
      return await work();
    } on PlatformException catch (e) {
      throw EditException(
        e.code == 'cancelled' ? 'It was stopped' : 'It failed: ${e.message}',
      );
    } on FormatException catch (e) {
      throw EditException(e.message);
    } finally {
      turn.searching = false;
      if (model == SmartModel.tracker) c.objects.close();
    }
  }

  static Future<List<Map<String, Object?>>> _transcript(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final attached = args['attachmentId'] == null
        ? null
        : _attachment(turn, args).media ??
              (throw const EditException('It is no video or sound'));
    final words = await turn.controller.wordsOf(
      attached == null
          ? turn.host.sourceToView(args)
          : ToolHost.timelineOf(attached),
      language: args['language'] as String?,
      reference: attached,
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
      case TurnText(:final turnId, :final text) when turnId == turn?.requestId:
        turn!.reply.text += text;
        _save();
      case TurnCost(:final turnId, :final dollars)
          when turnId == turn?.requestId:
        turn!.reply.dollars = dollars;
        _save();
      case TurnSession(:final turnId, :final sessionId)
          when turnId == turn?.requestId:
        // It knows the whole chat now, up to its own answer.
        if (!turn!.isDesktop) {
          turn.chat.memories[turn.memoryKey] = AiMemory(
            sessionId,
            seen: turn.chat.messages.length,
            used: DateTime.now(),
          );
        }
        _save();
      case TurnDone(:final turnId, :final error, :final sessionLost)
          when turnId == turn?.requestId:
        if (sessionLost && turn!.resumes) {
          // Nothing was done yet. Ask anew, with all that was said.
          turn.chat.memories.remove(turn.memoryKey);
          turn.requestId = randomId();
          _ask(turn);
          _save();
        } else {
          _finish(turn!, error);
        }
      default:
        return; // From a request that already ended.
    }
    notifyListeners();
  }

  void _finish(_Turn turn, String? error) {
    _idle?.cancel();
    final controller = turn.controller;
    if (turn.searching) unawaited(controller.engine.cancelExport());
    for (final cancel in _fetching.toList()) {
      cancel();
    }
    unawaited(_photos?.close());
    _photos = null;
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
    // Its memory may be the reason. Next time, start a new one that includes
    // what was said.
    if (error != null &&
        error != _stopped &&
        turn.reply.text.isEmpty &&
        turn.reply.edits == 0) {
      _forget(turn.chat, turn.memoryKey);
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
    _api?.close();
    super.dispose();
  }
}
