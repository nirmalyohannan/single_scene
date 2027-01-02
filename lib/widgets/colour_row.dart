import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import 'choice_row.dart';
import 'scene_icons.dart';
import 'setting_slider.dart';

/// "#RRGGBB", or "#AARRGGBB" if something shines through.
String colourCode(Color color) {
  final code = color.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase();
  return '#${code.startsWith('FF') ? code.substring(2) : code}';
}

/// Reads what people type: with or without "#", and short forms such as "F80".
Color? readColour(String text) {
  var code = text.trim().replaceFirst('#', '');
  if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(code)) return null;
  if (code.length == 3) code = code.split('').map((c) => '$c$c').join();
  return code.length == 6 || code.length == 8 ? parseColor('#$code') : null;
}

/// Called with a colour. Changes of the same group are one undo step.
typedef OnColour = void Function(String color, String? group);

/// The usual colours, and a way to any other.
class ColourRow extends StatelessWidget {
  const ColourRow({
    super.key,
    required this.label,
    required this.value,
    required this.onPick,
    this.onNone,
    this.seeThrough = true,
  });
  final String label;

  /// Null for none.
  final String? value;
  final OnColour onPick;

  /// Offers to have none.
  final VoidCallback? onNone;

  /// Whether it can be made transparent.
  final bool seeThrough;

  @override
  Widget build(BuildContext context) {
    final now = value == null ? null : parseColor(value!);
    bool same(String color) =>
        now != null && parseColor(color).withAlpha(255) == now.withAlpha(255);
    final own = now != null && !swatchColors.any(same);
    return ChoiceRow(label: label, [
      if (onNone != null)
        ChoiceChip(
          showCheckmark: false,
          label: const Text('None'),
          selected: now == null,
          onSelected: (_) => onNone!(),
        ),
      Semantics(
        label: '$label, any colour',
        button: true,
        selected: own,
        child: InkResponse(
          onTap: () => showColourPicker(
            context,
            title: label,
            initial: value ?? '#FFFFFF',
            seeThrough: seeThrough,
            onPick: onPick,
          ),
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: own ? now.withAlpha(255) : null,
              gradient: own
                  ? null
                  : const SweepGradient(
                      colors: [
                        Color(0xFFFF3B30),
                        Color(0xFFFFCC00),
                        Color(0xFF2ECC71),
                        Color(0xFF22C7D6),
                        Color(0xFF2F80FF),
                        Color(0xFFFF5CA8),
                        Color(0xFFFF3B30),
                      ],
                    ),
              shape: BoxShape.circle,
              border: Border.all(
                color: own
                    ? Theme.of(context).colorScheme.primary
                    : Colors.white24,
                width: own ? 3 : 1,
              ),
            ),
            child: Icon(
              SceneIcons.pickColour,
              size: 16,
              color: own && now.withAlpha(255).computeLuminance() > 0.5
                  ? Colors.black
                  : Colors.white,
              shadows: own ? null : const [Shadow(blurRadius: 3)],
            ),
          ),
        ),
      ),
      for (final color in swatchColors)
        ColorDot(
          label: '$label $color',
          color: color,
          selected: same(color),
          // As dense as it was, unless it could hardly be seen then.
          onTap: () => onPick(
            now == null || !seeThrough || now.a < 0.1
                ? color
                : colourCode(
                    parseColor(color).withAlpha((now.a * 255).round()),
                  ),
            null,
          ),
        ),
    ]);
  }
}

/// Changes a colour while the picture stays in view.
Future<void> showColourPicker(
  BuildContext context, {
  required String title,
  required String initial,
  required bool seeThrough,
  required OnColour onPick,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  barrierColor: Colors.transparent,
  // Moving over the colours must not close it.
  enableDrag: false,
  builder: (_) => ColourPicker(
    title: title,
    initial: initial,
    seeThrough: seeThrough,
    onPick: onPick,
  ),
);

class ColourPicker extends StatefulWidget {
  const ColourPicker({
    super.key,
    required this.title,
    required this.initial,
    required this.seeThrough,
    required this.onPick,
  });
  final String title;
  final String initial;
  final bool seeThrough;
  final OnColour onPick;

  @override
  State<ColourPicker> createState() => _ColourPickerState();
}

class _ColourPickerState extends State<ColourPicker> {
  // Kept apart from the colour, because black and grey have no hue.
  late var _now = HSVColor.fromColor(parseColor(widget.initial));
  late final _code = TextEditingController(text: widget.initial);

  /// All changes until it is closed are one undo step.
  final _group = randomId();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _pick(HSVColor color, {bool typed = false}) {
    setState(() => _now = color);
    final code = colourCode(color.toColor());
    if (!typed) _code.text = code;
    widget.onPick(code, _group);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        12 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          Row(
            spacing: 12,
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: _now.toColor(),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white24),
                ),
              ),
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SizedBox(
                width: 120,
                child: TextField(
                  controller: _code,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Code',
                  ),
                  textCapitalization: TextCapitalization.characters,
                  autocorrect: false,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp('[#0-9a-fA-F]')),
                    LengthLimitingTextInputFormatter(9),
                  ],
                  onChanged: (text) {
                    final color = readColour(text);
                    if (color == null) return;
                    _pick(
                      HSVColor.fromColor(
                        widget.seeThrough ? color : color.withAlpha(255),
                      ),
                      typed: true,
                    );
                  },
                ),
              ),
              IconButton(
                tooltip: 'Done',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(SceneIcons.done),
              ),
            ],
          ),
          SizedBox(
            height: 130,
            child: _Field(
              label: 'Saturation and brightness',
              at: Offset(_now.saturation, 1 - _now.value),
              colors: [
                LinearGradient(
                  colors: [
                    Colors.white,
                    HSVColor.fromAHSV(1, _now.hue, 1, 1).toColor(),
                  ],
                ),
                const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Colors.black],
                ),
              ],
              onMoved: (p) =>
                  _pick(_now.withSaturation(p.dx).withValue(1 - p.dy)),
            ),
          ),
          SizedBox(
            height: 28,
            child: _Field(
              label: 'Hue',
              at: Offset(_now.hue / 360, 0.5),
              colors: [
                LinearGradient(
                  colors: [
                    for (var h = 0; h <= 360; h += 60)
                      HSVColor.fromAHSV(1, h % 360, 1, 1).toColor(),
                  ],
                ),
              ],
              // A full turn would be red again, and jump to the start.
              onMoved: (p) => _pick(_now.withHue(p.dx * 359.9)),
            ),
          ),
          if (widget.seeThrough)
            SettingSlider(
              label: 'Opacity',
              value: _now.alpha,
              min: 0,
              max: 1,
              normal: 1,
              format: (v) => '${(v * 100).round()}%',
              onChanged: (v) => _pick(_now.withAlpha(v)),
            ),
        ],
      ),
    ),
  );
}

/// A place to choose a colour with a finger.
class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.at,
    required this.colors,
    required this.onMoved,
  });
  final String label;

  /// From 0 to 1 in both directions.
  final Offset at;
  final List<Gradient> colors;
  final ValueChanged<Offset> onMoved;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      void move(Offset p) => onMoved(
        Offset(
          (p.dx / room.maxWidth).clamp(0, 1),
          (p.dy / room.maxHeight).clamp(0, 1),
        ),
      );
      return Semantics(
        label: label,
        child: GestureDetector(
          onTapDown: (d) => move(d.localPosition),
          onPanStart: (d) => move(d.localPosition),
          onPanUpdate: (d) => move(d.localPosition),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Stack(
              fit: StackFit.expand,
              children: [
                for (final gradient in colors)
                  DecoratedBox(decoration: BoxDecoration(gradient: gradient)),
                Align(
                  alignment: Alignment(at.dx * 2 - 1, at.dy * 2 - 1),
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 3),
                      boxShadow: const [BoxShadow(blurRadius: 3)],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
