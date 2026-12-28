import 'dart:async';

import 'package:flutter/foundation.dart';

/// Something long that the engine is doing, such as an export.
class WorkItem {
  WorkItem(this.projectId, this.projectName, this.title);

  /// Null if it is about several projects, such as a backup.
  final String? projectId;
  final String projectName;
  final String title;
  final since = Stopwatch()..start();
  double? part;

  /// How long it still takes, if that is long and known well enough.
  String? get left {
    final spent = since.elapsed.inSeconds;
    final part = this.part ?? 0;
    if (spent < 5 || part < 0.02) return null;
    final left = spent * (1 - part) / part;
    return left < 60 ? null : 'About ${(left / 60).ceil()} minutes left';
  }
}

/// What the engine is doing for the user, in any project. It does one thing at
/// a time, because they need the same parts of the phone.
class Work extends ChangeNotifier {
  Work(Stream<double> progress, this._cancel) {
    progress.listen((part) {
      if (_now == null) return;
      _now!.part = part;
      notifyListeners();
    });
  }
  final Future<void> Function() _cancel;
  WorkItem? _now;
  WorkItem? get now => _now;

  /// The project that the user left while something is done in it, and the way
  /// back to it.
  ({String projectId, VoidCallback back})? get parked => _parked;
  ({String projectId, VoidCallback back})? _parked;
  set parked(({String projectId, VoidCallback back})? parked) {
    _parked = parked;
    notifyListeners();
  }

  /// How things ended in projects that were not open, until they are opened.
  final results = <String, String>{};

  /// Why nothing else can start now, or null if it can.
  String? get problem => switch (_now) {
    null => null,
    final now =>
      '${now.title} is still going on'
          '${now.projectId == null ? '' : ' in "${now.projectName}"'}. '
          'Wait until it has finished',
  };

  bool isIn(String projectId) =>
      _now?.projectId == projectId || _parked?.projectId == projectId;

  void begin(WorkItem item) {
    assert(_now == null);
    _now = item;
    notifyListeners();
  }

  void end() {
    _now = null;
    notifyListeners();
  }

  Future<void> cancel() => _cancel();

  /// Waits until nothing is going on.
  Future<void> idle() async {
    while (_now != null) {
      final changed = Completer<void>();
      void done() => changed.isCompleted ? null : changed.complete();
      addListener(done);
      await changed.future;
      removeListener(done);
    }
  }
}
