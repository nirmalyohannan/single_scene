import '../engine/work.dart';
import '../widgets/progress_dialog.dart';
import 'editor_controller.dart';

/// Does something long for the project of [c]. The editor shows how far it is,
/// and the user can leave the project meanwhile. Returns null if it did not
/// succeed.
Future<T?> workOn<T>(
  EditorController c,
  String title,
  Future<T> Function() work,
) => doWork(
  c.engine.work,
  WorkItem(c.project.id, c.project.name, title),
  work,
  say: c.report,
);
