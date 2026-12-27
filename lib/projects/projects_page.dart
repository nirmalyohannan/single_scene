import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import '../ai/ai_session.dart';
import '../data/backup.dart';
import '../data/project_store.dart';
import '../editor/editor_page.dart';
import '../engine/media_engine.dart';
import '../widgets/name_dialog.dart';
import '../widgets/scene_icons.dart';
import '../widgets/wordmark.dart';
import '../widgets/working_border.dart';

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
  late final _backups = BackupStore(widget.store);

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    unawaited(_backups.clear().onError<FileSystemException>((_, _) {}));
  }

  Future<void> _refresh() async {
    final projects = await widget.store.list();
    if (mounted) setState(() => _projects = projects);
  }

  Future<void> _open(Project project) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => EditorPage(
          project: project,
          store: widget.store,
          engine: widget.engine,
          ai: widget.ai,
        ),
      ),
    );
    await _refresh();
  }

  Future<void> _create() async {
    final number = (_projects?.length ?? 0) + 1;
    await _open(await widget.store.create('Project $number'));
  }

  /// Whether the AI is changing this project, which rules out other changes.
  bool _busy(ProjectSummary item) {
    if (widget.ai.busyProjectId != item.id) return false;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('The AI is still working on this project')),
    );
    return true;
  }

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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not copy: ${e.osError?.message ?? e.message}'),
        ),
      );
    }
    await _refresh();
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Shows how far [work] is, with a way to stop it. Returns null if it did not
  /// succeed.
  Future<T?> _withProgress<T>(String title, Future<T> Function() work) async {
    var open = true;
    final closed = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ProgressDialog(title: title, engine: widget.engine),
    ).then((_) => open = false);
    try {
      return await work();
    } on PlatformException catch (e) {
      if (e.code != 'cancelled') _say(e.message ?? 'It did not work');
    } on FormatException catch (e) {
      _say(e.message);
    } on FileSystemException catch (e) {
      _say('It did not work: ${e.osError?.message ?? e.message}');
    } finally {
      if (open && mounted) Navigator.of(context, rootNavigator: true).pop();
      await closed;
    }
    return null;
  }

  Future<void> _backUp(List<ProjectSummary> items) async {
    if (items.any(_busy)) return;
    final saved = await _withProgress(
      'Backing up',
      () => widget.engine.writeBackup(
        _backups.fileName(items, DateTime.now()),
        info: _backups.info(items),
        folders: _backups.folders(items),
        // Saved looks belong to all projects.
        extra: [if (items.length > 1) widget.store.looksFile.path],
      ),
    );
    if (saved == true) _say('Backup saved');
  }

  Future<void> _restore() async {
    final names = await _withProgress('Restoring', () async {
      await _backups.clear();
      return await widget.engine.readBackup(_backups.unpacked.path)
          ? await _backups.takeIn()
          : const <String>[];
    });
    if (names != null && names.isNotEmpty) {
      _say(
        names.length == 1
            ? '${names.single} is back'
            : '${names.length} projects are back',
      );
    }
    await _refresh();
  }

  Future<void> _delete(ProjectSummary item) async {
    if (_busy(item)) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${item.name}?'),
        content: const Text(
          'This deletes the project and its copies of your media. '
          'Files in your gallery are not affected.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    // One by one, so that the computer forgets them too.
    for (final chat in await widget.ai.chats.list(item.id)) {
      await widget.ai.deleteChat(item.id, chat);
    }
    await widget.store.delete(item.id);
    await _refresh();
  }

  Widget _tile(ProjectSummary item) => ListenableBuilder(
    listenable: widget.ai,
    builder: (context, _) {
      final working = widget.ai.busyProjectId == item.id;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: WorkingBorder(
          working: working,
          radius: 16,
          child: ListTile(
            leading: const Icon(SceneIcons.movie),
            title: Row(
              children: [
                Flexible(
                  child: Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (working) ...[
                  const SizedBox(width: 8),
                  const WorkingBadge(),
                ],
              ],
            ),
            subtitle: Text(
              MaterialLocalizations.of(context).formatMediumDate(item.modified),
            ),
            onTap: () async => _open(await widget.store.load(item.id)),
            trailing: PopupMenuButton<VoidCallback>(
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
                  value: () => _backUp([item]),
                  child: const Text('Back up'),
                ),
                PopupMenuItem(
                  value: () => _delete(item),
                  child: const Text('Delete'),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final projects = _projects;
    return Scaffold(
      appBar: AppBar(
        title: const Wordmark(),
        actions: [
          PopupMenuButton<VoidCallback>(
            tooltip: 'Backups',
            icon: const Icon(SceneIcons.more),
            onSelected: (action) => action(),
            itemBuilder: (_) => [
              if (projects != null && projects.isNotEmpty)
                PopupMenuItem(
                  value: () => _backUp(projects),
                  child: const Text('Back up all projects'),
                ),
              PopupMenuItem(
                value: _restore,
                child: const Text('Restore a backup'),
              ),
            ],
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
          : ListView(
              padding: const EdgeInsets.only(bottom: 96),
              children: [for (final item in projects) _tile(item)],
            ),
    );
  }
}

class _ProgressDialog extends StatelessWidget {
  const _ProgressDialog({required this.title, required this.engine});
  final String title;
  final MediaEngine engine;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: AlertDialog(
      title: Text(title),
      content: StreamBuilder(
        stream: engine.exportProgress,
        builder: (_, part) => LinearProgressIndicator(value: part.data),
      ),
      actions: [
        TextButton(onPressed: engine.cancelExport, child: const Text('Cancel')),
      ],
    ),
  );
}
