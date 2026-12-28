import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../widgets/scene_icons.dart';
import '../widgets/setting_slider.dart';
import 'draw_panel.dart' show toolName;
import 'editor_controller.dart';
import 'object_picker.dart';
import 'object_tools.dart';
import 'placement.dart';
import '../engine/samples.dart';
import '../widgets/sample_card.dart';

/// One value of what is being edited, with a button for keyframes.
class PropSlider extends StatefulWidget implements SliderBox {
  const PropSlider({
    super.key,
    required this.controller,
    required this.prop,
    required this.label,
    this.format = percent,
    this.min,
    this.max,
    this.normal,
  });
  final EditorController controller;
  final ClipProp prop;
  final String label;
  final String Function(double) format;
  final double? min;
  final double? max;

  /// Where a double tap goes, if not to the property's initial value.
  final double? normal;

  static String percent(double v) => '${(v * 100).round()}%';

  @override
  State<PropSlider> createState() => _PropSliderState();
}

class _PropSliderState extends State<PropSlider> {
  /// One drag is one undo step.
  var _group = randomId();

  @override
  Widget build(BuildContext context) {
    final PropSlider(controller: c, :prop, :label) = widget;
    final clip = c.edited;
    if (clip == null) return const SizedBox.shrink();
    final here = c.keyframeHere(prop);
    return SettingSlider(
      label: label,
      value: clip.valueAt(prop, c.position.value),
      min: widget.min ?? prop.min,
      max: widget.max ?? prop.max,
      format: widget.format,
      onStart: () => _group = randomId(),
      onChanged: (v) => c.setProps({prop: v}, group: _group),
      normal: widget.normal ?? prop.initial,
      trailing: IconButton(
        padding: EdgeInsets.zero,
        tooltip: here == null
            ? 'Add $label keyframe'
            : 'Delete $label keyframe',
        onPressed: () => c.toggleKeyframe(prop),
        icon: Icon(
          here == null ? SceneIcons.keyframeAdd : SceneIcons.keyframe,
          size: 18,
          color: clip.prop(prop).moves
              ? Theme.of(context).colorScheme.primary
              : null,
        ),
      ),
    );
  }
}

String effectName(ClipProp p) => switch (p) {
  ClipProp.fxBlur => 'Blur',
  ClipProp.fxGlow => 'Glow',
  ClipProp.fxPixels => 'Pixels',
  ClipProp.fxWave => 'Wave',
  ClipProp.fxGlitch => 'Glitch',
  ClipProp.fxSplit => 'Colour split',
  ClipProp.fxLines => 'Screen lines',
  ClipProp.fxGrain => 'Grain',
  ClipProp.fxFlicker => 'Flicker',
  ClipProp.fxShake => 'Shake',
  ClipProp.fxPulse => 'Pulse',
  ClipProp.sndClean => 'Less noise',
  ClipProp.sndDuck => 'Under voices',
  ClipProp.sndEcho => 'Echo',
  ClipProp.sndRoom => 'Room',
  ClipProp.sndPhone => 'Phone',
  ClipProp.sndRobot => 'Robot',
  _ => throw ArgumentError.value(p),
};

/// Turns each of [effects] on and off, as [props] tell.
SampleCards effectCards(
  Samples samples,
  Iterable<ClipProp> effects,
  Map<ClipProp, Animated> props,
  void Function(ClipProp effect, bool on) onChanged,
) => SampleCards([
  for (final p in effects)
    SampleCard(
      effectName(p),
      picture: samples.effect(p),
      selected: props.containsKey(p),
      onTap: () => onChanged(p, !props.containsKey(p)),
    ),
]);

String shapeName(Mask mask) => switch (mask.shape) {
  MaskShape.line => 'Line',
  MaskShape.band => 'Band',
  MaskShape.circle => 'Circle',
  MaskShape.rectangle => 'Rectangle',
  MaskShape.free => 'Drawn',
  MaskShape.people => mask.inverted ? 'Background' : 'People',
  MaskShape.object => 'Object',
};

/// Hair, skin or clothes, if that is what [mask] follows.
String? bodyPart(Project project, Mask? mask) => project.findings
    .where((f) => f.id == mask?.objectId && f.kind == FindingKind.body)
    .firstOrNull
    ?.name;

/// Chooses the shape of a clip's mask, or of the area that is being edited.
class ShapeChips extends StatelessWidget {
  const ShapeChips({
    super.key,
    required this.controller,
    required this.clip,
    this.first = const [],
  });

  /// Shown in front of the shapes.
  final List<Widget> first;
  final EditorController controller;

  /// As it is being edited.
  final Clip clip;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final areas = c.choosingArea;
    // A new area has no shape yet, whatever the clip's own mask is.
    final mask = areas && c.area == null ? null : clip.mask;
    final body = bodyPart(c.project, mask);
    Widget shape(String label, Mask? shape) => ChoiceChip(
      label: Text(label),
      showCheckmark: false,
      selected:
          mask?.shape == shape?.shape &&
          (shape?.shape != MaskShape.people ||
              mask!.inverted == shape!.inverted) &&
          (shape != null || !areas),
      onSelected: (_) => c.setShape({
        'shape': shape?.shape.name ?? 'none',
        if (shape?.shape == MaskShape.people || mask?.shape == MaskShape.people)
          'inverted': shape!.inverted,
      }),
    );
    final place = Placement.of(
      clip,
      c.project.mediaById(clip.mediaId),
      c.timeline,
      c.position.value.clamp(clip.start, clip.end),
    );
    return ValueListenableBuilder(
      valueListenable: c.touch,
      builder: (_, touch, _) => touch == PreviewTouch.object
          ? ObjectTools(controller: c)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    ...first,
                    if (areas)
                      for (final people in const [
                        Mask(MaskShape.people),
                        Mask(MaskShape.people, inverted: true),
                      ])
                        shape(shapeName(people), people)
                    else
                      shape('None', null),
                    for (final s in const [
                      Mask(MaskShape.circle),
                      Mask(MaskShape.rectangle),
                      Mask(MaskShape.line),
                      Mask(MaskShape.band),
                    ])
                      shape(shapeName(s), s),
                    // Words and drawings can have any size, so they have no picture
                    // to draw on.
                    if (clip.text == null && clip.drawing == null) ...[
                      for (final tool in const [DrawTool.heart, DrawTool.star])
                        ActionChip(
                          label: Text(toolName(tool)),
                          onPressed: () => c.setMaskShape(clip, tool, place),
                        ),
                      ChoiceChip(
                        avatar: touch == PreviewTouch.maskDraw
                            ? null
                            : const Icon(SceneIcons.draw, size: 18),
                        label: const Text('Draw it'),
                        showCheckmark: false,
                        selected: touch == PreviewTouch.maskDraw,
                        onSelected: (on) => c.touch.value = on
                            ? PreviewTouch.maskDraw
                            : PreviewTouch.mask,
                      ),
                    ],
                    if (!clip.isBuiltIn)
                      ChoiceChip(
                        avatar: mask?.shape == MaskShape.object
                            ? null
                            : const Icon(SceneIcons.touch, size: 18),
                        // A touch says why, where it cannot be used.
                        label: Text(
                          'Object',
                          style: c.models.possible
                              ? null
                              : TextStyle(
                                  color: Theme.of(context).disabledColor,
                                ),
                        ),
                        showCheckmark: false,
                        selected:
                            mask?.shape == MaskShape.object && body == null,
                        onSelected: (_) => pickObject(context, c),
                      ),
                    if (!clip.isBuiltIn)
                      for (final part in ObjectPicker.body)
                        ChoiceChip(
                          label: Text(
                            part,
                            style: c.models.possible
                                ? null
                                : TextStyle(
                                    color: Theme.of(context).disabledColor,
                                  ),
                          ),
                          showCheckmark: false,
                          selected: body == part,
                          onSelected: (_) => pickBody(context, c, part),
                        ),
                    if (mask != null && mask.shape != MaskShape.people)
                      FilterChip(
                        label: Text(areas ? 'All but this' : 'Show outside'),
                        selected: mask.inverted,
                        onSelected: (v) => c.setShape({
                          'shape': mask.shape.name,
                          'inverted': v,
                        }),
                      ),
                  ],
                ),
                if (mask?.shape == MaskShape.object)
                  ObjectNote(controller: c, clip: clip, mask: mask!),
                if (touch == PreviewTouch.maskDraw)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      areas
                          ? 'Draw around what you want to change, on the picture above.'
                          : 'Draw around what you want to keep, on the picture above.',
                    ),
                  ),
              ],
            ),
    );
  }
}

/// Places [mask] by numbers. It can also be moved on the picture.
List<Widget> maskSliders(EditorController c, Mask mask) {
  Widget prop(
    ClipProp p,
    String label, {
    double min = 0,
    double max = 1,
    String Function(double) format = PropSlider.percent,
  }) => PropSlider(
    key: ValueKey(p),
    controller: c,
    prop: p,
    label: label,
    format: format,
    min: min,
    max: max,
  );
  if (mask.shape.isFound) return const [];
  return [
    if (mask.shape != MaskShape.line && mask.shape != MaskShape.band)
      prop(ClipProp.maskWidth, 'Width', max: 3),
    if (mask.shape != MaskShape.line)
      prop(ClipProp.maskHeight, 'Height', max: 3),
    prop(ClipProp.maskX, 'Left, right', min: -1),
    prop(ClipProp.maskY, 'Up, down', min: -1),
    prop(
      ClipProp.maskRotation,
      'Turn',
      min: -180,
      max: 180,
      format: (v) => '${v.round()}°',
    ),
    prop(ClipProp.maskFeather, 'Soft edge'),
    if (mask.shape == MaskShape.rectangle) prop(ClipProp.maskRound, 'Corners'),
  ];
}
