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
    this.instructions = const [],
    this.references = const [],
  });

  final bool fromUser;

  /// Links a question, its answer and the edits made for it.
  final String turnId;
  String text;
  int edits;

  /// Titles of the ready-made instructions sent with it.
  final List<String> instructions;

  /// Ids of the references sent with it.
  final List<String> references;
  bool done;
  String? error;

  Map<String, Object?> toJson() => {
    'fromUser': fromUser,
    'turnId': turnId,
    'text': text,
    'edits': edits,
    'done': done,
    if (error != null) 'error': error,
    if (instructions.isNotEmpty) 'instructions': instructions,
    if (references.isNotEmpty) 'references': references,
  };

  factory ChatMessage.fromJson(Map<String, Object?> j) => ChatMessage(
    fromUser: j['fromUser'] as bool,
    turnId: j['turnId'] as String,
    text: j['text'] as String,
    edits: j['edits'] as int,
    done: j['done'] as bool,
    error: j['error'] as String?,
    instructions: (j['instructions'] as List? ?? const []).cast(),
    references: (j['references'] as List? ?? const []).cast(),
  );
}

/// One conversation about a project.
class Chat {
  Chat({
    required this.id,
    required this.updated,
    this.provider,
    this.sessionId,
    this.computer,
    Set<String>? timelineIds,
    List<ChatMessage>? messages,
    List<MediaItem>? references,
  }) : references = references ?? [],
       timelineIds = timelineIds ?? {},
       messages = messages ?? [];

  final String id;
  DateTime updated;
  String? provider;

  /// The AI tool's own id for this conversation. Null if it must start anew.
  String? sessionId;

  /// The computer that keeps it, by its certificate.
  String? computer;

  /// Photos and videos that the user attached as examples.
  final List<MediaItem> references;

  /// Copies made for this chat, which the AI may keep editing.
  final Set<String> timelineIds;
  final List<ChatMessage> messages;

  String get title => switch (messages.firstOrNull) {
    null => 'New chat',
    ChatMessage(text: '', :final instructions) => instructions.join(', '),
    ChatMessage(:final text) => text,
  };

  Map<String, Object?> toJson() => {
    'id': id,
    'updated': updated.toIso8601String(),
    'provider': provider,
    'sessionId': sessionId,
    'computer': computer,
    'references': [for (final r in references) r.toJson()],
    'timelineIds': [...timelineIds],
    'messages': [for (final m in messages) m.toJson()],
  };

  factory Chat.fromJson(Map<String, Object?> j) => Chat(
    id: j['id'] as String,
    updated: DateTime.parse(j['updated'] as String),
    provider: j['provider'] as String?,
    sessionId: j['sessionId'] as String?,
    computer: j['computer'] as String?,
    references: [
      for (final r in j['references'] as List? ?? const [])
        MediaItem.fromJson((r as Map).cast<String, Object?>()),
    ],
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

  Future<void> delete(String projectId, String chatId) async {
    final path = '${_folder(projectId).path}/$chatId';
    for (final FileSystemEntity item in [File('$path.json'), Directory(path)]) {
      if (item.existsSync()) await item.delete(recursive: true);
    }
  }

  /// Moves a picked file into the chat's folder. Returns its new path.
  Future<String> keepReference(
    String projectId,
    String chatId,
    File file,
    String name,
  ) async {
    final folder = Directory('${_folder(projectId).path}/$chatId');
    await folder.create(recursive: true);
    final ending = RegExp(r'\.[A-Za-z0-9]+$').firstMatch(name)?[0] ?? '';
    final target = '${folder.path}/${randomId()}$ending';
    try {
      await file.rename(target);
    } on FileSystemException {
      await file.copy(target); // On another storage volume.
    }
    return target;
  }
}
