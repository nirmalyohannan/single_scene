import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ai/ai_session.dart';
import '../data/covers.dart';
import '../data/project_store.dart';
import '../data/space.dart';
import '../engine/media_engine.dart';
import '../projects/project_actions.dart';
import '../smart/model_dialogs.dart';
import '../theme.dart';
import '../widgets/scene_icons.dart';
import 'space_bar.dart';
import '../widgets/notice.dart';

/// What takes room on the phone, with ways to free it.
class StoragePage extends StatefulWidget {
  const StoragePage({
    super.key,
    required this.store,
    required this.engine,
    required this.ai,
  });
  final ProjectStore store;
  final MediaEngine engine;
  final AiSession ai;

  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  Space? _space;
  String? _problem;
  final _covers = <String, File?>{};

  @override
  void initState() {
    super.initState();
    unawaited(_measure());
  }

  Future<void> _measure() async {
    try {
      final space = await Space.measure(widget.store, widget.engine);
      final covers = Covers(widget.store, widget.engine);
      for (final p in space.projects) {
        _covers[p.project.id] ??= await covers.existing(p.project);
      }
      if (mounted) {
        setState(() {
          _space = space;
          _problem = null;
        });
      }
    } on Exception catch (e) {
      if (mounted) setState(() => _problem = 'It cannot be measured: $e');
    }
  }

  Future<void> _delete(ProjectSpace p) async {
    if (await deleteProject(
      context,
      p.project,
      store: widget.store,
      ai: widget.ai,
      engine: widget.engine,
      size: sizeInWords(p.all),
    )) {
      if (mounted) {
        sayIn(
          context,
          '${sizeInWords(p.all)} are free again',
          NoticeKind.success,
        );
      }
      await _measure();
    }
  }

  Future<void> _deleteCopies(List<ProjectSpace> projects) async {
    for (final p in projects) {
      if (isBusy(context, p.project, widget.ai, widget.engine)) return;
    }
    try {
      for (final p in projects) {
        await widget.store.deleteProxies(p.project.id);
      }
    } on FileSystemException catch (e) {
      if (mounted) {
        sayIn(context, 'Could not delete: ${e.message}', NoticeKind.error);
      }
    }
    await _measure();
  }

  Future<void> _clearTemporary() async {
    // They may be in use.
    if (widget.ai.busy || widget.engine.work.now != null) {
      return sayIn(
        context,
        widget.engine.work.problem ?? 'Wait until the AI has finished',
        NoticeKind.warning,
      );
    }
    try {
      await widget.engine.clearTemporary();
    } on PlatformException catch (e) {
      if (mounted) {
        sayIn(context, 'Could not delete: ${e.message}', NoticeKind.error);
      }
    }
    await _measure();
  }

  Widget _part(String name, int bytes, Color color) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Container(
          width: 10,
          height: 10,
          margin: const EdgeInsets.only(right: 10),
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        Expanded(child: Text(name)),
        Text(
          sizeInWords(bytes),
          style: const TextStyle(color: SceneColors.muted),
        ),
      ],
    ),
  );

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );

  Widget _project(ProjectSpace p, int largest) => ListTile(
    leading: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox.square(
        dimension: 48,
        child: switch (_covers[p.project.id]) {
          null => const ColoredBox(
            color: SceneColors.track,
            child: Icon(SceneIcons.movie, color: SceneColors.muted),
          ),
          final file => Image.file(
            file,
            fit: BoxFit.cover,
            cacheWidth: 160,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        },
      ),
    ),
    title: Row(
      children: [
        Expanded(
          child: Text(
            p.project.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        Text(sizeInWords(p.all), style: Theme.of(context).textTheme.bodyMedium),
      ],
    ),
    subtitle: Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          LinearProgressIndicator(
            value: largest == 0 ? 0 : p.all / largest,
            color: SceneColors.text,
            backgroundColor: SceneColors.track,
          ),
          if (p.copies > 0)
            Text('${sizeInWords(p.copies)} are small copies for the preview'),
        ],
      ),
    ),
    trailing: IconButton(
      tooltip: 'Delete ${p.project.name}',
      onPressed: () => _delete(p),
      icon: const Icon(SceneIcons.delete),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final space = _space;
    return Scaffold(
      appBar: AppBar(title: const Text('Storage')),
      body: space == null
          ? Center(
              child: _problem == null
                  ? const CircularProgressIndicator()
                  : Text(_problem!),
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        sizeInWords(space.all),
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      Text(
                        'used by Single Scene. '
                        '${sizeInWords(space.free)} are free on this phone',
                        style: const TextStyle(color: SceneColors.muted),
                      ),
                      const SizedBox(height: 16),
                      SpaceBar(space: space),
                      const SizedBox(height: 12),
                      for (final (name, bytes, color) in partsOf(space))
                        _part(name, bytes, color),
                    ],
                  ),
                ),
                _heading('Free up room'),
                ListTile(
                  leading: const Icon(SceneIcons.reset),
                  title: const Text('Clear temporary files'),
                  subtitle: Text(sizeInWords(space.temporary)),
                  enabled: space.temporary > 0,
                  onTap: _clearTemporary,
                ),
                if (space.copies > 0)
                  ListTile(
                    leading: const Icon(SceneIcons.video),
                    title: const Text('Delete small copies for the preview'),
                    subtitle: Text(
                      '${sizeInWords(space.copies)}. They are made again when '
                      'needed. Your originals stay',
                    ),
                    onTap: () => _deleteCopies([
                      for (final p in space.projects)
                        if (p.copies > 0) p,
                    ]),
                  ),
                ListTile(
                  leading: const Icon(SceneIcons.ai),
                  title: const Text('Smart tools'),
                  subtitle: Text(
                    '${sizeInWords(space.models)}. Delete the ones you do not '
                    'use',
                  ),
                  trailing: const Icon(SceneIcons.moreInside, size: 16),
                  onTap: () async {
                    await showModels(context, widget.store, widget.engine);
                    await _measure();
                  },
                ),
                if (space.projects.isNotEmpty) _heading('Projects'),
                for (final p in space.projects)
                  _project(p, space.projects.first.all),
              ],
            ),
    );
  }
}
