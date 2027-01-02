import 'dart:io';

import 'package:flutter/material.dart';

import '../projects/project_actions.dart';
import '../theme.dart';
import '../widgets/notice.dart';
import '../widgets/scene_icons.dart';
import 'audio_source.dart';
import 'find_sound_page.dart' show clockTime;
import 'playlists.dart';

/// Opens a sound, and says whether it was added to the timeline.
typedef OpenSound = Future<bool> Function(BuildContext context, FoundSound);

/// Tells the user if [change] could not be saved. Returns whether it was.
Future<bool> _try(BuildContext context, Future<void> change) async {
  try {
    await change;
    return true;
  } on FileSystemException catch (e) {
    if (context.mounted) {
      sayIn(
        context,
        'Could not save: ${e.osError?.message ?? e.message}',
        NoticeKind.error,
      );
    }
  } on Object {
    if (context.mounted) {
      sayIn(context, 'Your playlists could not be read', NoticeKind.error);
    }
  }
  return false;
}

Future<String?> _askName(
  BuildContext context,
  Playlists playlists, {
  String? now,
}) => showDialog<String>(
  context: context,
  builder: (_) => _NameDialog(playlists: playlists, now: now),
);

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.playlists, this.now});
  final Playlists playlists;
  final String? now;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.now);
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final problem = widget.playlists.problemWith(_name.text, but: widget.now);
    if (problem == null) return Navigator.pop(context, _name.text.trim());
    setState(() => _problem = problem);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.now == null ? 'New playlist' : 'Rename playlist'),
    content: TextField(
      controller: _name,
      autofocus: true,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(hintText: 'Name', errorText: _problem),
      onChanged: (_) {
        if (_problem != null) setState(() => _problem = null);
      },
      onSubmitted: (_) => _done(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _done,
        child: Text(widget.now == null ? 'Create' : 'Rename'),
      ),
    ],
  );
}

String _count(Playlist p) => switch (p.sounds.length) {
  0 => 'Empty',
  1 => '1 sound',
  final n => '$n sounds',
};

/// Shows in which playlists a sound is, and changes that.
class KeepButton extends StatelessWidget {
  const KeepButton({super.key, required this.playlists, required this.sound});
  final Playlists playlists;
  final FoundSound sound;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: playlists,
    builder: (context, _) {
      final kept = playlists.all?.any((p) => p.has(sound)) ?? false;
      return IconButton(
        tooltip: kept ? 'In a playlist' : 'Save to a playlist',
        icon: Icon(kept ? SceneIcons.kept : SceneIcons.keep),
        onPressed: () async {
          FocusScope.of(context).unfocus();
          if (!await _try(context, playlists.load()) || !context.mounted) {
            return;
          }
          await showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (_) => _KeepSheet(playlists: playlists, sound: sound),
          );
        },
      );
    },
  );
}

class _KeepSheet extends StatelessWidget {
  const _KeepSheet({required this.playlists, required this.sound});
  final Playlists playlists;
  final FoundSound sound;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: ListenableBuilder(
        listenable: playlists,
        builder: (context, _) => ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: const Text('Save to a playlist'),
              subtitle: Text(
                sound.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            for (final p in playlists.all ?? const <Playlist>[])
              CheckboxListTile(
                title: Text(p.name),
                subtitle: Text(_count(p)),
                value: p.has(sound),
                onChanged: (on) => _try(
                  context,
                  on == true
                      ? playlists.add(p.name, [sound])
                      : playlists.remove(p.name, sound),
                ),
              ),
            ListTile(
              leading: const Icon(SceneIcons.add),
              title: const Text('New playlist'),
              onTap: () async {
                final name = await _askName(context, playlists);
                if (name == null || !context.mounted) return;
                await _try(context, playlists.add(name, [sound]));
              },
            ),
          ],
        ),
      ),
    ),
  );
}

/// All playlists. With [onOpen] their sounds can be used.
class PlaylistsPage extends StatefulWidget {
  const PlaylistsPage({super.key, required this.playlists, this.onOpen});
  final Playlists playlists;
  final OpenSound? onOpen;

  @override
  State<PlaylistsPage> createState() => _PlaylistsPageState();
}

class _PlaylistsPageState extends State<PlaylistsPage> {
  Playlists get _lists => widget.playlists;
  var _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      await _lists.load();
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _create() async {
    final name = await _askName(context, _lists);
    if (name != null && mounted) await _try(context, _lists.add(name));
  }

  Future<void> _rename(Playlist p) async {
    final name = await _askName(context, _lists, now: p.name);
    if (name != null && mounted) {
      await _try(context, _lists.rename(p.name, name));
    }
  }

  Future<void> _delete(Playlist p) async {
    final sure =
        p.sounds.isEmpty ||
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text('Delete ${p.name}?'),
                content: Text(
                  'It has ${_count(p).toLowerCase()}. Projects that use them '
                  'keep them. This cannot be undone.',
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
            ) ==
            true;
    if (sure && mounted) await _try(context, _lists.delete(p.name));
  }

  Future<void> _open(Playlist p) async {
    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PlaylistPage(
          playlists: _lists,
          name: p.name,
          onOpen: widget.onOpen,
        ),
      ),
    );
    if (added == true && mounted) Navigator.pop(context, true);
  }

  Widget _message(String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(color: SceneColors.muted),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Playlists'),
      actions: [
        IconButton(
          tooltip: 'New playlist',
          icon: const Icon(SceneIcons.add),
          onPressed: _failed ? null : _create,
        ),
      ],
    ),
    body: ListenableBuilder(
      listenable: _lists,
      builder: (context, _) => switch (_lists.all) {
        _ when _failed => _message('Your playlists could not be read'),
        null => const Center(child: CircularProgressIndicator()),
        [] => _message(
          'None yet. Search for a sound with YouTube sound in Media, and tap '
          'its bookmark to keep it here for every project.',
        ),
        final all => ListView(
          children: [
            for (final p in all)
              ListTile(
                leading: const Icon(SceneIcons.playlist),
                title: Text(p.name),
                subtitle: Text(_count(p)),
                onTap: () => _open(p),
                trailing: PopupMenuButton<VoidCallback>(
                  tooltip: 'Change ${p.name}',
                  icon: const Icon(SceneIcons.more),
                  onSelected: (run) => run(),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: () => _rename(p),
                      child: const Text('Rename'),
                    ),
                    PopupMenuItem(
                      value: () => _delete(p),
                      child: const Text('Delete'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      },
    ),
  );
}

/// The sounds of one playlist.
class PlaylistPage extends StatelessWidget {
  const PlaylistPage({
    super.key,
    required this.playlists,
    required this.name,
    this.onOpen,
  });
  final Playlists playlists;
  final String name;
  final OpenSound? onOpen;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(name)),
    body: ListenableBuilder(
      listenable: playlists,
      builder: (context, _) {
        final sounds = [
          for (final p in playlists.all ?? const <Playlist>[])
            if (p.isCalled(name)) ...p.sounds,
        ];
        if (sounds.isEmpty) {
          return const Center(
            child: Text('Empty', style: TextStyle(color: SceneColors.muted)),
          );
        }
        return ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            if (onOpen == null)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(
                  'To hear or use one, open a project and choose Media, '
                  'YouTube sound, Playlists.',
                  style: TextStyle(color: SceneColors.muted),
                ),
              ),
            for (final sound in sounds)
              FoundSoundTile(
                sound: sound,
                onTap: switch (onOpen) {
                  null => null,
                  final open => () async {
                    if (await open(context, sound) && context.mounted) {
                      Navigator.pop(context, true);
                    }
                  },
                },
                trailing: IconButton(
                  tooltip: 'Remove from $name',
                  icon: const Icon(SceneIcons.delete),
                  onPressed: () => _try(context, playlists.remove(name, sound)),
                ),
              ),
          ],
        );
      },
    ),
  );
}

/// A sound or video with its picture, title, maker and length.
class FoundSoundTile extends StatelessWidget {
  const FoundSoundTile({
    super.key,
    required this.sound,
    this.onTap,
    this.trailing,
  });
  final FoundSound sound;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 80,
        height: 45,
        child: switch (sound.picture) {
          null => const ColoredBox(color: SceneColors.track),
          final picture => Image.network(
            picture,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) =>
                const ColoredBox(color: SceneColors.track),
          ),
        },
      ),
    ),
    title: Text(sound.title, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      [?sound.author, clockTime(sound.duration)].join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: trailing,
    onTap: onTap,
  );
}
