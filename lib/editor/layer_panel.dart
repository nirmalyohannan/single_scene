import 'package:flutter/material.dart';

import '../widgets/panel_tabs.dart';
import '../widgets/scene_icons.dart';
import 'editor_controller.dart';
import 'sticker_grid.dart';

/// What can lie on top of the footage.
enum LayerTool {
  text('Text', SceneIcons.text),
  stickers('Stickers', SceneIcons.stickers),
  draw('Draw', SceneIcons.draw),
  colour('Colour layer', SceneIcons.adjustmentLayer);

  const LayerTool(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Adds something on top of the footage.
class LayerPanel extends StatelessWidget {
  const LayerPanel({
    super.key,
    required this.controller,
    required this.tool,
    required this.onTool,
    required this.onText,
    required this.onDraw,
    required this.onColour,
  });
  final EditorController controller;
  final LayerTool tool;
  final ValueChanged<LayerTool> onTool;
  final VoidCallback onText;
  final VoidCallback onDraw;
  final VoidCallback onColour;

  Widget _start(String about, String label, VoidCallback onStart) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
    children: [
      Text(about),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton(onPressed: onStart, child: Text(label)),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Column(
    children: [
      PanelTabs(
        tabs: {for (final t in LayerTool.values) t: (t.icon, t.label)},
        chosen: tool,
        onChosen: onTool,
      ),
      Expanded(
        child: switch (tool) {
          LayerTool.text => _start(
            'Words on the picture, from where the playhead is. You choose '
                'their font, colours and movement next.',
            'Write text',
            onText,
          ),
          LayerTool.stickers => StickerGrid(controller: controller),
          LayerTool.draw => _start(
            'Draw on the picture with a finger: free lines, arrows and '
                'shapes.',
            'Start drawing',
            onDraw,
          ),
          LayerTool.colour => _start(
            'Changes the light and colours of everything below it, for as '
                'long as it lasts.',
            'Add a colour layer',
            onColour,
          ),
        },
      ),
    ],
  );
}
