import 'dart:convert';
import 'dart:io';

import 'package:scene_core/scene_core.dart';

class ChatMessage {
  ChatMessage({
    required this.fromUser,
    required this.turnId,
    this.text = '',
    this.edits = 0,
    this.done = false,
    this.error,
  });

  final bool fromUser;

  /// Links a question, its answer and the edits made for it.
  final String turnId;
  String text;
  int edits;
  bool done;
  String? error;

  Map<String, Object?> toJson() => {
    'fromUser': fromUser,
    'turnId': turnId,
    'text': text,
    'edits': edits,
    'done': done,
    if (error != null) 'error': error,
  };

  factory ChatMessage.fromJson(Map<String, Object?> j) => ChatMessage(
    fromUser: j['fromUser'] as bool,
    turnId: j['turnId'] as String,
    text: j['text'] as String,
    edits: j['edits'] as int,
    done: j['done'] as bool,
    error: j['error'] as String?,
  );
}

/// One conversation about a project.
class Chat {
  Chat({
    required this.id,
    required this.updated,
    this.provider,
    this.sessionId,
    this.showsVideo = false,
    Set<String>? timelineIds,
    List<ChatMessage>? messages,
  }) : timelineIds = timelineIds ?? {},
       messages = messages ?? [];

  final String id;
  DateTime updated;
  String? provider;

  /// The AI tool's own id for this conversation. Null if it must start anew.
  String? sessionId;

  /// Whether the AI may look at frames of the project.
  bool showsVideo;

  /// Copies made for this chat, which the AI may keep editing.
  final Set<String> timelineIds;
  final List<ChatMessage> messages;

  String get title => messages.isEmpty ? 'New chat' : messages.first.text;

  Map<String, Object?> toJson() => {
    'id': id,
    'updated': updated.toIso8601String(),
    'provider': provider,
    'sessionId': sessionId,
    'showsVideo': showsVideo,
    'timelineIds': [...timelineIds],
    'messages': [for (final m in messages) m.toJson()],
  };

  factory Chat.fromJson(Map<String, Object?> j) => Chat(
    id: j['id'] as String,
    updated: DateTime.parse(j['updated'] as String),
    provider: j['provider'] as String?,
    sessionId: j['sessionId'] as String?,
    showsVideo: j['showsVideo'] as bool? ?? false,
    timelineIds: {...(j['timelineIds'] as List).cast<String>()},
    messages: [
      for (final m in j['messages'] as List)
        ChatMessage.fromJson((m as Map).cast<String, Object?>()),
    ],
  );
}

/// Keeps the chats of a project in its folder.
class ChatStore {
  ChatStore(this._projects);
  final Directory _projects;

  Directory _folder(String projectId) =>
      Directory('${_projects.path}/$projectId/chats');

  Chat create() => Chat(id: randomId(), updated: DateTime.now());

  /// Newest first. Damaged files are skipped, not deleted.
  Future<List<Chat>> list(String projectId) async {
    final folder = _folder(projectId);
    if (!folder.existsSync()) return [];
    final chats = <Chat>[];
    await for (final file in folder.list()) {
      if (file is! File || !file.path.endsWith('.json')) continue;
      try {
        final json = jsonDecode(await file.readAsString()) as Map;
        chats.add(Chat.fromJson(json.cast<String, Object?>()));
      } on Object {
        continue;
      }
    }
    return chats..sort((a, b) => b.updated.compareTo(a.updated));
  }

  Future<void> save(String projectId, Chat chat) async {
    final folder = await _folder(projectId).create(recursive: true);
    final text = jsonEncode(chat.toJson());
    final next = File('${folder.path}/${chat.id}.new');
    await next.writeAsString(text, flush: true);
    await next.rename('${folder.path}/${chat.id}.json');
  }

  Future<void> delete(String projectId, String chatId) =>
      File('${_folder(projectId).path}/$chatId.json').delete();
}
