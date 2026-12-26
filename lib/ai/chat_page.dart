import 'dart:async';

import 'package:flutter/material.dart';
import 'package:scene_bridge/client.dart';

import '../editor/editor_controller.dart';
import 'ai_session.dart';
import 'chat.dart';
import 'pair_page.dart';

/// Talks to the AI about the open project.
class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.session, required this.controller});
  final AiSession session;
  final EditorController controller;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  List<Chat>? _chats;
  Chat? _chat;
  var _useCopy = true;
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

  void _newChat() {
    setState(() => _chat = _s.chats.create());
  }

  Future<void> _delete(Chat chat) async {
    await _s.chats.delete(_projectId, chat.id);
    await _load();
  }

  String? get _provider {
    final wanted = _chat?.provider;
    if (_s.providers.containsKey(wanted)) return wanted;
    return _s.providers.keys.firstOrNull;
  }

  void _send(String text) {
    final provider = _provider;
    if (text.isEmpty || provider == null) return;
    final chat = _chat!;
    _s.send(
      widget.controller,
      chat,
      text,
      provider: provider,
      useCopy: _useCopy,
    );
    _input.clear();
    if (!_chats!.contains(chat)) _chats!.insert(0, chat);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_s, widget.controller]),
    builder: (context, _) {
      final chat = _chat;
      return Scaffold(
        appBar: AppBar(
          title: const Text('AI chat'),
          actions: [
            IconButton(
              tooltip: 'New chat',
              onPressed: _newChat,
              icon: const Icon(Icons.add_comment_outlined),
            ),
            Builder(
              builder: (context) => IconButton(
                tooltip: 'Chat history',
                onPressed: () => Scaffold.of(context).openEndDrawer(),
                icon: const Icon(Icons.history),
              ),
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
                      Icons.battery_alert_outlined,
                      'Your phone may pause the AI when the screen is off',
                      _s.askToRunInBackground,
                    ),
                  if (_needsSpeech)
                    _notice(
                      Icons.hearing_outlined,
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
            'second half”.',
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
      ),
    );
  }

  Widget _composer(BuildContext context, Chat chat) {
    final runningHere = _s.busyChatId == chat.id;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Column(
        children: [
          Row(
            children: [
              if (_s.providers.isNotEmpty)
                DropdownButton<String>(
                  value: _provider,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final MapEntry(:key, :value) in _s.providers.entries)
                      DropdownMenuItem(value: key, child: Text(value)),
                  ],
                  onChanged: _s.busy
                      ? null
                      : (id) => setState(() {
                          if (chat.provider != id) chat.sessionId = null;
                          chat.provider = id;
                        }),
                ),
              const Spacer(),
              if (!_s.connected)
                TextButton.icon(
                  onPressed: _s.retryNow,
                  icon: const Icon(Icons.cloud_off_outlined),
                  label: const Text('Computer not reached. Retry'),
                ),
            ],
          ),
          if (_s.connected)
            Align(
              alignment: Alignment.centerLeft,
              child: FilterChip(
                label: const Text('Work on a copy'),
                selected: _useCopy,
                onSelected: (v) => setState(() => _useCopy = v),
              ),
            ),
          if (_provider == desktopProvider)
            SizedBox(
              width: double.infinity,
              child: runningHere
                  ? FilledButton.icon(
                      onPressed: _s.stop,
                      icon: const Icon(Icons.stop),
                      label: const Text('Stop desktop apps'),
                    )
                  : FilledButton.icon(
                      onPressed: _s.busy || !_s.connected
                          ? null
                          : () => _send('Let desktop apps edit'),
                      icon: const Icon(Icons.desktop_mac_outlined),
                      label: const Text('Let desktop apps edit'),
                    ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    minLines: 1,
                    maxLines: 5,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      hintText: 'Describe an edit',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (runningHere)
                  IconButton.filled(
                    tooltip: 'Stop',
                    onPressed: _s.stop,
                    icon: const Icon(Icons.stop),
                  )
                else
                  IconButton.filled(
                    tooltip: 'Send',
                    onPressed: _s.busy || !_s.connected
                        ? null
                        : () => _send(_input.text.trim()),
                    icon: const Icon(Icons.arrow_upward),
                  ),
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
                setState(() => _chat = chat);
                Navigator.pop(context);
              },
              trailing: IconButton(
                tooltip: 'Delete chat',
                onPressed: _s.busyChatId == chat.id
                    ? null
                    : () => _delete(chat),
                icon: const Icon(Icons.delete_outline),
              ),
            ),
          if (_s.paired) ...[
            const Divider(),
            ListTile(
              leading: const Icon(Icons.link_off),
              title: const Text('Disconnect this computer'),
              onTap: () {
                Navigator.pop(context);
                unawaited(_s.unpair());
              },
            ),
          ],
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
  });

  final ChatMessage message;
  final bool running;
  final bool desktop;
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
