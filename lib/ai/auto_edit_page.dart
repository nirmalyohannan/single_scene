import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:scene_bridge/client.dart';

import '../editor/editor_controller.dart';
import '../theme.dart';
import '../widgets/choice_row.dart';
import '../widgets/scene_icons.dart';
import 'ai_session.dart';
import 'ai_settings_page.dart';
import 'api_key_page.dart';
import 'attachment.dart';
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
  final _attachments = <Attachment>[];
  var _adding = false;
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
    unawaited(_open());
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
    _discard(_attachments);
    _lifecycle.dispose();
    _input.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      if (_s.busyProjectId != _projectId) await _s.chats.tidy(_projectId);
    } on FileSystemException {
      // Tried again next time.
    }
    await _load();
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
      // Stay in the open chat, unless it was deleted.
      final open = _chat;
      if (open == null || (open.messages.isNotEmpty && !_isIn(chats, open))) {
        _chat = chats.firstOrNull ?? _s.chats.create();
      } else {
        _chat = chats.where((c) => c.id == open.id).firstOrNull ?? open;
      }
    });
  }

  static bool _isIn(List<Chat> chats, Chat chat) =>
      chats.any((c) => c.id == chat.id);

  void _show(Chat chat) {
    if (chat.id == _chat?.id) return;
    setState(() {
      _chat = chat;
      _discard(_attachments);
      _attachments.clear();
    });
  }

  /// Deletes files that were never sent.
  static void _discard(List<Attachment> attachments) {
    for (final a in attachments) {
      unawaited(File(a.path).delete().then((_) {}, onError: (Object _) {}));
    }
  }

  Future<void> _delete(Chat chat) async {
    if (chat.id == _chat?.id) _attachments.clear();
    await _s.deleteChat(_projectId, chat);
    await _load();
  }

  void _send(String text) {
    if (_adding ||
        (text.isEmpty && _instructions.isEmpty && _attachments.isEmpty)) {
      return;
    }
    final chat = _chat!;
    _s.send(
      widget.controller,
      chat,
      text,
      useCopy: _useCopy,
      instructions: [..._instructions],
      attachments: [..._attachments],
    );
    // For example if the copy could not be made.
    if (_s.busyChatId != chat.id) return;
    _input.clear();
    _instructions.clear();
    _attachments.clear();
    if (!_isIn(_chats!, chat)) _chats!.insert(0, chat);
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
        body: chat == null
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  if (_s.isSetUp && !_mayRunInBackground)
                    _notice(
                      SceneIcons.battery,
                      'Your phone may pause the AI when the screen is off',
                      _s.askToRunInBackground,
                    ),
                  if (_s.isSetUp && _needsSpeech)
                    _notice(
                      SceneIcons.hearing,
                      'To know what is said in your videos, the AI needs the '
                      'microphone permission. It never records',
                      widget.controller.askToReadSpeech,
                    ),
                  Expanded(child: _messages(chat)),
                  SafeArea(
                    top: false,
                    child: _s.isSetUp
                        ? _composer(context, chat)
                        : _connect(context),
                  ),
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

  /// Without an AI, chats can still be read.
  Widget _connect(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FilledButton(
          onPressed: () => _goTo(PairPage(session: _s)),
          child: const Text('Connect to your computer'),
        ),
        TextButton(
          onPressed: () => _goTo(ApiKeyPage(session: _s)),
          child: const Text('Or use an API key'),
        ),
      ],
    ),
  );

  Widget _messages(Chat chat) {
    if (chat.messages.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'Ask for an edit, such as “split at the playhead and speed up the '
            'second half”. With the plus button you can add files and '
            'ready-made instructions.',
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
        desktop: _s.runsOnDesktop,
        controller: widget.controller,
        attachments: chat.attachments,
      ),
    );
  }

  Future<void> _addFiles() async {
    final chat = _chat!;
    setState(() => _adding = true);
    final picked = await widget.controller.pickAttachments(
      (file, name) => _s.chats.keepAttachment(_projectId, chat.id, file, name),
    );
    if (!mounted) return _discard(picked);
    setState(() {
      _adding = false;
      if (_chat?.id == chat.id) {
        _attachments.addAll(picked);
      } else {
        _discard(picked);
      }
    });
  }

  Future<void> _addInstructions() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => InstructionsSheet(chosen: _instructions),
    );
    if (mounted) setState(() {});
  }

  void _goTo(Widget page) => unawaited(
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page)),
  );

  void _openSettings() => _goTo(AiSettingsPage(session: _s));

  Widget _composer(BuildContext context, Chat chat) {
    final runningHere = _s.busyChatId == chat.id;
    final tool = _s.provider;
    final elsewhere = _s.busy && !runningHere;
    final muted = Theme.of(context).textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Column(
        children: [
          if (!_s.reachable)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(SceneIcons.notConnected),
              title: const Text('Your computer does not answer'),
              subtitle: const Text('Is Single Scene open on it?'),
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
                  label: Text(_s.describe(tool)),
                  onPressed: _openSettings,
                ),
              FilterChip(
                label: const Text('Work on a copy'),
                selected: _useCopy,
                onSelected: (v) => setState(() => _useCopy = v),
              ),
            ]),
          if (_s.reachable)
            if (tool == null || tool.problem != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(SceneIcons.info),
                title: Text(
                  tool?.problem ?? 'No AI is ready on your computer',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                trailing: TextButton(
                  onPressed: _openSettings,
                  child: const Text('Settings'),
                ),
              )
            else if (elsewhere)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  _s.busyProjectId == _projectId
                      ? 'The AI is still working in another chat'
                      : 'The AI is still working in another project',
                  style: muted,
                ),
              ),
          if (_adding) const LinearProgressIndicator(),
          if (_attachments.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: SizedBox(
                height: 64,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final a in _attachments)
                      _File(
                        file: a,
                        controller: widget.controller,
                        onRemove: () {
                          setState(() => _attachments.remove(a));
                          _discard([a]);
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
                    leadingIcon: const Icon(SceneIcons.attach),
                    onPressed: _adding ? null : () => unawaited(_addFiles()),
                    child: const Text('Add files'),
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
                          onPressed: _s.canSend && !_adding
                              ? () => _send('Let desktop apps edit')
                              : null,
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
                    onPressed: _s.canSend && !_adding
                        ? () => _send(_input.text.trim())
                        : null,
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

String _cost(double dollars) => dollars < 0.01
    ? 'under \$0.01'
    : 'about \$${dollars.toStringAsFixed(2)}';

class _Message extends StatelessWidget {
  const _Message({
    required this.message,
    required this.running,
    required this.desktop,
    required this.controller,
    required this.attachments,
  });

  final ChatMessage message;
  final bool running;
  final bool desktop;

  /// All those of the chat.
  final List<Attachment> attachments;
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
            if (m.attachments.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Wrap(
                  runSpacing: 8,
                  children: [
                    for (final a in attachments)
                      if (m.attachments.contains(a.id))
                        _File(file: a, controller: controller),
                  ],
                ),
              ),
            if (m.instructions.isNotEmpty)
              Text(
                m.instructions.join(' · '),
                style: const TextStyle(color: SceneColors.muted),
              ),
            if (m.ai case final ai?)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  [ai, if (m.dollars case final d?) _cost(d)].join(' · '),
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: SceneColors.muted),
                ),
              ),
            if (m.text.isNotEmpty)
              SelectableText(
                // AI tools like to mark bold words, which is not shown here.
                (m.fromUser ? m.text : m.text.replaceAll('**', '')).trim(),
              ),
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

/// A file in the chat: a small picture, or its name.
class _File extends StatelessWidget {
  const _File({required this.file, required this.controller, this.onRemove});
  final Attachment file;
  final EditorController controller;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: SizedBox(
      height: 64,
      width: _hasPicture ? 64 : 168,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: SceneColors.track),
            if (!_hasPicture)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  12,
                  8,
                  onRemove == null ? 12 : 28,
                  8,
                ),
                child: Row(
                  children: [
                    Icon(
                      file.kind == AttachmentKind.sound
                          ? SceneIcons.music
                          : SceneIcons.file,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        file.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              )
            else if (file.kind == AttachmentKind.photo)
              Image.file(
                File(file.path),
                fit: BoxFit.cover,
                cacheHeight: 192,
                semanticLabel: file.name,
                errorBuilder: (_, _, _) => const SizedBox(),
              )
            else
              FutureBuilder(
                future: controller.thumbnail(file.media!, 0),
                builder: (_, picture) => switch (picture.data) {
                  null => const SizedBox(),
                  final data => Image.memory(
                    data,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    semanticLabel: file.name,
                  ),
                },
              ),
            if (file.kind == AttachmentKind.video)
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
                  label: 'Remove ${file.name}',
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

  bool get _hasPicture =>
      file.kind == AttachmentKind.photo || file.kind == AttachmentKind.video;
}
