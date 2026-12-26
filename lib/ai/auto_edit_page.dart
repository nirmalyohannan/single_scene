import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:scene_bridge/client.dart';
import 'package:scene_core/scene_core.dart';

import '../editor/editor_controller.dart';
import '../theme.dart';
import '../widgets/choice_row.dart';
import '../widgets/scene_icons.dart';
import 'ai_session.dart';
import 'ai_settings_page.dart';
import 'chat.dart';
import 'edit_instructions.dart';
import 'instructions_sheet.dart';
import 'pair_page.dart';

/// Talks to the AI about the open project.
class AutoEditPage extends StatefulWidget {
  const AutoEditPage({
    super.key,
    required this.session,
    required this.controller,
  });
  final AiSession session;
  final EditorController controller;

  @override
  State<AutoEditPage> createState() => _AutoEditPageState();
}

class _AutoEditPageState extends State<AutoEditPage> {
  final _input = TextEditingController();
  List<Chat>? _chats;
  Chat? _chat;
  var _useCopy = true;

  // What goes along with the next request.
  final _references = <MediaItem>[];
  final _instructions = <EditInstruction>[];
  var _mayRunInBackground = true;
  var _needsSpeech = false;
  late final AppLifecycleListener _lifecycle;

  AiSession get _s => widget.session;
  String get _projectId => widget.controller.project.id;

  @override
  void initState() {
    super.initState();
    _s.retryNow();
    unawaited(_load());
    // The answer to Android's question arrives when the app is shown again.
    _lifecycle = AppLifecycleListener(onResume: _checkPermissions);
    unawaited(_checkPermissions());
  }

  Future<void> _checkPermissions() async {
    final allowed = await _s.mayRunInBackground();
    final speech = await widget.controller.needsSpeechPermission();
    if (!mounted) return;
    setState(() {
      _mayRunInBackground = allowed;
      _needsSpeech = speech;
    });
  }

  @override
  void dispose() {
    _discard(_references);
    _lifecycle.dispose();
    _input.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final chats = await _s.chats.list(_projectId);
    // The running chat is newer in memory than on disk.
    final running = _s.busyProjectId == _projectId ? _s.runningChat : null;
    if (running != null) {
      chats
        ..removeWhere((c) => c.id == running.id)
        ..insert(0, running);
    }
    if (!mounted) return;
    setState(() {
      _chats = chats;
      _chat = chats.firstOrNull ?? _s.chats.create();
    });
  }

  void _show(Chat chat) => setState(() {
    _chat = chat;
    _discard(_references);
    _references.clear();
  });

  /// Deletes the files of references that were never sent.
  static void _discard(List<MediaItem> references) {
    for (final r in references) {
      unawaited(File(r.path).delete().then((_) {}, onError: (Object _) {}));
    }
  }

  Future<void> _delete(Chat chat) async {
    if (chat.id == _chat?.id) _references.clear();
    await _s.deleteChat(_projectId, chat);
    await _load();
  }

  void _send(String text) {
    final provider = _s.provider;
    if (provider == null || (text.isEmpty && _instructions.isEmpty)) return;
    final chat = _chat!;
    _s.send(
      widget.controller,
      chat,
      text,
      provider: provider.id,
      useCopy: _useCopy,
      instructions: [..._instructions],
      references: [..._references],
    );
    // For example if the copy could not be made.
    if (_s.busyChatId != chat.id) return;
    _input.clear();
    _instructions.clear();
    _references.clear();
    if (!_chats!.contains(chat)) _chats!.insert(0, chat);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_s, widget.controller]),
    builder: (context, _) {
      final chat = _chat;
      return Scaffold(
        appBar: AppBar(
          title: const Text('Auto Edit'),
          actions: [
            IconButton(
              tooltip: 'New chat',
              onPressed: () => _show(_s.chats.create()),
              icon: const Icon(SceneIcons.newChat),
            ),
            Builder(
              builder: (context) => IconButton(
                tooltip: 'Earlier chats',
                onPressed: () => Scaffold.of(context).openEndDrawer(),
                icon: const Icon(SceneIcons.history),
              ),
            ),
            IconButton(
              tooltip: 'Settings',
              onPressed: _openSettings,
              icon: const Icon(SceneIcons.settings),
            ),
          ],
        ),
        endDrawer: _history(context),
        body: !_s.paired
            ? Center(
                child: FilledButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => PairPage(session: _s),
                    ),
                  ),
                  child: const Text('Connect to your computer'),
                ),
              )
            : chat == null
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  if (!_mayRunInBackground)
                    _notice(
                      SceneIcons.battery,
                      'Your phone may pause the AI when the screen is off',
                      _s.askToRunInBackground,
                    ),
                  if (_needsSpeech)
                    _notice(
                      SceneIcons.hearing,
                      'To know what is said in your videos, the AI needs the '
                      'microphone permission. It never records',
                      widget.controller.askToReadSpeech,
                    ),
                  Expanded(child: _messages(chat)),
                  SafeArea(top: false, child: _composer(context, chat)),
                ],
              ),
      );
    },
  );

  Widget _notice(IconData icon, String text, Future<void> Function() ask) =>
      ListTile(
        leading: Icon(icon),
        title: Text(text, style: Theme.of(context).textTheme.bodyMedium),
        trailing: TextButton(
          onPressed: () async {
            await ask();
            await _checkPermissions();
          },
          child: const Text('Allow'),
        ),
      );

  Widget _messages(Chat chat) {
    if (chat.messages.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'Ask for an edit, such as “split at the playhead and speed up the '
            'second half”. With the plus button you can add photos and videos '
            'to show what you want, and ready-made instructions.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.all(12),
      itemCount: chat.messages.length,
      itemBuilder: (context, i) => _Message(
        message: chat.messages[chat.messages.length - 1 - i],
        running: _s.busyChatId == chat.id && i == 0,
        desktop: chat.provider == desktopProvider,
        controller: widget.controller,
        references: chat.references,
      ),
    );
  }

  Future<void> _addReferences() async {
    final chat = _chat!;
    final picked = await widget.controller.pickReferences(
      (file, name) => _s.chats.keepReference(_projectId, chat.id, file, name),
    );
    if (mounted && _chat == chat) {
      setState(() => _references.addAll(picked));
    } else {
      _discard(picked);
    }
  }

  Future<void> _addInstructions() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => InstructionsSheet(chosen: _instructions),
    );
    if (mounted) setState(() {});
  }

  void _openSettings() => unawaited(
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => AiSettingsPage(session: _s)),
    ),
  );

  String _aiName(AiTool tool) {
    final (:model, :effort) = _s.choiceFor(tool);
    return [
      tool.label,
      ?tool.models.where((m) => m.id == model).firstOrNull?.label,
      if (effort != null) effortLabel(effort),
    ].join(' · ');
  }

  Widget _composer(BuildContext context, Chat chat) {
    final runningHere = _s.busyChatId == chat.id;
    final tool = _s.provider;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Column(
        children: [
          if (!_s.connected)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(SceneIcons.notConnected),
              title: const Text('Your computer does not answer'),
              subtitle: const Text('Is scene_bridge running on it?'),
              onTap: _openSettings,
              trailing: TextButton(
                onPressed: _s.retryNow,
                child: const Text('Try again'),
              ),
            )
          else
            ChoiceRow([
              if (tool != null)
                ActionChip(
                  avatar: const Icon(SceneIcons.ai, size: 16),
                  label: Text(_aiName(tool)),
                  onPressed: _openSettings,
                ),
              FilterChip(
                label: const Text('Work on a copy'),
                selected: _useCopy,
                onSelected: (v) => setState(() => _useCopy = v),
              ),
            ]),
          if (_references.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: SizedBox(
                height: 64,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final r in _references)
                      _Reference(
                        item: r,
                        controller: widget.controller,
                        onRemove: () {
                          setState(() => _references.remove(r));
                          _discard([r]);
                        },
                      ),
                  ],
                ),
              ),
            ),
          if (_instructions.isNotEmpty)
            ChoiceRow([
              for (final i in _instructions)
                InputChip(
                  label: Text(i.title),
                  onDeleted: () => setState(() => _instructions.remove(i)),
                  deleteIcon: const Icon(SceneIcons.close, size: 14),
                ),
            ]),
          Row(
            children: [
              MenuAnchor(
                builder: (_, menu, _) => IconButton(
                  tooltip: 'Add to the request',
                  onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                  icon: const Icon(SceneIcons.add),
                ),
                menuChildren: [
                  MenuItemButton(
                    leadingIcon: const Icon(SceneIcons.media),
                    onPressed: () => unawaited(_addReferences()),
                    child: const Text('Photos or videos as reference'),
                  ),
                  MenuItemButton(
                    leadingIcon: const Icon(SceneIcons.instructions),
                    onPressed: () => unawaited(_addInstructions()),
                    child: const Text('Instructions'),
                  ),
                ],
              ),
              const SizedBox(width: 4),
              if (tool?.id == desktopProvider)
                Expanded(
                  child: runningHere
                      ? FilledButton.icon(
                          onPressed: _s.stop,
                          icon: const Icon(SceneIcons.stop),
                          label: const Text('Stop desktop apps'),
                        )
                      : FilledButton.icon(
                          onPressed: _s.busy || !_s.connected
                              ? null
                              : () => _send('Let desktop apps edit'),
                          icon: const Icon(SceneIcons.computer),
                          label: const Text('Let desktop apps edit'),
                        ),
                )
              else ...[
                Expanded(
                  child: TextField(
                    controller: _input,
                    minLines: 1,
                    maxLines: 5,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      hintText: 'Describe an edit',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (runningHere)
                  IconButton.filled(
                    style: onWhiteButton,
                    tooltip: 'Stop',
                    onPressed: _s.stop,
                    icon: const Icon(SceneIcons.stop),
                  )
                else
                  IconButton.filled(
                    style: onWhiteButton,
                    tooltip: 'Send',
                    onPressed: _s.busy || !_s.connected
                        ? null
                        : () => _send(_input.text.trim()),
                    icon: const Icon(SceneIcons.send),
                  ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _history(BuildContext context) => Drawer(
    child: SafeArea(
      child: ListView(
        children: [
          for (final chat in _chats ?? const <Chat>[])
            ListTile(
              title: Text(
                chat.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                MaterialLocalizations.of(context)
                    .formatMediumDate(chat.updated),
              ),
              selected: chat.id == _chat?.id,
              onTap: () {
                _show(chat);
                Navigator.pop(context);
              },
              trailing: IconButton(
                tooltip: 'Delete chat',
                onPressed: _s.busyChatId == chat.id
                    ? null
                    : () => _delete(chat),
                icon: const Icon(SceneIcons.delete),
              ),
            ),
        ],
      ),
    ),
  );
}

class _Message extends StatelessWidget {
  const _Message({
    required this.message,
    required this.running,
    required this.desktop,
    required this.controller,
    required this.references,
  });

  final ChatMessage message;
  final bool running;
  final bool desktop;

  /// All those of the chat.
  final List<MediaItem> references;
  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final m = message;
    final error =
        m.error ??
        (!m.done && !running ? 'The app closed during this request' : null);
    return Align(
      alignment: m.fromUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.85,
        ),
        decoration: BoxDecoration(
          color: m.fromUser
              ? colors.primaryContainer
              : colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (m.references.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Wrap(
                  runSpacing: 8,
                  children: [
                    for (final r in references)
                      if (m.references.contains(r.id))
                        _Reference(item: r, controller: controller),
                  ],
                ),
              ),
            if (m.instructions.isNotEmpty)
              Text(
                m.instructions.join(' · '),
                style: const TextStyle(color: SceneColors.muted),
              ),
            if (m.text.isNotEmpty) SelectableText(m.text.trim()),
            if (error != null)
              Text(error, style: TextStyle(color: colors.error)),
            if (running)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(switch ((desktop, m.edits)) {
                  (true, 0) =>
                    'Ready. Now ask the AI app on your computer to edit this '
                        'project',
                  (true, final n) => 'Open for desktop apps. Edits: $n',
                  (false, 0) => 'Working…',
                  (false, final n) => 'Working… $n edits',
                }, style: TextStyle(color: colors.outline)),
              )
            else if (m.edits > 0)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    m.edits == 1 ? '1 edit' : '${m.edits} edits',
                    style: TextStyle(color: colors.outline),
                  ),
                  if (controller.editor.lastGroup == m.turnId)
                    TextButton(
                      onPressed: controller.undo,
                      child: const Text('Undo'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// A small picture of a photo or video that shows the AI what is wanted.
class _Reference extends StatelessWidget {
  const _Reference({
    required this.item,
    required this.controller,
    this.onRemove,
  });
  final MediaItem item;
  final EditorController controller;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: SizedBox.square(
      dimension: 64,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: SceneColors.track),
            if (item.kind == MediaKind.image)
              Image.file(
                File(item.path),
                fit: BoxFit.cover,
                cacheHeight: 192,
                semanticLabel: item.name,
                errorBuilder: (_, _, _) => const SizedBox(),
              )
            else
              FutureBuilder(
                future: controller.thumbnail(item, 0),
                builder: (_, picture) => switch (picture.data) {
                  null => const SizedBox(),
                  final data => Image.memory(
                    data,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    semanticLabel: item.name,
                  ),
                },
              ),
            if (item.kind == MediaKind.video)
              const Align(
                alignment: Alignment.bottomLeft,
                child: Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(SceneIcons.play, size: 14),
                ),
              ),
            if (onRemove case final onRemove?)
              Align(
                alignment: Alignment.topRight,
                child: Semantics(
                  label: 'Remove ${item.name}',
                  button: true,
                  child: GestureDetector(
                    onTap: onRemove,
                    child: Container(
                      margin: const EdgeInsets.all(3),
                      padding: const EdgeInsets.all(5),
                      decoration: const BoxDecoration(
                        color: Colors.black54,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(SceneIcons.close, size: 12),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
