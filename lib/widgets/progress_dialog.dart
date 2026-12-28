import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:scene_core/scene_core.dart';

import '../engine/media_engine.dart';
import '../engine/work.dart';
import 'notice.dart';

/// Does [work] and shows it as [item] wherever the app shows what is going on.
/// Returns null if it did not succeed, and then tells [say] why.
Future<T?> doWork<T>(
  Work all,
  WorkItem item,
  Future<T> Function() work, {
  required Say say,
}) async {
  if (all.problem case final problem?) {
    say(problem, NoticeKind.warning);
    return null;
  }
  all.begin(item);
  try {
    return await work();
  } on PlatformException catch (e) {
    if (e.code != 'cancelled') {
      say(e.message ?? 'It did not work', NoticeKind.error);
    }
  } on EditException catch (e) {
    say(e.message, NoticeKind.error);
  } on FormatException catch (e) {
    say(e.message, NoticeKind.error);
  } on FileSystemException catch (e) {
    say(
      'It did not work: ${e.osError?.message ?? e.message}',
      NoticeKind.error,
    );
  } finally {
    all.end();
  }
  return null;
}

/// [doWork] with a dialog that stays until it ends.
Future<T?> withProgress<T>(
  BuildContext context,
  MediaEngine engine,
  String title,
  Future<T> Function() work, {
  required Say say,
}) async {
  if (engine.work.problem case final problem?) {
    say(problem, NoticeKind.warning);
    return null;
  }
  final navigator = Navigator.of(context, rootNavigator: true);
  var open = true;
  final result = doWork(engine.work, WorkItem(null, '', title), work, say: say);
  final closed = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        PopScope(canPop: false, child: ProgressCard(work: engine.work)),
  ).then((_) => open = false);
  try {
    return await result;
  } finally {
    if (open && navigator.mounted) navigator.pop();
    await closed;
  }
}

/// How far the work is, with ways to stop it or to leave it running.
class ProgressCard extends StatelessWidget {
  const ProgressCard({super.key, required this.work, this.onLeave});
  final Work work;

  /// Goes to the other projects meanwhile.
  final VoidCallback? onLeave;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: work,
    builder: (_, _) {
      final now = work.now;
      return AlertDialog(
        title: Text(now?.title ?? 'Done'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            LinearProgressIndicator(value: now?.part),
            if (now?.left case final left?)
              Text('$left. You can use other apps meanwhile.'),
          ],
        ),
        actions: [
          TextButton(onPressed: work.cancel, child: const Text('Cancel')),
          if (onLeave case final leave?)
            TextButton(
              onPressed: leave,
              child: const Text('Run in background'),
            ),
        ],
      );
    },
  );
}
