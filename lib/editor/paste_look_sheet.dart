import 'package:flutter/material.dart' hide Clip;
import 'package:scene_core/scene_core.dart';

import 'editor_controller.dart';

/// Chooses which adjustments of the copied clip the selected ones take over.
class PasteLookSheet extends StatefulWidget {
  const PasteLookSheet({
    super.key,
    required this.controller,
    required this.from,
  });
  final EditorController controller;

  /// The clip that was copied.
  final Clip from;

  @override
  State<PasteLookSheet> createState() => _PasteLookSheetState();
}

class _PasteLookSheetState extends State<PasteLookSheet> {
  late final _all = [
    for (final part in LookPart.values)
      if (part.isIn(widget.from)) part,
  ];
  late final _chosen = {..._all};

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ListTile(
          title: Text('Paste adjustments'),
          subtitle: Text('They replace what the clip has of the same kind'),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final part in _all)
                CheckboxListTile(
                  dense: true,
                  title: Text(part.title),
                  value: _chosen.contains(part),
                  onChanged: (on) => setState(
                    () => on! ? _chosen.add(part) : _chosen.remove(part),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: FilledButton(
            onPressed: _chosen.isEmpty
                ? null
                : () {
                    Navigator.pop(context);
                    widget.controller.pasteLook(_chosen);
                  },
            child: const Text('Paste'),
          ),
        ),
      ],
    ),
  );
}
