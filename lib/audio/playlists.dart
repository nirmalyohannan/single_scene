import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/project_store.dart';
import 'audio_source.dart';

/// Sounds from the internet that the user wants to find again, in every
/// project. Only where they come from is kept, not the sounds.
class Playlist {
  const Playlist(this.name, [this.sounds = const []]);

  /// No two have the same one, whatever its capitals.
  final String name;
  final List<FoundSound> sounds;

  bool has(FoundSound sound) => sounds.any((s) => s.id == sound.id);
  bool isCalled(String other) =>
      name.toLowerCase() == other.trim().toLowerCase();

  /// With the sounds of [more] that it does not have yet.
  Playlist plus(Iterable<FoundSound> more) => Playlist(name, [
    ...sounds,
    for (final s in more)
      if (!has(s)) s,
  ]);

  Map<String, Object?> toJson() => {
    'name': name,
    'sounds': [for (final s in sounds) s.toJson()],
  };

  factory Playlist.fromJson(Map<String, Object?> j) =>
      Playlist(j['name'] as String, [
        for (final s in j['sounds'] as List)
          FoundSound.fromJson((s as Map).cast<String, Object?>()),
      ]);
}

/// All playlists. The screens and the AI change the same ones, so every change
/// waits for the one before it and starts from what was saved.
class Playlists extends ChangeNotifier {
  Playlists(this._store);
  final ProjectStore _store;

  static const longestName = 60;

  List<Playlist>? _all;

  /// Null until [load] is done.
  List<Playlist>? get all => _all;

  Future<void> _last = Future.value();

  /// Throws if they cannot be read. They are not replaced then.
  Future<List<Playlist>> load() async {
    final known = _all;
    if (known != null) return known;
    final read = await _store.loadPlaylists();
    // Another call may have been quicker, and its answer changed since.
    if (_all case final all?) return all;
    _all = read;
    notifyListeners();
    return read;
  }

  Future<void> _change(List<Playlist> Function(List<Playlist>) how) {
    final done = _last.then((_) async {
      final before = await load();
      final next = how(before);
      if (identical(next, before)) return;
      await _store.savePlaylists(next);
      _all = List.unmodifiable(next);
      notifyListeners();
    });
    _last = done.onError((_, _) {});
    return done;
  }

  /// Why [name] cannot be given to a playlist, or null. [but] may keep its own.
  String? problemWith(String name, {String? but}) {
    final clean = name.trim();
    if (clean.isEmpty) return 'Give it a name';
    if (clean.length > longestName) return 'That name is too long';
    final taken = (_all ?? const []).any(
      (p) => p.isCalled(clean) && !(but != null && p.isCalled(but)),
    );
    return taken ? 'There is one with that name already' : null;
  }

  /// Puts [sounds] in the playlist called [name], which is made if there is
  /// none.
  Future<void> add(String name, [List<FoundSound> sounds = const []]) =>
      _change(
        (all) => all.any((p) => p.isCalled(name))
            ? [for (final p in all) p.isCalled(name) ? p.plus(sounds) : p]
            : [...all, Playlist(name.trim()).plus(sounds)],
      );

  Future<void> remove(String name, FoundSound sound) => _change(
    (all) => [
      for (final p in all)
        p.isCalled(name)
            ? Playlist(p.name, [
                for (final s in p.sounds)
                  if (s.id != sound.id) s,
              ])
            : p,
    ],
  );

  Future<void> rename(String name, String to) => _change(
    (all) => [
      for (final p in all) p.isCalled(name) ? Playlist(to.trim(), p.sounds) : p,
    ],
  );

  Future<void> delete(String name) => _change(
    (all) => [
      for (final p in all)
        if (!p.isCalled(name)) p,
    ],
  );

  /// Adds those of a backup. One that has the same name gets what it lacks.
  Future<void> merge(List<Playlist> more) => _change((all) {
    final next = [...all];
    for (final p in more) {
      final i = next.indexWhere((q) => q.isCalled(p.name));
      i < 0 ? next.add(p) : next[i] = next[i].plus(p.sounds);
    }
    return next;
  });
}
