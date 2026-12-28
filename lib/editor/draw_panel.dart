import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../widgets/choice_row.dart';
import '../widgets/scene_icons.dart';
import '../widgets/setting_slider.dart';
import 'editor_controller.dart';

String toolName(DrawTool tool) => switch (tool) {
  DrawTool.pen => 'Pen',
  DrawTool.marker => 'Marker',
  DrawTool.line => 'Line',
  DrawTool.arrow => 'Arrow',
  DrawTool.check => 'Tick',
  DrawTool.rectangle => 'Box',
  DrawTool.ellipse => 'Circle',
  DrawTool.star => 'Star',
  DrawTool.heart => 'Heart',
  DrawTool.bubble => 'Bubble',
};

/// The tools for drawing on the picture, shown in place of the timeline.
class DrawPanel extends StatelessWidget {
  const DrawPanel({super.key, required this.controller});
  final EditorController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([controller, controller.sketch]),
    builder: (context, _) {
      final c = controller;
      final any = c.sketch.value?.isNotEmpty ?? false;
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 16),
        children: [
          Row(
            children: [
              TextButton(
                onPressed: () => c.stopDrawing(kept: false),
                child: const Text('Cancel'),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Remove last stroke',
                onPressed: any ? c.undoStroke : null,
                icon: const Icon(SceneIcons.eraseLast),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: any ? () => c.stopDrawing(kept: true) : null,
                child: const Text('Done'),
              ),
            ],
          ),
          ChoiceRow([
            for (final tool in DrawTool.values)
              ChoiceChip(
                showCheckmark: false,
                label: Text(toolName(tool)),
                selected: c.drawTool == tool,
                onSelected: (_) => c.setDrawing(tool: tool),
              ),
          ]),
          ChoiceRow(label: 'Colour', [
            for (final color in swatchColors)
              ColorDot(
                label: 'Colour $color',
                color: color,
                selected: c.drawColor == color,
                onTap: () => c.setDrawing(color: color),
              ),
          ]),
          SettingSlider(
            label: 'Thickness',
            value: c.drawWidth,
            min: 0.002,
            max: 0.05,
            normal: EditorController.usualDrawWidth,
            format: (v) => '${(v * 1000).round()}',
            onChanged: (v) => c.setDrawing(width: v),
          ),
          if (c.drawTool.isArea)
            Align(
              alignment: Alignment.centerLeft,
              child: FilterChip(
                label: const Text('Filled'),
                selected: c.drawFilled,
                onSelected: (v) => c.setDrawing(fill: v),
              ),
            ),
        ],
      );
    },
  );
}
