import 'dart:convert';
import 'dart:io';

/// What the computer's app shows of the past: phones, jobs and plan limits.
///
/// Holds no words of requests or answers.
class Activity {
  Activity(this._file) {
    try {
      final json = jsonDecode(_file.readAsStringSync()) as Map;
      devices.addAll((json['devices'] as Map).cast());
      jobs.addAll((json['jobs'] as List).cast());
      limits.addAll((json['limits'] as Map).cast());
    } on Object {
      // None yet, or a damaged file.
    }
  }

  /// The id of phones whose app does not send one.
  static const unnamed = 'phone';

  static const _keepFor = Duration(days: 30);
  static const _most = 500;

  final File _file;

  /// By the phone's id: name and when it was last here.
  final devices = <String, Map<String, Object?>>{};

  /// Finished requests, oldest first.
  final jobs = <Map<String, Object?>>[];

  /// By AI tool: how much of the plan is used, and when that was read.
  final limits = <String, Map<String, Object?>>{};

  void sawDevice(String id, String name) {
    // The same phone, before its app was updated.
    if (id != unnamed) devices.remove(unnamed);
    devices[id] = {'name': name, 'seen': _now()};
    _save();
  }

  void addJob(Map<String, Object?> job) {
    jobs.add(job);
    _save();
  }

  void setLimits(String provider, List<Map<String, Object?>> windows) {
    limits[provider] = {'read': _now(), 'windows': windows};
    _save();
  }

  static String _now() => DateTime.now().toUtc().toIso8601String();

  void _save() {
    final oldest = DateTime.now().subtract(_keepFor);
    bool isOld(Object? time) =>
        DateTime.tryParse('$time')?.isBefore(oldest) ?? true;
    jobs.removeWhere((j) => isOld(j['started']));
    if (jobs.length > _most) jobs.removeRange(0, jobs.length - _most);
    devices.removeWhere((_, d) => isOld(d['seen']));
    final next = File('${_file.path}.new')
      ..writeAsStringSync(
        jsonEncode({'devices': devices, 'jobs': jobs, 'limits': limits}),
      );
    next.renameSync(_file.path);
  }
}
