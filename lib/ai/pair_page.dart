import 'package:flutter/material.dart';

import 'ai_session.dart';

/// Connects the app to the bridge on a computer.
class PairPage extends StatefulWidget {
  const PairPage({super.key, required this.session, this.code = ''});
  final AiSession session;
  final String code;

  @override
  State<PairPage> createState() => _PairPageState();
}

class _PairPageState extends State<PairPage> {
  late final _code = TextEditingController(text: widget.code);
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _pair() async {
    try {
      await widget.session.pair(_code.text);
      if (mounted) Navigator.pop(context);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Connect to your computer')),
    body: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Text(
          'Open Single Scene on the Mac that you want to use, and choose '
          '"Phones" there. Scan the code with your camera app, or paste it '
          'here. A computer that '
          'was connected before is replaced.',
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _code,
          minLines: 1,
          maxLines: 4,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: 'Pairing code',
            hintText: 'singlescene://pair…',
            errorText: _error,
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'What you type, file names and the layout of your timelines go to '
          'the AI you choose on that computer. So that it can see what it '
          'edits, it also gets small pictures of your footage and the words '
          'said in it. The videos themselves stay on this phone.',
        ),
        const SizedBox(height: 24),
        FilledButton(onPressed: _pair, child: const Text('Allow and connect')),
      ],
    ),
  );
}
