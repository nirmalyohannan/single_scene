import 'package:flutter/material.dart';

import '../ai/ai_session.dart';
import '../data/project_store.dart';
import '../engine/media_engine.dart';
import '../widgets/notice.dart';

void sayIn(
  BuildContext context,
  String text, [
  NoticeKind kind = NoticeKind.info,
]) {
  if (context.mounted) showNotice(context, text, kind);
}

/// Whether something is changing this project, which rules out other changes.
/// Tells the user if so.
bool isBusy(
  BuildContext context,
  ProjectSummary item,
  AiSession ai,
  MediaEngine engine,
) {
  final reason = ai.busyProjectId == item.id
      ? 'The AI is still working on "${item.name}"'
      : engine.work.isIn(item.id)
      ? engine.work.problem ?? 'Something is still going on in "${item.name}"'
      : null;
  if (reason != null) sayIn(context, reason, NoticeKind.warning);
  return reason != null;
}

/// Deletes a project after asking. Returns whether it is gone.
Future<bool> deleteProject(
  BuildContext context,
  ProjectSummary item, {
  required ProjectStore store,
  required AiSession ai,
  required MediaEngine engine,
  String? size,
}) async {
  if (isBusy(context, item, ai, engine)) return false;
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Delete ${item.name}?'),
      content: Text(
        'This deletes the project and its copies of your media'
        '${size == null ? '' : ', $size in all'}. '
        'Files in your gallery are not affected. This cannot be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (sure != true) return false;
  // One by one, so that the computer forgets them too.
  for (final chat in await ai.chats.list(item.id)) {
    await ai.deleteChat(item.id, chat);
  }
  await store.delete(item.id);
  return true;
}
