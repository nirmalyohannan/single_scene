import 'dart:async';

import 'package:flutter/material.dart';
import 'package:scene_bridge/client.dart';

import '../theme.dart';
import '../widgets/choice_row.dart';
import '../widgets/scene_icons.dart';
import 'ai_session.dart';
import 'pair_page.dart';

/// Which computer and which AI do the work.
class AiSettingsPage extends StatelessWidget {
  const AiSettingsPage({super.key, required this.session});
  final AiSession session;

  void _pair(BuildContext context) => unawaited(
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => PairPage(session: session)),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Auto Edit settings')),
    body: ListenableBuilder(
      listenable: session,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _title(context, 'Computer'),
          ..._computer(context),
          if (session.providers.isNotEmpty) ...[
            _title(context, 'AI'),
            ChoiceRow([
              for (final t in session.providers.values)
                ChoiceChip(
                  label: Text(t.label),
                  showCheckmark: false,
                  selected: t.id == session.provider?.id,
                  onSelected: session.busy || t.problem != null
                      ? null
                      : (_) => session.chooseProvider(t.id),
                ),
            ]),
            for (final t in session.providers.values)
              if (t.problem case final problem?) _note('$problem.'),
            _note(
              session.busy
                  ? 'You can change this when the AI has finished.'
                  : 'You can change AI and model at any time, also within a '
                        'chat. The next one is told what was said before.',
            ),
            if (session.provider case final tool? when tool.problem == null)
              ..._choices(context, tool),
          ],
        ],
      ),
    ),
  );

  Widget _title(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(text, style: const TextStyle(color: SceneColors.muted)),
  );

  List<Widget> _computer(BuildContext context) {
    final pairing = session.pairing;
    if (pairing == null) {
      return [
        _note(
          'The AI runs on your computer, through the small program '
          'scene_bridge.',
        ),
        FilledButton(
          onPressed: () => _pair(context),
          child: const Text('Connect to your computer'),
        ),
      ];
    }
    final name = session.computer.isEmpty
        ? pairing.hosts.first
        : session.computer;
    return [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          session.connected ? SceneIcons.computer : SceneIcons.notConnected,
        ),
        title: Text(name),
        subtitle: Text(session.connected ? 'Connected' : 'Not reached'),
        trailing: session.connected
            ? null
            : TextButton(
                onPressed: session.retryNow,
                child: const Text('Try again'),
              ),
      ),
      if (!session.connected)
        _note(
          'Check that scene_bridge is running on this computer, that the '
          'computer is awake, and that both are on the same Wi-Fi or '
          'Tailscale. The app also keeps trying by itself.',
        ),
      Wrap(
        spacing: 8,
        children: [
          OutlinedButton(
            onPressed: session.busy ? null : () => _pair(context),
            child: const Text('Connect to another computer'),
          ),
          TextButton(
            onPressed: session.busy ? null : session.unpair,
            child: const Text('Disconnect'),
          ),
        ],
      ),
    ];
  }

  List<Widget> _choices(BuildContext context, AiTool tool) {
    if (tool.id == desktopProvider) {
      return [
        _note(
          'You ask in an AI app on the computer, such as Claude Desktop. Choose '
          'the model there.',
        ),
      ];
    }
    if (!tool.ready) return [_note('Asking for its models…')];
    if (tool.models.isEmpty) return const [];
    final (:model, :effort) = session.choiceFor(tool);
    final efforts =
        tool.models.where((m) => m.id == model).firstOrNull?.efforts ??
        tool.commonEfforts;
    Widget chip(String label, AiChoice choice) => ChoiceChip(
      label: Text(label),
      showCheckmark: false,
      selected: choice == (model: model, effort: effort),
      onSelected: (_) => session.choose(tool.id, choice),
    );
    return [
      _title(context, 'Model'),
      Wrap(
        spacing: 8,
        children: [
          chip('Automatic', (model: null, effort: effort)),
          for (final m in tool.models)
            chip(m.label, (model: m.id, effort: effort)),
        ],
      ),
      _note('Automatic is what ${tool.label} uses on the computer.'),
      if (efforts.isNotEmpty) ...[
        _title(context, 'Effort'),
        Wrap(
          spacing: 8,
          children: [
            chip('Automatic', (model: model, effort: null)),
            for (final e in efforts)
              chip(effortLabel(e), (model: model, effort: e)),
          ],
        ),
        _note(
          'More effort can give better edits. It takes longer and uses more of '
          'your plan.',
        ),
      ],
    ];
  }
}
