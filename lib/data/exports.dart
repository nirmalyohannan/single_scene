import 'dart:async';

import 'package:flutter/foundation.dart';

import '../engine/media_engine.dart';
import 'project_store.dart';

/// A video that was exported from a project to the gallery.
class PastExport {
  const PastExport({
    required this.address,
    required this.name,
    required this.at,
    required this.duration,
    this.bytes,
    this.fileName,
    this.hdr = false,
  });

  /// Where it is in the gallery.
  final String address;

  /// The name of its timeline at that time.
  final String name;
  final DateTime at;

  /// In ticks.
  final int duration;

  /// Its size and name in the gallery. Together with [address] they tell it
  /// from a video of another phone, after a backup was restored.
  final int? bytes;
  final String? fileName;
  final bool hdr;

  bool isSame(SavedVideo video) =>
      bytes == null || bytes == video.bytes || fileName == video.name;

  Map<String, Object?> toJson() => {
    'address': address,
    'name': name,
    'at': at.millisecondsSinceEpoch,
    'duration': duration,
    'bytes': ?bytes,
    'fileName': ?fileName,
    if (hdr) 'hdr': true,
  };

  factory PastExport.fromJson(Map<String, Object?> j) => PastExport(
    address: j['address']! as String,
    name: j['name']! as String,
    at: DateTime.fromMillisecondsSinceEpoch(j['at']! as int),
    duration: j['duration']! as int,
    bytes: j['bytes'] as int?,
    fileName: j['fileName'] as String?,
    hdr: j['hdr'] == true,
  );
}

/// The exports of one project that are still in the gallery.
class Exports extends ChangeNotifier {
  Exports(this._store, this.engine, this.projectId);
  final ProjectStore _store;
  final MediaEngine engine;
  final String projectId;

  /// Older ones are forgotten. The videos stay in the gallery.
  static const _most = 100;

  /// Newest first.
  List<PastExport> get there => _there;
  List<PastExport> _there = const [];
  final _pictures = <String, Future<Uint8List?>>{};
  var _disposed = false;
  Future<void> _last = Future.value();

  /// Looks which ones are still there. One that is in the gallery's bin is
  /// left out, but not forgotten: it can come back.
  Future<void> refresh() => _inTurn(() async {
    await _show(await _store.loadExports(projectId));
  });

  /// Remembers a video that was just saved. This is never a reason for an
  /// export to fail.
  Future<void> add(
    String address, {
    required String name,
    required int duration,
    bool hdr = false,
  }) => _inTurn(() async {
    final saved = (await engine.savedVideos([address])).firstOrNull;
    final all = [
      PastExport(
        address: address,
        name: name,
        at: DateTime.now(),
        duration: duration,
        bytes: saved?.bytes,
        fileName: saved?.name,
        hdr: hdr,
      ),
      for (final e in await _store.loadExports(projectId))
        if (e.address != address) e,
    ].take(_most).toList();
    await _store.saveExports(projectId, all);
    await _show(all);
  });

  Future<void> _show(List<PastExport> all) async {
    final found = all.isEmpty
        ? const <SavedVideo?>[]
        : await engine.savedVideos([for (final e in all) e.address]);
    _there = [
      for (final (i, e) in all.indexed)
        if (i < found.length)
          if (found[i] case final video? when e.isSame(video)) e,
    ];
    if (!_disposed) notifyListeners();
  }

  /// One after another, so that no export is lost.
  Future<void> _inTurn(Future<void> Function() work) => _last = _last
      .then((_) => work())
      .catchError((Object e) => debugPrint('Exports: $e'));

  /// A small picture of it, or null.
  Future<Uint8List?> picture(PastExport export) => _pictures[export.address] ??=
      engine.savedPicture(export.address).catchError((Object _) => null);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
