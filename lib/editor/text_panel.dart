import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../widgets/choice_row.dart';
import '../widgets/name_dialog.dart';
import '../widgets/scene_icons.dart';
import '../widgets/setting_slider.dart';
import 'editor_controller.dart';

/// Words and style of the selected text, shown below the preview.
class TextPanel extends StatefulWidget {
  const TextPanel({super.key, required this.controller});
  final EditorController controller;

  @override
  State<TextPanel> createState() => _TextPanelState();
}

class _TextPanelState extends State<TextPanel> {
  /// One drag of a slider is one undo step.
  var _group = randomId();

  EditorController get _c => widget.controller;

  Future<void> _editWords(Clip clip) async {
    final words = await showNameDialog(
      context,
      title: 'Text',
      initial: clip.text!.text,
      lines: 4,
    );
    if (words != null) {
      _c.edit('text_set', {'clipId': clip.id, 'text': words});
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _c,
    builder: (context, _) {
      final clip = _c.selected?.$2;
      final text = clip?.text;
      if (clip == null || text == null) {
        return const Center(child: Text('Select a text to change it'));
      }
      void set(String key, Object value, {String? group}) =>
          _c.edit('text_set', {'clipId': clip.id, key: value}, group: group);
      Widget slider(
        String label,
        String key,
        double value,
        double min,
        double max,
      ) => SettingSlider(
        label: label,
        value: value,
        min: min,
        max: max,
        format: (v) => '${(v * 100).round()}',
        onStart: () => _group = randomId(),
        onChanged: (v) => set(key, v, group: _group),
      );
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 16),
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              text.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(SceneIcons.edit),
            onTap: () => _editWords(clip),
          ),
          ChoiceRow([
            for (final font in TextFont.values)
              ChoiceChip(
                showCheckmark: false,
                label: Text(switch (font) {
                  TextFont.sans => 'Sans',
                  TextFont.condensed => 'Narrow',
                  TextFont.heavy => 'Heavy',
                  TextFont.serif => 'Serif',
                  TextFont.mono => 'Mono',
                  TextFont.casual => 'Casual',
                  TextFont.script => 'Script',
                }, style: TextStyle(fontFamily: font.family)),
                selected: text.fontId == null && text.font == font,
                onSelected: (_) => set('font', font.name),
              ),
            for (final font in _c.project.fonts)
              ChoiceChip(
                showCheckmark: false,
                label: Text(font.name),
                selected: text.fontId == font.id,
                onSelected: (_) => set('fontId', font.id),
              ),
            ActionChip(
              avatar: const Icon(SceneIcons.add, size: 18),
              label: const Text('Add font'),
              onPressed: _c.importFont,
            ),
          ]),
          slider('Size', 'size', text.size, TextContent.minSize, 0.25),
          ChoiceRow([
            FilterChip(
              label: const Text('Bold'),
              selected: text.bold,
              onSelected: (v) => set('bold', v),
            ),
            FilterChip(
              label: const Text('Italic'),
              selected: text.italic,
              onSelected: (v) => set('italic', v),
            ),
            FilterChip(
              label: const Text('Shadow'),
              selected: text.shadow,
              onSelected: (v) => set('shadow', v),
            ),
            for (final (side, icon) in const [
              (TextSide.left, SceneIcons.alignLeft),
              (TextSide.center, SceneIcons.alignCenter),
              (TextSide.right, SceneIcons.alignRight),
            ])
              ChoiceChip(
                showCheckmark: false,
                tooltip: 'Align ${side.name}',
                label: Icon(icon, size: 18),
                selected: text.align == side,
                onSelected: (_) => set('align', side.name),
              ),
          ]),
          _swatches('Colour', text.color, (v) => set('color', v)),
          _swatches(
            'Box',
            text.background,
            (v) => set('background', v),
            none: () => set('background', 'none'),
          ),
          slider('Outline', 'outline', text.outline, 0, 1),
          if (text.outline > 0)
            _swatches(
              'Outline colour',
              text.outlineColor,
              (v) => set('outlineColor', v),
            ),
          for (final (label, key, value) in [
            ('Appear', 'motionIn', text.motionIn),
            ('Leave', 'motionOut', text.motionOut),
          ])
            ChoiceRow(label: label, [
              for (final motion in TextMotion.values)
                ChoiceChip(
                  showCheckmark: false,
                  label: Text(switch (motion) {
                    TextMotion.none => 'Cut',
                    TextMotion.fade => 'Fade',
                    TextMotion.rise => 'Rise',
                    TextMotion.pop => 'Pop',
                    TextMotion.type => 'Type',
                  }),
                  selected: value == motion,
                  onSelected: (_) => set(key, motion.name),
                ),
            ]),
          Align(
            alignment: Alignment.centerLeft,
            child: ActionChip(
              avatar: const Icon(SceneIcons.applyToAll, size: 18),
              label: const Text('Use this style on all text'),
              onPressed: () => _c.styleAllText(text),
            ),
          ),
        ],
      );
    },
  );

  Widget _swatches(
    String label,
    String? value,
    ValueChanged<String> onPick, {
    VoidCallback? none,
  }) => ChoiceRow(label: label, [
    if (none != null)
      ChoiceChip(
        showCheckmark: false,
        label: const Text('None'),
        selected: value == null,
        onSelected: (_) => none(),
      ),
    for (final color in swatchColors)
      ColorDot(
        label: '$label $color',
        color: color,
        selected: value == color,
        onTap: () => onPick(color),
      ),
  ]);
}
