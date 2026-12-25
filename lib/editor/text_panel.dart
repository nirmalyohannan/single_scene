import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../widgets/name_dialog.dart';
import '../widgets/setting_slider.dart';
import 'editor_controller.dart';

const _colors = [
  '#FFFFFF',
  '#000000',
  '#FFCC00',
  '#FF7A00',
  '#FF3B30',
  '#FF5CA8',
  '#8E5CFF',
  '#2F80FF',
  '#22C7D6',
  '#2ECC71',
];

Color _parse(String color) {
  final value = int.parse(color.substring(1), radix: 16);
  return Color(color.length == 7 ? 0xFF000000 | value : value);
}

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
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => _editWords(clip),
          ),
          _Row([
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
                selected: text.font == font,
                onSelected: (_) => set('font', font.name),
              ),
          ]),
          slider('Size', 'size', text.size, TextContent.minSize, 0.25),
          _Row([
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
              (TextSide.left, Icons.format_align_left),
              (TextSide.center, Icons.format_align_center),
              (TextSide.right, Icons.format_align_right),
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
            _Row(label: label, [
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
              avatar: const Icon(Icons.library_add_check_outlined, size: 18),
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
  }) => _Row(label: label, [
    if (none != null)
      ChoiceChip(
        showCheckmark: false,
        label: const Text('None'),
        selected: value == null,
        onSelected: (_) => none(),
      ),
    for (final color in _colors)
      Semantics(
        label: '$label $color',
        button: true,
        selected: value == color,
        child: InkResponse(
          onTap: () => onPick(color),
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: _parse(color),
              shape: BoxShape.circle,
              border: Border.all(
                color: value == color
                    ? Theme.of(context).colorScheme.primary
                    : Colors.white24,
                width: value == color ? 3 : 1,
              ),
            ),
          ),
        ),
      ),
  ]);
}

/// Choices in one line that scrolls sideways.
class _Row extends StatelessWidget {
  const _Row(this.children, {this.label});
  final String? label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: Row(
      children: [
        if (label case final label?) SizedBox(width: 84, child: Text(label)),
        Expanded(
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: children.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) => Center(child: children[i]),
          ),
        ),
      ],
    ),
  );
}
