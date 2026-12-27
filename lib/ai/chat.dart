import 'dart:convert';
import 'dart:io';

import 'package:scene_bridge/client.dart' show desktopProvider, sessionLife;
import 'package:scene_core/scene_core.dart';

import 'attachment.dart';

class ChatMessage {
  ChatMessage({
    required this.fromUser,
    required this.turnId,
    this.text = '',
    this.edits = 0,
    this.done = false,
    this.error,
    this.instructions = const [],
    this.attachments = const [],
    this.ai,
    this.dollars,
  });

  final bool fromUser;

  /// Links a question, its answer and the edits made for it.
  final String turnId;
  String text;
  int edits;

  /// Titles of the ready-made instructions sent with it.
  final List<String> instructions;

  /// Ids of the files sent with it.
  final List<String> attachments;

  /// Which AI gave this answer, for the user.
  final String? ai;

  /// About what it cost, if the user pays for each request.
  double? dollars;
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
    if (attachments.isNotEmpty) 'attachments': attachments,
    'ai': ?ai,
    'dollars': ?dollars,
  };

  factory ChatMessage.fromJson(Map<String, Object?> j) => ChatMessage(
    fromUser: j['fromUser'] as bool,
    turnId: j['turnId'] as String,
    text: j['text'] as String,
    edits: j['edits'] as int,
    done: j['done'] as bool,
    error: j['error'] as String?,
    instructions: (j['instructions'] as List? ?? const []).cast(),
    attachments: ((j['attachments'] ?? j['references']) as List? ?? const [])
        .cast(),
    ai: j['ai'] as String?,
    dollars: (j['dollars'] as num?)?.toDouble(),
  );
}

/// What one AI tool on one computer remembers of a chat.
class AiMemory {
  const AiMemory(this.sessionId, {required this.seen, required this.used});

  /// The AI tool's own id for the conversation.
  final String sessionId;

  /// How many messages of the chat it knows. Those after it were answered by
  /// another AI.
  final int seen;
  final DateTime used;

  /// A day earlier than the computer deletes it.
  bool get isOld =>
      DateTime.now().difference(used) > sessionLife - const Duration(days: 1);
}

/// One conversation about a project.
///
/// The app keeps all of it. AI tools have their own memory of the parts that
/// they answered, and are told the rest when they go on.
class Chat {
  Chat({
    required this.id,
    required this.updated,
    Map<(String, String), AiMemory>? memories,
    Set<String>? timelineIds,
    List<ChatMessage>? messages,
    List<Attachment>? attachments,
  }) : memories = memories ?? {},
       attachments = attachments ?? [],
       timelineIds = timelineIds ?? {},
       messages = messages ?? [];

  final String id;
  DateTime updated;

  /// By computer (its certificate) and AI tool.
  final Map<(String, String), AiMemory> memories;

  /// All files sent with its messages.
  final List<Attachment> attachments;

  /// Copies made for this chat, which the AI may keep editing.
  final Set<String> timelineIds;
  final List<ChatMessage> messages;

  String get title {
    final first = messages.firstOrNull;
    if (first == null) return 'New chat';
    if (first.text.isNotEmpty) return first.text;
    if (first.instructions.isNotEmpty) return first.instructions.join(', ');
    return [
      for (final a in attachments)
        if (first.attachments.contains(a.id)) a.name,
    ].join(', ');
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'updated': updated.toIso8601String(),
    'memories': [
      for (final MapEntry(key: (computer, provider), value: m)
          in memories.entries)
        {
          'computer': computer,
          'provider': provider,
          'sessionId': m.sessionId,
          'seen': m.seen,
          'used': m.used.toIso8601String(),
        },
    ],
    'attachments': [for (final a in attachments) a.toJson()],
    'timelineIds': [...timelineIds],
    'messages': [for (final m in messages) m.toJson()],
  };

  factory Chat.fromJson(Map<String, Object?> j) => Chat(
    id: j['id'] as String,
    updated: DateTime.parse(j['updated'] as String),
    memories: {
      for (final m in j['memories'] as List? ?? const [])
        (m['computer'] as String, m['provider'] as String): AiMemory(
          m['sessionId'] as String,
          seen: m['seen'] as int,
          used: DateTime.parse(m['used'] as String),
        ),
      // From before a chat could go on with several AIs.
      if (j
          case {
            'computer': final String computer,
            'provider': final String provider,
            'sessionId': final String id,
          }
          when provider != desktopProvider)
        (computer, provider): AiMemory(
          id,
          seen: (j['messages'] as List).length,
          used: DateTime.parse(j['updated'] as String),
        ),
    },
    attachments: [
      for (final a in j['attachments'] as List? ?? const [])
        Attachment.fromJson((a as Map).cast<String, Object?>()),
      for (final r in j['references'] as List? ?? const [])
        Attachment.ofMedia(
          MediaItem.fromJson((r as Map).cast<String, Object?>()),
        ),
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

  /// Deletes files that were picked but never sent, which stay when the app is
  /// ended. Only for when nothing is being written in this project.
  Future<void> tidy(String projectId) async {
    final folder = _folder(projectId);
    if (!folder.existsSync()) return;
    await for (final item in folder.list()) {
      if (item is! Directory) continue;
      final Set<String> sent;
      try {
        final chat = File('${item.path}.json');
        sent = !chat.existsSync()
            ? const {}
            : {
                for (final a in Chat.fromJson(
                  (jsonDecode(await chat.readAsString()) as Map).cast(),
                ).attachments)
                  a.path.split('/').last,
              };
      } on Object {
        continue; // A damaged chat keeps its files.
      }
      await for (final file in item.list()) {
        if (!sent.contains(file.path.split('/').last)) await file.delete();
      }
      if (sent.isEmpty) await item.delete(recursive: true);
    }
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
  Future<String> keepAttachment(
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
