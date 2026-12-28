import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../widgets/choice_row.dart';
import '../widgets/name_dialog.dart';
import '../widgets/sample_card.dart';
import '../widgets/scene_icons.dart';
import '../widgets/setting_slider.dart';
import 'editor_controller.dart';
import 'font_sheet.dart';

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

  void _setMotion(Clip clip, TextContent text, String key, TextMotion motion) {
    bool slow(TextMotion m) =>
        m == TextMotion.words ||
        m == TextMotion.wordsPop ||
        m == TextMotion.letters;
    final other = key == 'motionIn' ? text.motionOut : text.motionIn;
    _c.edit('text_set', {
      'clipId': clip.id,
      key: motion.name,
      // One by one needs more time than all at once. A length that was chosen
      // stays.
      if (slow(motion) && text.motionLength == TextContent.defaultMotionLength)
        'motionLength': 1.0
      else if (!slow(motion) && !slow(other) && text.motionLength == 1)
        'motionLength': TextContent.defaultMotionLength,
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_c, _c.samples]),
    builder: (context, _) {
      final clip = _c.selected?.$2;
      final text = clip?.text;
      if (clip == null || text == null) {
        return const Center(child: Text('Select a text to change it'));
      }
      loadFonts(_c.project);
      void set(String key, Object value, {String? group}) =>
          _c.edit('text_set', {'clipId': clip.id, key: value}, group: group);
      Widget slider(
        String label,
        String key,
        double value,
        double min,
        double max,
        double normal,
      ) => SettingSlider(
        label: label,
        value: value,
        min: min,
        max: max,
        normal: normal,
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
          SampleCards(label: 'Font', [
            SampleCard.action(
              'All fonts',
              SceneIcons.editText,
              onTap: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                // The words stay in view above it.
                barrierColor: Colors.transparent,
                builder: (_) => FontSheet(controller: _c),
              ),
            ),
            ...fontCards(_c, clip, group: fittingFonts(text), short: true),
          ]),
          slider('Size', 'size', text.size, TextContent.minSize, 0.25, 0.06),
          ChoiceRow([
            FilterChip(
              label: const Text(
                'Bold',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
              selected: text.bold,
              onSelected: (v) => set('bold', v),
            ),
            FilterChip(
              label: const Text(
                'Italic',
                style: TextStyle(fontStyle: FontStyle.italic),
              ),
              selected: text.italic,
              onSelected: (v) => set('italic', v),
            ),
            FilterChip(
              label: const Text(
                'Shadow',
                style: TextStyle(
                  shadows: [Shadow(offset: Offset(1.5, 2), color: Colors.grey)],
                ),
              ),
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
          slider('Outline', 'outline', text.outline, 0, 1, 0),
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
            SampleCards(label: label, [
              for (final motion in TextMotion.values)
                SampleCard.drawn(
                  switch (motion) {
                    TextMotion.none => 'Cut',
                    TextMotion.fade => 'Fade',
                    TextMotion.rise => 'Rise',
                    TextMotion.pop => 'Pop',
                    TextMotion.type => 'Type',
                    TextMotion.slide => 'Slide',
                    TextMotion.zoom => 'Zoom',
                    TextMotion.blur => 'Blur',
                    TextMotion.bounce => 'Bounce',
                    TextMotion.words => 'Word by word',
                    TextMotion.wordsPop => 'Words pop',
                    TextMotion.letters => 'Letter by letter',
                  },
                  const Icon(SceneIcons.text),
                  film: _c.samples.words(motion, leaving: key == 'motionOut'),
                  selected: value == motion,
                  onTap: () => _setMotion(clip, text, key, motion),
                ),
            ]),
          if (text.motionIn != TextMotion.none ||
              text.motionOut != TextMotion.none)
            SettingSlider(
              label: 'Takes',
              value: text.motionLength.clamp(0.1, 3),
              min: TextContent.minMotionLength,
              max: 3,
              normal: TextContent.defaultMotionLength,
              format: (v) => '${v.toStringAsFixed(1)} s',
              onStart: () => _group = randomId(),
              onChanged: (v) => set('motionLength', v, group: _group),
            ),
          _swatches(
            'Spoken word',
            text.highlight,
            (v) => set('highlight', v),
            none: () => set('highlight', 'none'),
          ),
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
