import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/media_engine.dart';

/// Shows how far [work] is, with a way to stop it. Returns null if it did not
/// succeed, and then tells [say] why.
Future<T?> withProgress<T>(
  BuildContext context,
  MediaEngine engine,
  String title,
  Future<T> Function() work, {
  required ValueChanged<String> say,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  var open = true;
  final closed = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ProgressDialog(title: title, engine: engine),
  ).then((_) => open = false);
  try {
    return await work();
  } on PlatformException catch (e) {
    if (e.code != 'cancelled') say(e.message ?? 'It did not work');
  } on FormatException catch (e) {
    say(e.message);
  } on FileSystemException catch (e) {
    say('It did not work: ${e.osError?.message ?? e.message}');
  } finally {
    if (open && navigator.mounted) navigator.pop();
    await closed;
  }
  return null;
}

class _ProgressDialog extends StatelessWidget {
  const _ProgressDialog({required this.title, required this.engine});
  final String title;
  final MediaEngine engine;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: AlertDialog(
      title: Text(title),
      content: StreamBuilder(
        stream: engine.exportProgress,
        builder: (_, part) => LinearProgressIndicator(value: part.data),
      ),
      actions: [
        TextButton(onPressed: engine.cancelExport, child: const Text('Cancel')),
      ],
    ),
  );
}
