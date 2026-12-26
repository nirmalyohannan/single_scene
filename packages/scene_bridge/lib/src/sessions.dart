import 'dart:convert';
import 'dart:io';

/// The conversations that the AI tools keep for this bridge, so that it can
/// delete them again, and only them.
class Sessions {
  Sessions(this._file) {
    try {
      for (final MapEntry(:key, :value)
          in (jsonDecode(_file.readAsStringSync()) as Map).entries) {
        final [provider, id] = (key as String).split(' ');
        _used[(provider, id)] = DateTime.parse(value as String);
      }
    } on Object {
      // None yet, or a damaged list.
    }
  }

  final File _file;
  final _used = <(String, String), DateTime>{};

  bool contains(String provider, String id) =>
      _used.containsKey((provider, id));

  void use(String provider, String id) {
    _used[(provider, id)] = DateTime.now();
    _save();
  }

  void remove(String provider, String id) {
    if (_used.remove((provider, id)) != null) _save();
  }

  /// Provider and id of those not used for [age].
  List<(String, String)> unusedFor(Duration age) {
    final limit = DateTime.now().subtract(age);
    return [
      for (final MapEntry(:key, :value) in _used.entries)
        if (value.isBefore(limit)) key,
    ];
  }

  void _save() {
    final next = File('${_file.path}.new')
      ..writeAsStringSync(
        jsonEncode({
          for (final MapEntry(key: (provider, id), :value) in _used.entries)
            '$provider $id': value.toIso8601String(),
        }),
      );
    next.renameSync(_file.path);
  }
}
