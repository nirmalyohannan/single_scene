import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../widgets/choice_row.dart';
import '../widgets/colour_row.dart';
import '../widgets/name_dialog.dart';
import '../widgets/panel_tabs.dart';
import '../widgets/sample_card.dart';
import '../widgets/scene_icons.dart';
import '../widgets/setting_slider.dart';
import 'editor_controller.dart';
import 'font_sheet.dart';
import 'text_styles.dart';

enum _Tab { font, colour, shadow, motion, styles }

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
  var _tab = _Tab.font;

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
    final slow =
        motion == TextMotion.words ||
        motion == TextMotion.wordsPop ||
        motion == TextMotion.letters;
    final out = key == 'motionOut';
    final length = out ? text.leaveLength : text.motionLength;
    const usual = TextContent.defaultMotionLength;
    _c.edit('text_set', {
      'clipId': clip.id,
      key: motion.name,
      // One by one needs more time than all at once. A length that was chosen
      // stays.
      if (slow && length == usual)
        ..._length(text, out, 1)
      else if (!slow && length == 1)
        ..._length(text, out, usual),
    });
  }

  /// Appearing and leaving each have their own length.
  Map<String, Object> _length(TextContent text, bool out, double length) => {
    if (!out) 'motionLength': length,
    'motionOutLength': out ? length : text.leaveLength,
  };

  Future<void> _save(TextContent text) async {
    final name = await showNameDialog(context, title: 'Save this text style');
    if (name != null) await _c.saveTextStyle(name, text);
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
      return Column(
        children: [
          PanelTabs(
            tabs: const {
              _Tab.font: (SceneIcons.editText, 'Font'),
              _Tab.colour: (SceneIcons.colour, 'Colour'),
              _Tab.shadow: (SceneIcons.shadow, 'Shadow'),
              _Tab.motion: (SceneIcons.motion, 'Motion'),
              _Tab.styles: (SceneIcons.savedStyles, 'Styles'),
            },
            chosen: _tab,
            onChosen: (tab) => setState(() => _tab = tab),
          ),
          Expanded(
            child: ListView(
              key: ValueKey(_tab),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              children: packed(switch (_tab) {
                _Tab.font => _font(clip, text),
                _Tab.colour => _colour(clip, text),
                _Tab.shadow => _shadow(clip, text),
                _Tab.motion => _motion(clip, text),
                _Tab.styles => _styles(clip, text),
              }),
            ),
          ),
        ],
      );
    },
  );

  void _set(Clip clip, String key, Object value, [String? group]) =>
      _c.edit('text_set', {'clipId': clip.id, key: value}, group: group);

  Widget _slider(
    Clip clip,
    String label,
    String key,
    double value, {
    double min = 0,
    double max = 1,
    required double normal,
    String Function(double)? format,
  }) => SettingSlider(
    key: ValueKey(key),
    label: label,
    value: value,
    min: min,
    max: max,
    normal: normal,
    format: format ?? (v) => '${(v * 100).round()}',
    onStart: () => _group = randomId(),
    onChanged: (v) => _set(clip, key, v, _group),
  );

  Widget _colours(
    Clip clip,
    String label,
    String key,
    String? value, {
    bool none = false,
  }) => ColourRow(
    key: ValueKey('$key colour'),
    label: label,
    value: value,
    onPick: (color, group) => _set(clip, key, color, group),
    onNone: none ? () => _set(clip, key, 'none') : null,
  );

  List<Widget> _font(Clip clip, TextContent text) => [
    ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(text.text, maxLines: 2, overflow: TextOverflow.ellipsis),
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
    ChoiceRow([
      FilterChip(
        label: const Text(
          'Bold',
          style: TextStyle(fontWeight: FontWeight.w900),
        ),
        selected: text.bold,
        onSelected: (v) => _set(clip, 'bold', v),
      ),
      FilterChip(
        label: const Text(
          'Italic',
          style: TextStyle(fontStyle: FontStyle.italic),
        ),
        selected: text.italic,
        onSelected: (v) => _set(clip, 'italic', v),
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
          onSelected: (_) => _set(clip, 'align', side.name),
        ),
    ]),
    _slider(
      clip,
      'Size',
      'size',
      text.size,
      min: TextContent.minSize,
      max: 0.25,
      normal: 0.06,
    ),
    _slider(
      clip,
      'Letter spacing',
      'letterSpacing',
      text.letterSpacing,
      min: -0.2,
      normal: 0,
    ),
    _slider(
      clip,
      'Line spacing',
      'lineSpacing',
      text.lineSpacing,
      min: 0.5,
      max: 3,
      normal: 1,
      format: (v) => v.toStringAsFixed(2),
    ),
  ];

  List<Widget> _colour(Clip clip, TextContent text) => [
    _colours(clip, 'Letters', 'color', text.color),
    _colours(clip, 'Outline', 'outlineColor', text.outlineColor),
    _slider(clip, 'Outline thickness', 'outline', text.outline, normal: 0),
    _colours(clip, 'Box', 'background', text.background, none: true),
    if (text.background != null) ...[
      _slider(clip, 'Box size', 'boxRoom', text.boxRoom, normal: 0.35),
      _slider(clip, 'Round corners', 'boxRound', text.boxRound, normal: 0.21),
    ],
    _colours(clip, 'Spoken word', 'highlight', text.highlight, none: true),
  ];

  List<Widget> _shadow(Clip clip, TextContent text) => [
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Shadow'),
      value: text.shadow,
      onChanged: (v) => _set(clip, 'shadow', v),
    ),
    if (text.shadow) ...[
      _colours(clip, 'Colour', 'shadowColor', text.shadowColor),
      SettingSlider(
        label: 'Opacity',
        value: parseColor(text.shadowColor).a,
        min: 0,
        max: 1,
        normal: 0.69,
        format: (v) => '${(v * 100).round()}%',
        onStart: () => _group = randomId(),
        onChanged: (v) => _set(
          clip,
          'shadowColor',
          colourCode(parseColor(text.shadowColor).withAlpha((v * 255).round())),
          _group,
        ),
      ),
      _slider(clip, 'Blur', 'shadowBlur', text.shadowBlur, normal: 0.12),
      _slider(clip, 'Spread', 'shadowSpread', text.shadowSpread, normal: 0),
      _slider(
        clip,
        'Size',
        'shadowSize',
        text.shadowSize,
        min: 0.5,
        max: 2,
        normal: 1,
        format: (v) => '${(v * 100).round()}%',
      ),
      _slider(
        clip,
        'Distance',
        'shadowDistance',
        text.shadowDistance,
        normal: 0.04,
      ),
      _slider(
        clip,
        'Direction',
        'shadowAngle',
        text.shadowAngle % 360,
        max: 360,
        normal: 90,
        format: (v) => '${v.round()}°',
      ),
    ],
  ];

  List<Widget> _motion(Clip clip, TextContent text) => [
    for (final (label, takes, key, value, length) in [
      (
        'Appear',
        'Appearing takes',
        'motionIn',
        text.motionIn,
        text.motionLength,
      ),
      ('Leave', 'Leaving takes', 'motionOut', text.motionOut, text.leaveLength),
    ]) ...[
      SampleCards(label: label, [
        for (final motion in TextMotion.values)
          SampleCard.drawn(
            motion.label,
            const Icon(SceneIcons.text),
            film: () => _c.samples.words(motion, leaving: key == 'motionOut'),
            selected: value == motion,
            onTap: () => _setMotion(clip, text, key, motion),
          ),
      ]),
      // Typing has its own speed.
      if (value != TextMotion.none && value != TextMotion.type)
        SettingSlider(
          label: takes,
          value: length.clamp(TextContent.minMotionLength, 3),
          min: TextContent.minMotionLength,
          max: 3,
          normal: TextContent.defaultMotionLength,
          format: (v) => '${v.toStringAsFixed(1)} s',
          onStart: () => _group = randomId(),
          onChanged: (v) => _c.edit('text_set', {
            'clipId': clip.id,
            ..._length(text, key == 'motionOut', v),
          }, group: _group),
        ),
    ],
  ];

  List<Widget> _styles(Clip clip, TextContent text) {
    final now = jsonEncode(SavedTextStyle.of('', text).look.style);
    SampleCard card(SavedTextStyle style, {VoidCallback? onDelete}) =>
        SampleCard.drawn(
          style.name,
          TextStyleSample(style.look),
          selected: jsonEncode(style.look.style) == now,
          onTap: () =>
              _c.edit('text_set', {'clipId': clip.id, ...style.look.style}),
          onDelete: onDelete,
        );
    return [
      SampleCards(label: 'Yours, in every project', [
        SampleCard.action(
          'Save this',
          SceneIcons.save,
          onTap: () => _save(text),
        ),
        for (final style in _c.textStyles)
          card(style, onDelete: () => _c.deleteTextStyle(style)),
      ]),
      SampleCards(label: 'To start from', [
        for (final style in builtInTextStyles) card(style),
      ]),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: ActionChip(
          avatar: const Icon(SceneIcons.applyToAll, size: 18),
          label: const Text('Use this style on all text'),
          onPressed: () => _c.styleAllText(text),
        ),
      ),
    ];
  }
}
