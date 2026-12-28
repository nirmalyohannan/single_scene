import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import '../ai/ai_session.dart';
import '../data/backup.dart';
import '../data/covers.dart';
import '../data/project_store.dart';
import '../editor/editor_page.dart';
import '../engine/media_engine.dart';
import '../settings/settings_page.dart';
import '../widgets/name_dialog.dart';
import '../widgets/scene_icons.dart';
import '../widgets/wordmark.dart';
import 'back_up.dart';
import 'project_actions.dart';
import 'project_tile.dart';
import '../widgets/notice.dart';

class ProjectsPage extends StatefulWidget {
  const ProjectsPage({
    super.key,
    required this.store,
    required this.engine,
    required this.ai,
  });
  final AiSession ai;
  final ProjectStore store;
  final MediaEngine engine;

  @override
  State<ProjectsPage> createState() => _ProjectsPageState();
}

class _ProjectsPageState extends State<ProjectsPage> {
  List<ProjectSummary>? _projects;
  late final _covers = Covers(widget.store, widget.engine);
  final _pictures = <String, File?>{};
  var _view = ProjectView.grid;
  var _drawing = false;
  late final StreamSubscription<String> _saves;
  Timer? _soon;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    unawaited(
      widget.store.loadView().then((view) {
        if (mounted) setState(() => _view = view);
      }),
    );
    // The last edits are saved after the editor has closed, and the AI may
    // still be editing.
    _saves = widget.store.saved.listen((_) {
      _soon?.cancel();
      _soon = Timer(const Duration(milliseconds: 400), () {
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
          unawaited(_refresh());
        }
      });
    });
    widget.engine.work.addListener(_draw);
    // Not while a backup is being restored.
    if (widget.engine.work.now == null) {
      unawaited(
        BackupStore(widget.store)
            .clear()
            .onError<FileSystemException>((_, _) {}),
      );
    }
  }

  @override
  void dispose() {
    widget.engine.work.removeListener(_draw);
    _soon?.cancel();
    unawaited(_saves.cancel());
    super.dispose();
  }

  Future<void> _refresh() async {
    final projects = await widget.store.list();
    if (!mounted) return;
    setState(() => _projects = projects);
    // What there is comes at once, and what changed follows.
    for (final p in projects) {
      if (_pictures[p.id] != null) continue;
      final file = await _covers.existing(p).onError((_, _) => null);
      if (!mounted) return;
      if (file != null) setState(() => _pictures[p.id] = file);
    }
    await _draw();
  }

  /// Brings the pictures up to date, one after the other. Not during an
  /// export, which needs the same parts of the phone.
  Future<void> _draw() async {
    if (_drawing) return;
    _drawing = true;
    try {
      for (final p in _projects ?? const <ProjectSummary>[]) {
        if (!mounted || widget.engine.work.now != null) return;
        final file = await _covers.of(p);
        if (!mounted) return;
        if (file?.path != _pictures[p.id]?.path) {
          setState(() => _pictures[p.id] = file);
        }
      }
    } finally {
      _drawing = false;
    }
  }

  Future<void> _open(String id) async {
    widget.engine.work.results.remove(id);
    // It is still open behind this page.
    if (widget.engine.work.parked case final parked?
        when parked.projectId == id) {
      return parked.back();
    }
    final Project project;
    try {
      project = await widget.store.load(id);
    } on Exception {
      if (mounted) {
        sayIn(context, 'This project cannot be read', NoticeKind.error);
      }
      return;
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => EditorPage(
          project: project,
          store: widget.store,
          engine: widget.engine,
          ai: widget.ai,
          others: (_) => ProjectsPage(
            store: widget.store,
            engine: widget.engine,
            ai: widget.ai,
          ),
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  Future<void> _create() async {
    final number = (_projects?.length ?? 0) + 1;
    final project = await widget.store.create('Project $number');
    await _open(project.id);
  }

  bool _busy(ProjectSummary item) =>
      isBusy(context, item, widget.ai, widget.engine);

  Future<void> _rename(ProjectSummary item) async {
    if (_busy(item)) return;
    final name = await showNameDialog(
      context,
      title: 'Rename project',
      initial: item.name,
    );
    if (name == null) return;
    final project = await widget.store.load(item.id);
    await widget.store.save(project.copyWith(name: name));
    await _refresh();
  }

  Future<void> _duplicate(ProjectSummary item) async {
    if (_busy(item)) return;
    try {
      await widget.store.duplicate(item.id);
    } on FileSystemException catch (e) {
      if (!mounted) return;
      sayIn(
        context,
        'Could not copy: ${e.osError?.message ?? e.message}',
        NoticeKind.error,
      );
    }
    await _refresh();
  }

  Future<void> _delete(ProjectSummary item) async {
    if (await deleteProject(
      context,
      item,
      store: widget.store,
      ai: widget.ai,
      engine: widget.engine,
    )) {
      await _refresh();
    }
  }

  Future<void> _settings() async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => SettingsPage(
          store: widget.store,
          engine: widget.engine,
          ai: widget.ai,
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  void _show(ProjectView view) {
    setState(() => _view = view);
    unawaited(
      widget.store.saveView(view).onError<FileSystemException>((_, _) {}),
    );
  }

  Widget _tile(ProjectSummary item) => ListenableBuilder(
    listenable: Listenable.merge([widget.ai, widget.engine.work]),
    builder: (context, _) {
      final work = widget.engine.work;
      return ProjectTile(
        item: item,
        view: _view,
        cover: _pictures[item.id],
        aiWorks: widget.ai.busyProjectId == item.id,
        work: work.now?.projectId == item.id ? work.now : null,
        result: work.results[item.id],
        onOpen: () => _open(item.id),
        menu: PopupMenuButton<VoidCallback>(
          icon: const Icon(SceneIcons.more),
          onSelected: (action) => action(),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: () => _rename(item),
              child: const Text('Rename'),
            ),
            PopupMenuItem(
              value: () => _duplicate(item),
              child: const Text('Duplicate'),
            ),
            PopupMenuItem(
              value: () => _busy(item)
                  ? null
                  : backUp(context, [item], widget.store, widget.engine),
              child: const Text('Back up'),
            ),
            PopupMenuItem(
              value: () => _delete(item),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
    },
  );

  Widget _list(List<ProjectSummary> projects) {
    const padding = EdgeInsets.fromLTRB(12, 8, 12, 96);
    Widget tile(BuildContext _, int i) =>
        KeyedSubtree(key: ValueKey(projects[i].id), child: _tile(projects[i]));
    return switch (_view) {
      ProjectView.grid => GridView.builder(
        padding: padding,
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 240,
          mainAxisExtent: 250,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
        ),
        itemCount: projects.length,
        itemBuilder: tile,
      ),
      ProjectView.list => ListView.separated(
        padding: padding,
        itemCount: projects.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: tile,
      ),
      ProjectView.large => ListView.separated(
        padding: padding,
        itemCount: projects.length,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (context, i) =>
            SizedBox(height: 300, child: tile(context, i)),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final projects = _projects;
    return ListenableBuilder(
      listenable: widget.engine.work,
      builder: (context, page) => PopScope(
        // Behind this page is only a project that is still being worked on.
        // Leaving the app is what Back does here.
        canPop: widget.engine.work.parked == null,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) unawaited(SystemNavigator.pop());
        },
        child: page!,
      ),
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: const FittedBox(fit: BoxFit.scaleDown, child: Wordmark()),
          actions: [
            PopupMenuButton<ProjectView>(
              tooltip: 'View',
              icon: Icon(_icons[_view]),
              initialValue: _view,
              onSelected: _show,
              itemBuilder: (_) => [
                for (final (view, label) in const [
                  (ProjectView.grid, 'Grid'),
                  (ProjectView.list, 'List'),
                  (ProjectView.large, 'Large'),
                ])
                  PopupMenuItem(
                    value: view,
                    child: Row(
                      spacing: 12,
                      children: [Icon(_icons[view], size: 20), Text(label)],
                    ),
                  ),
              ],
            ),
            IconButton(
              tooltip: 'Settings',
              onPressed: _settings,
              icon: const Icon(SceneIcons.settings),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _create,
          icon: const Icon(SceneIcons.add),
          label: const Text('New project'),
        ),
        body: projects == null
            ? const Center(child: CircularProgressIndicator())
            : projects.isEmpty
            ? const Center(child: Text('Create a project to start editing'))
            : _list(projects),
      ),
    );
  }

  static const _icons = {
    ProjectView.grid: SceneIcons.viewGrid,
    ProjectView.list: SceneIcons.viewList,
    ProjectView.large: SceneIcons.viewLarge,
  };
}
