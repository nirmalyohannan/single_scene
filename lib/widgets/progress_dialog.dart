import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:scene_core/scene_core.dart';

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
  } on EditException catch (e) {
    say(e.message);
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

class _ProgressDialog extends StatefulWidget {
  const _ProgressDialog({required this.title, required this.engine});
  final String title;
  final MediaEngine engine;

  @override
  State<_ProgressDialog> createState() => _ProgressDialogState();
}

class _ProgressDialogState extends State<_ProgressDialog> {
  final _since = Stopwatch()..start();

  /// How long it still takes, if that is long and known well enough.
  String? _left(double part) {
    final spent = _since.elapsed.inSeconds;
    if (spent < 5 || part < 0.02) return null;
    final left = spent * (1 - part) / part;
    return left < 60 ? null : 'About ${(left / 60).ceil()} minutes left';
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: AlertDialog(
      title: Text(widget.title),
      content: StreamBuilder(
        stream: widget.engine.exportProgress,
        builder: (_, part) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            LinearProgressIndicator(value: part.data),
            if (_left(part.data ?? 0) case final left?)
              Text('$left. You can use other apps meanwhile.'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: widget.engine.cancelExport,
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
}
