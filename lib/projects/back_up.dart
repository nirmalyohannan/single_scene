import 'package:flutter/material.dart';

import '../data/backup.dart';
import '../data/project_store.dart';
import '../engine/media_engine.dart';
import '../widgets/progress_dialog.dart';
import 'project_actions.dart';

/// Saves projects into one file where the user wants it.
Future<void> backUp(
  BuildContext context,
  List<ProjectSummary> items,
  ProjectStore store,
  MediaEngine engine,
) async {
  final backups = BackupStore(store);
  final saved = await withProgress(
    context,
    engine,
    'Backing up',
    () => engine.writeBackup(
      backups.fileName(items, DateTime.now()),
      info: backups.info(items),
      folders: backups.folders(items),
      // Saved looks belong to all projects.
      extra: [if (items.length > 1) store.looksFile.path],
    ),
    say: (text) => sayIn(context, text),
  );
  if (saved == true && context.mounted) sayIn(context, 'Backup saved');
}

/// Adds the projects of a backup that the user chooses.
Future<void> restoreBackup(
  BuildContext context,
  ProjectStore store,
  MediaEngine engine,
) async {
  final backups = BackupStore(store);
  final names = await withProgress(context, engine, 'Restoring', () async {
    await backups.clear();
    return await engine.readBackup(backups.unpacked.path)
        ? await backups.takeIn()
        : const <String>[];
  }, say: (text) => sayIn(context, text));
  if (names == null || names.isEmpty || !context.mounted) return;
  sayIn(
    context,
    names.length == 1
        ? '${names.single} is back'
        : '${names.length} projects are back',
  );
}
