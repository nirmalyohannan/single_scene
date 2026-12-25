import 'commands.dart';
import 'model.dart';

class _Step {
  _Step(this.before, this.label, this.group);
  final Project before;
  final String label;
  final String? group;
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

  /// Increases on every change, including undo and redo.
  int get revision => _revision;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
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
