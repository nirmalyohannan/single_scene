import 'package:flutter/material.dart';

import '../grading/scopes.dart';
import '../widgets/scene_icons.dart';
import 'editor_controller.dart';

/// Chooses the scope over the preview. It measures the finished picture, so no
/// clip has to be selected.
Future<void> showScopes(
  BuildContext context,
  EditorController c,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (sheet) {
    void choose(Scope? scope) {
      c.scope.value = scope;
      Navigator.pop(sheet);
    }

    Widget option(Scope? scope, String title, String use) => ListTile(
      selected: c.scope.value == scope,
      title: Text(title),
      subtitle: Text(use),
      trailing: c.scope.value == scope ? const Icon(SceneIcons.check) : null,
      onTap: () => choose(scope),
    );
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('Scopes'),
              subtitle: Text(
                'They measure the whole picture as it is shown now.',
              ),
            ),
            option(null, 'None', 'Only the picture'),
            for (final s in Scope.values)
              option(s, s.label, switch (s) {
                Scope.histogram => 'How much is dark and how much is bright',
                Scope.waveform => 'Brightness from left to right',
                Scope.parade => 'Red, green and blue next to each other',
                Scope.vectorscope => 'Which colours, and how strong',
              }),
          ],
        ),
      ),
    );
  },
);
