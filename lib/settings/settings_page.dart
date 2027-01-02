import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../audio/playlist_pages.dart';
import '../ai/ai_session.dart';
import '../ai/ai_settings_page.dart';
import '../data/project_store.dart';
import '../data/space.dart';
import '../engine/media_engine.dart';
import '../projects/back_up.dart';
import '../projects/project_actions.dart';
import '../smart/model_dialogs.dart';
import '../theme.dart';
import '../widgets/scene_icons.dart';
import 'space_bar.dart';
import 'storage_page.dart';
import 'text_styles_page.dart';
import '../widgets/notice.dart';

/// Everything that is about the whole app and not about one project.
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.store,
    required this.engine,
    required this.ai,
  });
  final ProjectStore store;
  final MediaEngine engine;
  final AiSession ai;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Space? _space;
  String? _version;
  var _copies = false;

  @override
  void initState() {
    super.initState();
    unawaited(_measure());
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final copies = await widget.store.loadProxyChoice();
      final facts = await widget.engine.appSpace();
      if (!mounted) return;
      setState(() {
        _copies = copies;
        _version = facts['version'] as String?;
      });
    } on Exception {
      return; // Off, and without a version.
    }
  }

  Future<void> _measure() async {
    try {
      final space = await Space.measure(widget.store, widget.engine);
      if (mounted) setState(() => _space = space);
    } on Exception {
      return; // The page itself says why.
    }
  }

  Future<void> _go(Widget page) =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _turnCopies(bool on) async {
    setState(() => _copies = on);
    try {
      await widget.store.saveProxyChoice(on);
    } on FileSystemException catch (e) {
      if (mounted) {
        sayIn(context, 'Could not save: ${e.message}', NoticeKind.error);
      }
    }
  }

  Future<void> _backUpAll() async {
    final projects = await widget.store.list();
    if (!mounted) return;
    if (projects.isEmpty) return sayIn(context, 'There are no projects yet');
    if (projects.any((p) => isBusy(context, p, widget.ai, widget.engine))) {
      return;
    }
    await backUp(context, projects, widget.store, widget.engine);
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Text(text, style: const TextStyle(color: SceneColors.muted)),
  );

  Widget _entry(
    IconData icon,
    String title,
    String about,
    VoidCallback onTap, {
    bool opens = false,
  }) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(about),
    trailing: opens ? const Icon(SceneIcons.moreInside, size: 16) : null,
    onTap: onTap,
  );

  @override
  Widget build(BuildContext context) {
    final space = _space;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          _heading('Storage'),
          ListTile(
            title: Text(
              space == null
                  ? 'Measuring…'
                  : '${sizeInWords(space.all)} used, '
                        '${sizeInWords(space.free)} free',
            ),
            subtitle: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  if (space != null) SpaceBar(space: space),
                  const Text('See each project, and free up room'),
                ],
              ),
            ),
            trailing: const Icon(SceneIcons.moreInside, size: 16),
            onTap: () async {
              await _go(
                StoragePage(
                  store: widget.store,
                  engine: widget.engine,
                  ai: widget.ai,
                ),
              );
              await _measure();
            },
          ),
          _heading('Projects'),
          _entry(
            SceneIcons.save,
            'Back up all projects',
            'Into one file, with their media',
            _backUpAll,
          ),
          _entry(
            SceneIcons.history,
            'Restore a backup',
            'Adds its projects to yours',
            () async {
              await restoreBackup(context, widget.store, widget.engine);
              await _measure();
            },
          ),
          _heading('Editing'),
          ListenableBuilder(
            listenable: widget.ai,
            builder: (context, _) => _entry(
              SceneIcons.ai,
              'Auto Edit',
              widget.ai.isSetUp
                  ? 'Computer, API key, AI and model'
                  : 'Not set up yet',
              () => _go(AiSettingsPage(session: widget.ai)),
              opens: true,
            ),
          ),
          _entry(
            SceneIcons.download,
            'Smart tools',
            'Models that run on this phone',
            () async {
              await showModels(context, widget.store, widget.engine);
              await _measure();
            },
            opens: true,
          ),
          _entry(
            SceneIcons.savedStyles,
            'Text styles',
            'Those you saved, for use in every project',
            () => _go(TextStylesPage(store: widget.store)),
            opens: true,
          ),
          _entry(
            SceneIcons.playlist,
            'Playlists',
            'Sounds from YouTube to use again',
            () => _go(PlaylistsPage(playlists: widget.store.playlists)),
            opens: true,
          ),
          SwitchListTile(
            secondary: const Icon(SceneIcons.video),
            title: const Text('Preview with small copies'),
            subtitle: const Text(
              'Large videos play more smoothly while editing, but take more '
              'room. Exports always use the originals',
            ),
            value: _copies,
            onChanged: _turnCopies,
          ),
          _heading('About'),
          ListTile(
            leading: const Icon(SceneIcons.info),
            title: const Text('Single Scene'),
            subtitle: Text(_version == null ? '' : 'Version $_version'),
          ),
        ],
      ),
    );
  }
}
