import 'dart:io';
import 'dart:math';

import '../engine/media_engine.dart';
import 'project_store.dart';

/// What one project takes on the phone, in bytes.
class ProjectSpace {
  const ProjectSpace(this.project, {required this.all, required this.copies});
  final ProjectSummary project;
  final int all;

  /// The small copies for the preview, which can be made again.
  final int copies;
}

/// What the whole app takes on the phone, in bytes.
class Space {
  const Space({
    required this.projects,
    required this.models,
    required this.app,
    required this.temporary,
    required this.other,
    required this.free,
  });

  /// The largest first.
  final List<ProjectSpace> projects;
  final int models;
  final int app;
  final int temporary;
  final int other;

  /// What is left on the phone.
  final int free;

  int get inProjects => projects.fold(0, (sum, p) => sum + p.all);
  int get copies => projects.fold(0, (sum, p) => sum + p.copies);
  int get all => inProjects + models + app + temporary + other;

  static Future<Space> measure(ProjectStore store, MediaEngine engine) async {
    final projects = [
      for (final p in await store.list())
        ProjectSpace(
          p,
          all: await sizeOf(store.folder(p.id)),
          copies: await sizeOf(store.proxies(p.id)),
        ),
    ]..sort((a, b) => b.all.compareTo(a.all));
    final models = await sizeOf(store.modelsFolder);
    final facts = await engine.appSpace();
    int fact(String name) => (facts[name] as int?) ?? 0;
    final temporary = fact('temporary');
    final known = projects.fold(models + temporary, (sum, p) => sum + p.all);
    return Space(
      projects: projects,
      models: models,
      app: fact('app'),
      temporary: temporary,
      other: max(0, fact('data') - known),
      free: fact('free'),
    );
  }

  static Future<int> sizeOf(Directory folder) async {
    if (!folder.existsSync()) return 0;
    var sum = 0;
    await for (final f in folder.list(recursive: true, followLinks: false)) {
      if (f is! File) continue;
      try {
        sum += await f.length();
      } on FileSystemException {
        continue; // It was deleted in the meantime.
      }
    }
    return sum;
  }
}

/// [bytes] as the phone's own settings show them.
String sizeInWords(int bytes) => switch (bytes) {
  < 1000 * 1000 => '${(bytes / 1000).ceil()} KB',
  < 1000 * 1000 * 1000 =>
    '${(bytes / 1e6).toStringAsFixed(bytes < 1e7 ? 1 : 0)} MB',
  _ => '${(bytes / 1e9).toStringAsFixed(1)} GB',
};
