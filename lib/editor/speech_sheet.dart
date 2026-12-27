import 'dart:async';

import 'package:flutter/material.dart';

import 'editor_controller.dart';

/// Turns the timeline's speech into captions with the phone's own model.
class SpeechSheet extends StatefulWidget {
  const SpeechSheet({super.key, required this.controller});
  final EditorController controller;

  @override
  State<SpeechSheet> createState() => _SpeechSheetState();
}

class _SpeechSheetState extends State<SpeechSheet> {
  late String _language;
  var _running = false;
  var _highlight = false;

  @override
  void initState() {
    super.initState();
    final languages = widget.controller.speechLanguages;
    final phone = WidgetsBinding.instance.platformDispatcher.locale;
    _language =
        languages.where((l) => l == phone.toLanguageTag()).firstOrNull ??
        languages
            .where((l) => l.split('-').first == phone.languageCode)
            .firstOrNull ??
        languages.first;
  }

  @override
  void dispose() {
    if (_running) unawaited(widget.controller.cancelSpeech());
    super.dispose();
  }

  Future<void> _start() async {
    setState(() => _running = true);
    await widget.controller.captionSpeech(
      _language,
      highlightWords: _highlight,
    );
    _running = false;
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Captions from speech',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          const Text('The sound stays on this phone.'),
          const SizedBox(height: 16),
          DropdownButton<String>(
            isExpanded: true,
            value: _language,
            items: [
              for (final language in widget.controller.speechLanguages)
                DropdownMenuItem(value: language, child: Text(language)),
            ],
            onChanged: _running ? null : (v) => setState(() => _language = v!),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Light up each word as it is said'),
            value: _highlight,
            onChanged: _running ? null : (v) => setState(() => _highlight = v),
          ),
          const SizedBox(height: 16),
          if (_running) ...[
            StreamBuilder(
              stream: widget.controller.speechProgress,
              builder: (_, snapshot) =>
                  LinearProgressIndicator(value: snapshot.data),
            ),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
          ] else
            FilledButton(
              onPressed: _start,
              child: const Text('Create captions'),
            ),
        ],
      ),
    ),
  );
}
