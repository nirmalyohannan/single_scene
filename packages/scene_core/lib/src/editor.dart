import 'dart:convert';
import 'dart:math';

import 'commands.dart';
import 'model.dart';

class _Step {
  _Step(this.before, this.label, this.group);
  final Project before;
  final String label;
  final String? group;

  Map<String, Object?> toJson() => {
    'project': before.toJson(),
    'label': label,
    if (group != null) 'group': group,
  };

  factory _Step.fromJson(Map<String, Object?> j) => _Step(
    Project.fromJson((j['project'] as Map).cast<String, Object?>()),
    j['label'] as String,
    j['group'] as String?,
  );
}

/// Holds a project and is the only way to change it.
class Editor {
  Editor(Project project, {String Function()? newId})
    : _project = project,
      _newId = newId ?? randomId {
    project.validate();
  }

  static const _undoLimit = 200;
  static const _requestLimit = 500;

  final String Function() _newId;
  final _undo = <_Step>[];
  final _redo = <_Step>[];
  final _handled = <String, EditResult>{};

  Project _project;
  int _revision = 0;

  Project get project => _project;

  /// The newest undo and redo steps, to be saved next to the project.
  Map<String, Object?> historyToJson({int limit = 50}) {
    List<Object?> newest(List<_Step> steps) => [
      for (final s in steps.skip(max(0, steps.length - limit))) s.toJson(),
    ];
    return {
      'current': _project.toJson(),
      'undo': newest(_undo),
      'redo': newest(_redo),
    };
  }

  /// Restores steps from [historyToJson]. Returns false, changing nothing,
  /// if they belong to another state of the project or cannot be read.
  bool restoreHistory(Map<String, Object?> json) {
    try {
      if (jsonEncode(json['current']) != jsonEncode(_project.toJson())) {
        return false;
      }
      List<_Step> read(String key) => [
        for (final s in json[key] as List)
          _Step.fromJson((s as Map).cast<String, Object?>()),
      ];
      final undo = read('undo');
      final redo = read('redo');
      _undo
        ..clear()
        ..addAll(undo);
      _redo
        ..clear()
        ..addAll(redo);
      return true;
    } on Object {
      return false;
    }
  }

  /// Increases on every change, including undo and redo.
  int get revision => _revision;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// The group of the step that undo would revert.
  String? get lastGroup => _undo.isEmpty ? null : _undo.last.group;
  String? get undoLabel => _undo.isEmpty ? null : _undo.last.label;

  /// Runs [calls] as one undo step. If one fails, none are applied.
  ///
  /// [expectedRevision] rejects edits based on an outdated project.
  /// [requestId] makes a retried request return its first result.
  /// Consecutive steps with the same [group], such as one AI turn, are undone
  /// together. An edit made in between by someone else splits the group, so
  /// undo never discards it unseen.
  EditResult apply(
    List<CommandCall> calls, {
    int? expectedRevision,
    String? requestId,
    String? group,
    String? label,
  }) {
    final repeated = _handled[requestId];
    if (repeated != null) return repeated;
    if (calls.isEmpty) throw const EditException('No commands to run');
    if (expectedRevision != null && expectedRevision != _revision) {
      throw EditException(
        'The project changed: expected revision $expectedRevision, '
        'now $_revision. Read it again before editing.',
      );
    }

    final before = _project;
    final created = <String>[];
    var next = before;
    for (final call in calls) {
      next = runCommand(next, call, () {
        final id = _newId();
        created.add(id);
        return id;
      });
    }
    next.validate();

    final joins =
        group != null && _undo.isNotEmpty && _undo.last.group == group;
    if (!joins) {
      _undo.add(_Step(before, label ?? calls.first.name, group));
      if (_undo.length > _undoLimit) _undo.removeAt(0);
    }
    _redo.clear();
    _project = next;
    _revision++;

    final result = EditResult(_revision, List.unmodifiable(created));
    if (requestId != null) {
      _handled[requestId] = result;
      if (_handled.length > _requestLimit) {
        _handled.remove(_handled.keys.first);
      }
    }
    return result;
  }

  /// Adds a file with a "media_add" [call] and returns its id. This is no undo
  /// step: files stay in the project until they are removed by hand, also when
  /// the edit that used them is undone.
  String addMedia(CommandCall call) {
    final id = _newId();
    final next = runCommand(_project, call, () => id)..validate();
    final item = next.mediaById(id);
    for (final steps in [_undo, _redo]) {
      for (final (i, s) in steps.indexed) {
        steps[i] = _Step(
          s.before.copyWith(media: [...s.before.media, item]),
          s.label,
          s.group,
        );
      }
    }
    _project = next;
    _revision++;
    return id;
  }

  bool undo() => _swap(_undo, _redo);

  /// Undoes the last step only if it belongs to [group].
  bool undoGroup(String group) =>
      _undo.isNotEmpty && _undo.last.group == group && undo();

  bool redo() => _swap(_redo, _undo);

  bool _swap(List<_Step> from, List<_Step> to) {
    if (from.isEmpty) return false;
    final step = from.removeLast();
    to.add(_Step(_project, step.label, step.group));
    _project = step.before;
    _revision++;
    return true;
  }
}

class EditResult {
  const EditResult(this.revision, this.createdIds);
  final int revision;

  /// Ids made by the commands, in creation order.
  final List<String> createdIds;
}
