import 'package:flutter/material.dart';

import '../theme.dart';
import 'ai_session.dart';
import 'claude_api.dart';

/// Lets Claude work without a computer, with an API key of the user.
class ApiKeyPage extends StatefulWidget {
  const ApiKeyPage({super.key, required this.session});
  final AiSession session;

  @override
  State<ApiKeyPage> createState() => _ApiKeyPageState();
}

class _ApiKeyPageState extends State<ApiKeyPage> {
  final _key = TextEditingController();
  String? _error;
  var _checking = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      await widget.session.useKey(_key.text);
      if (mounted) Navigator.pop(context);
    } on ApiProblem catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Use an API key')),
    body: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Text(
          'With a key from Anthropic, Claude edits without your computer, '
          'wherever this phone is online. You can create one in the Claude '
          'Console, at platform.claude.com.',
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _key,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.visiblePassword,
          onChanged: (_) => setState(() => _error = null),
          decoration: InputDecoration(
            labelText: 'API key',
            errorText: _error,
            errorMaxLines: 3,
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Anthropic bills each request to the account of the key. This is '
          'separate from a Claude subscription. Each answer shows about what '
          'it cost. You can set a spending limit in the Console.',
        ),
        const SizedBox(height: 12),
        const Text(
          'What you type, file names and the layout of your timelines go to '
          'Anthropic. So that Claude can see what it edits, it also gets small '
          'pictures of your footage and the words said in it. The videos '
          'themselves stay on this phone.',
        ),
        const SizedBox(height: 12),
        const Text(
          'The key is kept encrypted on this phone. It is not part of backups.',
          style: TextStyle(color: SceneColors.muted),
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _checking || _key.text.trim().isEmpty ? null : _save,
          child: Text(_checking ? 'Checking the key…' : 'Allow and use it'),
        ),
      ],
    ),
  );
}
