import 'dart:async';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart' show ToolHost;

import '../widgets/scene_icons.dart';
import 'editor_controller.dart';

/// Made by tool/make_sounds.py. The keys are file names, and also in
/// [ToolHost.soundEffects].
const soundEffects = {
  'whoosh': 'Whoosh',
  'swish': 'Swish',
  'pop': 'Pop',
  'click': 'Click',
  'ding': 'Ding',
  'success': 'Success',
  'wrong': 'Wrong',
  'boom': 'Boom',
  'riser': 'Riser',
  'shutter': 'Camera',
  'typing': 'Typing',
  'heartbeat': 'Heartbeat',
};

/// The sound effects that come with the app.
class SoundsSheet extends StatefulWidget {
  const SoundsSheet({super.key, required this.controller});
  final EditorController controller;

  @override
  State<SoundsSheet> createState() => _SoundsSheetState();
}

class _SoundsSheetState extends State<SoundsSheet> {
  @override
  void dispose() {
    unawaited(widget.controller.stopListening());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'Sound effects',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              for (final MapEntry(key: file, value: name)
                  in soundEffects.entries)
                ListTile(
                  leading: const Icon(SceneIcons.playCircle),
                  title: Text(name),
                  onTap: () => widget.controller.listenToEffect(file),
                  trailing: IconButton(
                    tooltip: 'Add $name',
                    icon: const Icon(SceneIcons.add),
                    onPressed: () {
                      unawaited(widget.controller.addEffect(file, name));
                      Navigator.pop(context);
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}
