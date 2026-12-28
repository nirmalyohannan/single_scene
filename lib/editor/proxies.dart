import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import '../data/project_store.dart';
import '../engine/media_engine.dart';

/// Small copies of a project's videos, which only the preview shows. Exports
/// and the AI always use the original files.
class Proxies extends ChangeNotifier {
  Proxies(this._store, this._engine, this._projectId, this._report) {
    _engine.work.addListener(_work);
  }

  /// Lines of a copy, as in Proxy.kt. Videos that are hardly larger need none.
  static const lines = 720;

  final ProjectStore _store;
  final MediaEngine _engine;
  final String _projectId;
  final void Function(String message) _report;

  /// Finished copies by the id of their media.
  final paths = <String, String>{};

  /// Media that cannot be copied. They are not tried again until reopened.
  final _failed = <String>{};
  var _on = false;
  var _open = false;
  var _disposed = false;
  Iterable<MediaItem> _media = const [];
  StreamSubscription<double>? _progress;

  /// The video that is being copied, and how far it is, from 0 to 1.
  MediaItem? _making;
  var _part = 0.0;

  bool get on => _on;

  /// Videos that still need a copy, with the one in progress.
  int get left => _missing.length;
  bool get making => _making != null;
  double get part => _part;

  /// What the preview shows instead of the original files.
  Map<String, String> get shown => _on ? paths : const {};

  static bool isWorthIt(MediaItem m) =>
      m.kind == MediaKind.video && min(m.width, m.height) > lines * 1.2;

  Iterable<MediaItem> get _missing => _media.where(
    (m) => isWorthIt(m) && !paths.containsKey(m.id) && !_failed.contains(m.id),
  );

  Future<void> load() async {
    try {
      _on = await _store.loadProxyChoice();
    } on Object {
      return; // Off is fine.
    }
    if (_disposed) return;
    notifyListeners();
    unawaited(_work());
  }

  Future<void> turn(bool on) async {
    if (_on == on) return;
    _on = on;
    _failed.clear();
    if (!on && making) unawaited(_engine.cancelProxy());
    notifyListeners();
    unawaited(_work());
    try {
      await _store.saveProxyChoice(on);
    } on FileSystemException {
      // It still counts until the app is closed.
    }
  }

  /// Which files the project has now.
  void use(Iterable<MediaItem> media) {
    _media = media;
    unawaited(_work());
  }

  /// Copies are only made while the editor is visible, because an export needs
  /// the same parts of the phone.
  set open(bool open) {
    if (_open == open) return;
    _open = open;
    if (!open && making) unawaited(_engine.cancelProxy());
    if (open) unawaited(_work());
  }

  Future<void> _work() async {
    if (making || !_on || !_open || _disposed) return;
    // An export of another project needs the same parts of the phone.
    if (_engine.work.now != null) return;
    final media = _missing.firstOrNull;
    if (media == null) return;
    _making = media;
    _part = 0;
    _progress = _engine.proxyProgress.listen((part) {
      _part = part;
      notifyListeners();
    });
    try {
      final file = _store.proxyFile(_projectId, media.id);
      if (!file.existsSync()) {
        notifyListeners();
        await file.parent.create(recursive: true);
        await _engine.makeProxy(media.path, file.path);
      }
      paths[media.id] = file.path;
    } on PlatformException catch (e) {
      if (e.code != 'cancelled') {
        _failed.add(media.id);
        _report(
          'No small copy of ${media.name}: ${e.message}. The original is shown',
        );
      }
    } on FileSystemException catch (e) {
      _failed.add(media.id);
      _report('No small copy: ${e.osError?.message ?? e.message}');
    }
    await _progress?.cancel();
    _progress = null;
    _making = null;
    if (_disposed) return;
    notifyListeners();
    unawaited(_work());
  }

  /// Deletes all copies of this project.
  Future<void> clear() async {
    await turn(false);
    paths.clear();
    try {
      await _store.deleteProxies(_projectId);
    } on FileSystemException catch (e) {
      _report('Could not delete: ${e.osError?.message ?? e.message}');
    }
    if (!_disposed) notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _engine.work.removeListener(_work);
    if (making) unawaited(_engine.cancelProxy());
    unawaited(_progress?.cancel());
    super.dispose();
  }
}

/// Whether a timeline shows one of [proxies] at a moment.
bool showsProxy(
  Project project,
  Timeline timeline,
  int at,
  Map<String, String> proxies,
) {
  if (proxies.isEmpty) return false;
  for (final track in timeline.tracks) {
    if (track.kind != TrackKind.video || track.hidden) continue;
    for (final clip in track.clips) {
      if (at < clip.start || at >= clip.end) continue;
      final media = project.mediaById(clip.mediaId);
      if (proxies.containsKey(media.id)) return true;
      if (media.kind == MediaKind.timeline &&
          showsProxy(
            project,
            project.timelineById(media.id),
            clip.sourceAt(at),
            proxies,
          )) {
        return true;
      }
    }
  }
  return false;
}
