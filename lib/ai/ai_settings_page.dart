import 'dart:async';

import 'package:flutter/material.dart';
import 'package:scene_bridge/client.dart';

import '../theme.dart';
import '../widgets/choice_row.dart';
import '../widgets/scene_icons.dart';
import 'ai_session.dart';
import 'api_key_page.dart';
import 'claude_api.dart';
import 'pair_page.dart';

/// Which computer or key and which AI do the work.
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
          _awayFromHome(),
          _title(context, 'API key'),
          ..._key(context),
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

  /// The computer can be reached from anywhere, which nobody would guess.
  Widget _awayFromHome() {
    final linked = session.pairing?.hosts.any(isTailscale) ?? false;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      shape: const Border(),
      leading: const Icon(SceneIcons.internet),
      title: const Text('Use it away from home'),
      subtitle: Text(
        linked
            ? 'Ready: your computer also has a Tailscale address'
            : 'On mobile data or another Wi-Fi, with Tailscale',
      ),
      children: [
        if (linked)
          _note(
            'Keep Tailscale switched on on this phone and on your Mac. The app '
            'then finds your Mac on any network. The Mac must be awake, with '
            'Single Scene open.',
          )
        else ...[
          _note(
            'Tailscale is a separate app that joins your own devices in a '
            'private network. It is free for personal use.',
          ),
          for (final (i, step) in const [
            'Install Tailscale on your Mac and on this phone, from '
                'tailscale.com and the Play Store.',
            'Sign in with the same account on both, and switch it on.',
            'Open Single Scene on your Mac, choose "Phones", and scan the code '
                'again. It now has the address that works everywhere.',
          ].indexed)
            _note('${i + 1}. $step'),
        ],
      ],
    );
  }

  List<Widget> _computer(BuildContext context) {
    final pairing = session.pairing;
    if (pairing == null) {
      return [
        _note('The AI runs on your Mac, through the Single Scene app there.'),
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
          'Check that Single Scene is open on your Mac, that the '
          'Mac is awake, and that both are on the same Wi-Fi. On another '
          'network, see "Use it away from home". The app also keeps trying '
          'by itself.',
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

  List<Widget> _key(BuildContext context) {
    void enter() => unawaited(
      Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => ApiKeyPage(session: session)),
      ),
    );
    if (!session.hasKey) {
      return [
        _note(
          'Claude can also work without your computer, with an API key from '
          'Anthropic. Each request is billed to that account.',
        ),
        OutlinedButton(onPressed: enter, child: const Text('Use an API key')),
      ];
    }
    return [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(SceneIcons.key),
        title: const Text('Anthropic'),
        subtitle: Text('Key ending in ${session.keyEnd}'),
      ),
      Wrap(
        spacing: 8,
        children: [
          OutlinedButton(
            onPressed: session.busy ? null : enter,
            child: const Text('Use another key'),
          ),
          TextButton(
            onPressed: session.busy ? null : session.removeKey,
            child: const Text('Remove'),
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
    final isKey = tool.id == apiProvider;
    if (!tool.ready) {
      return [
        _note('Asking for its models…'),
        if (isKey)
          TextButton(
            onPressed: session.retryNow,
            child: const Text('Try again'),
          ),
      ];
    }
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
      _note(
        isKey
            ? 'Automatic is ${session.standardModelLabel}. Larger models cost '
                  'more.'
            : 'Automatic is what ${tool.label} uses on the computer.',
      ),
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
          'More effort can give better edits. It takes longer and '
          '${isKey ? 'costs more. Automatic is medium.' : 'uses more of your plan.'}',
        ),
      ],
    ];
  }
}
