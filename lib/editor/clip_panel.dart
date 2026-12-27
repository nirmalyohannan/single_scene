import 'dart:async';

import 'package:flutter/material.dart' hide Easing;
import 'package:scene_core/scene_core.dart';

import '../widgets/choice_row.dart';
import '../widgets/scene_icons.dart';
import '../widgets/setting_slider.dart';
import 'draw_panel.dart' show toolName;
import 'editor_controller.dart';
import 'placement.dart';
import 'speed_sheet.dart';
import 'timeline_math.dart';

/// Every setting of the selected clip, shown below the preview.
class ClipPanel extends StatefulWidget {
  const ClipPanel({super.key, required this.controller, this.tab = ''});
  final EditorController controller;

  /// What to show first.
  final String tab;
  static const maskTab = 'Mask';

  @override
  State<ClipPanel> createState() => _ClipPanelState();
}

class _ClipPanelState extends State<ClipPanel> {
  /// One drag of a slider is one undo step.
  var _group = randomId();

  /// The first one that the clip has, until one is chosen.
  late var _tab = widget.tab;

  @override
  void initState() {
    super.initState();
    // The preview cannot rebuild while this is being built.
    scheduleMicrotask(() {
      if (mounted) _show(_tab);
    });
  }

  EditorController get _c => widget.controller;

  static const _maskTab = ClipPanel.maskTab;
  static const _keyTab = 'Green screen';

  void _show(String tab) {
    setState(() => _tab = tab);
    _c.touch.value = switch (tab) {
      _maskTab => PreviewTouch.mask,
      _keyTab => PreviewTouch.keyColor,
      _ => PreviewTouch.clip,
    };
  }

  @override
  void dispose() {
    // The preview cannot rebuild while widgets are being removed.
    final touch = _c.touch;
    scheduleMicrotask(() => touch.value = PreviewTouch.clip);
    super.dispose();
  }

  static String _percent(double v) => '${(v * 100).round()}%';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_c, _c.position]),
    builder: (context, _) {
      final selected = _c.selected;
      if (selected == null) {
        return const Center(child: Text('Select a clip to change it'));
      }
      final (track, clip) = selected;
      final media = _c.project.mediaById(clip.mediaId);
      final picture = track.kind == TrackKind.video;
      final layer = media.kind == MediaKind.adjustment;
      final seconds = clip.duration / ticksPerSecond;
      final tabs = <String, List<Widget>>{
        if (clip.drawing case final drawing?)
          'Drawing': _drawing(clip, drawing),
        if (picture)
          'Picture': [
            if (!layer) ...[
              _prop(clip, ClipProp.scale, 'Size', _percent, max: 4, min: 0.05),
              _prop(clip, ClipProp.x, 'Left, right', _percent, min: -1, max: 1),
              _prop(clip, ClipProp.y, 'Up, down', _percent, min: -1, max: 1),
              _prop(
                clip,
                ClipProp.rotation,
                'Turn',
                (v) => '${v.round()}°',
                min: -180,
                max: 180,
              ),
            ],
            _prop(clip, ClipProp.opacity, 'Opacity', _percent),
            if (_c.easingHere case final easing?)
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('From this keyframe'),
                  for (final e in Easing.values)
                    ChoiceChip(
                      label: Text(switch (e) {
                        Easing.linear => 'Even',
                        Easing.hold => 'Hold',
                        Easing.easeInOut => 'Smooth',
                        Easing.easeIn => 'Speed up',
                        Easing.easeOut => 'Slow down',
                      }),
                      selected: easing == e,
                      onSelected: (_) => _c.setEasing(e),
                    ),
                ],
              ),
            if (!layer)
              Wrap(
                spacing: 8,
                children: [
                  if (!clip.isBuiltIn) ...[
                    ActionChip(
                      label: const Text('Fit'),
                      onPressed: () => _c.fit(cover: false),
                    ),
                    ActionChip(
                      label: const Text('Fill'),
                      onPressed: () => _c.fit(cover: true),
                    ),
                  ],
                  FilterChip(
                    label: const Text('Mirror'),
                    selected: clip.flipX,
                    onSelected: (v) => _set(clip, {'flipX': v}),
                  ),
                  FilterChip(
                    label: const Text('Upside down'),
                    selected: clip.flipY,
                    onSelected: (v) => _set(clip, {'flipY': v}),
                  ),
                  for (final blend in Blend.values)
                    ChoiceChip(
                      label: Text(switch (blend) {
                        Blend.normal => 'Normal',
                        Blend.add => 'Add',
                        Blend.screen => 'Screen',
                        Blend.multiply => 'Multiply',
                      }),
                      selected: clip.blend == blend,
                      onSelected: (_) => _set(clip, {'blend': blend.name}),
                    ),
                ],
              ),
          ],
        if (!clip.isStill(media))
          'Speed': [
            _slider(
              'Speed',
              // With a curve, the average.
              clip.sourceDuration / clip.duration,
              0.1,
              4,
              (v) => '${v.toStringAsFixed(2)}×',
              (v) => _c.editAgain('clip_set_speed', {
                'clipId': clip.id,
                'percent': (v * 100).round(),
                'ripple': _c.ripples(track),
              }, _group),
            ),
            // Shows another part of the media without moving the clip.
            if (media.duration > clip.sourceDuration)
              _slider(
                'Slip',
                clip.sourceIn / ticksPerSecond,
                0,
                (media.duration - clip.sourceDuration) / ticksPerSecond,
                (v) => '${v.toStringAsFixed(1)} s',
                (v) => _c.edit('clip_slip', {
                  'clipId': clip.id,
                  'sourceInFrame': _c.timeline.frameRate.floorFrame(
                    (v * ticksPerSecond).round(),
                  ),
                }, group: _group),
              ),
            // Moves the clip between its neighbours, which make room.
            if (slideLimits(
                  track,
                  clip,
                  (c) => _c.project.mediaById(c.mediaId),
                  _c.timeline.frameRate,
                )
                case (final first, final last) when first < last)
              _slider(
                'Slide',
                clip.start / ticksPerSecond,
                first / ticksPerSecond,
                last / ticksPerSecond,
                (v) => '${v.toStringAsFixed(1)} s',
                (v) => _c.slide(clip, (v * ticksPerSecond).round(), _group),
              ),
            Wrap(
              spacing: 8,
              children: [
                ActionChip(
                  avatar: const Icon(SceneIcons.curve, size: 18),
                  label: const Text('Speed curve'),
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => SpeedSheet(
                      controller: _c,
                      clip: clip,
                      ripple: _c.ripples(track),
                    ),
                  ),
                ),
                if (media.hasAudio)
                  FilterChip(
                    label: const Text('Keep pitch'),
                    selected: !clip.pitchFollowsSpeed,
                    onSelected: (v) => _set(clip, {'pitchFollowsSpeed': !v}),
                  ),
                if (picture && media.kind == MediaKind.video)
                  FilterChip(
                    label: const Text('Smooth slow motion'),
                    selected: clip.smooth,
                    onSelected: (v) => _set(clip, {'smooth': v}),
                  ),
                if (media.kind.isFile)
                  FilterChip(
                    label: const Text('Reverse'),
                    selected: clip.reversed,
                    onSelected: (v) => _c.edit('clip_reverse', {
                      'clipId': clip.id,
                      'reversed': v,
                    }),
                  ),
                if (picture)
                  ActionChip(
                    avatar: const Icon(SceneIcons.freeze, size: 18),
                    label: const Text('Freeze here'),
                    onPressed:
                        _c.position.value >= clip.start &&
                            _c.position.value < clip.end
                        ? _c.freeze
                        : null,
                  ),
              ],
            ),
          ],
        if (media.hasAudio && clip.freezeAt == null)
          'Sound': [
            _prop(clip, ClipProp.volume, 'Volume', _percent),
            Wrap(
              spacing: 8,
              children: [
                ActionChip(
                  avatar: const Icon(SceneIcons.speed, size: 18),
                  label: Text(_c.listening ? 'Listening…' : 'Match loudness'),
                  onPressed: _c.listening || !media.kind.isFile
                      ? null
                      : _c.matchLoudness,
                ),
                if (picture)
                  ActionChip(
                    avatar: const Icon(SceneIcons.beats, size: 18),
                    label: const Text('Extract sound'),
                    onPressed: () =>
                        _c.edit('clip_extract_audio', {'clipId': clip.id}),
                  ),
                for (final p in _soundEffects)
                  if (p != ClipProp.sndClean || media.kind.isFile)
                    FilterChip(
                      showCheckmark: false,
                      label: Text(_effectName(p)),
                      selected: clip.props.containsKey(p),
                      onSelected: _c.listening
                          ? null
                          : (on) => on && p == ClipProp.sndClean
                                ? _c.cleanSound()
                                : _set(clip, {p.name: on ? 0.6 : 0}),
                    ),
              ],
            ),
            ..._amounts(clip, _soundEffects),
            _fade(clip, 'Fade in', clip.fadeIn, 'fadeInFrames', seconds),
            _fade(clip, 'Fade out', clip.fadeOut, 'fadeOutFrames', seconds),
            _prop(
              clip,
              ClipProp.sndPitch,
              'Pitch',
              (v) => v.toStringAsFixed(1),
            ),
          ],
        if (picture && !clip.isBuiltIn)
          'Crop': [
            _crop(clip, 'Crop left', clip.crop.left, 'cropLeft'),
            _crop(clip, 'Crop right', clip.crop.right, 'cropRight'),
            _crop(clip, 'Crop top', clip.crop.top, 'cropTop'),
            _crop(clip, 'Crop bottom', clip.crop.bottom, 'cropBottom'),
          ],
        if (picture) 'Effects': _effects(clip),
        if (picture) _maskTab: _mask(clip),
        if (picture && media.kind.isFile) _keyTab: _key(clip),
      };
      final tab = tabs.containsKey(_tab) ? _tab : tabs.keys.first;
      return Column(
        children: [
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final name in tabs.keys)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      showCheckmark: false,
                      label: Text(name),
                      selected: tab == name,
                      onSelected: (_) => _show(name),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              key: ValueKey(tab),
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 16),
              children: tabs[tab]!,
            ),
          ),
        ],
      );
    },
  );

  static String _effectName(ClipProp p) => switch (p) {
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

  List<Widget> _effects(Clip clip) {
    final all = ClipProp.values.where((p) => p.isEffect);
    return [
      Wrap(
        spacing: 8,
        children: [
          for (final p in all)
            FilterChip(
              showCheckmark: false,
              label: Text(_effectName(p)),
              selected: clip.props.containsKey(p),
              onSelected: (on) => _set(clip, {p.name: on ? 0.5 : 0}),
            ),
        ],
      ),
      ..._amounts(clip, all),
    ];
  }

  static const _soundEffects = [
    ClipProp.sndClean,
    ClipProp.sndDuck,
    ClipProp.sndEcho,
    ClipProp.sndRoom,
    ClipProp.sndPhone,
    ClipProp.sndRobot,
  ];

  /// A slider for each effect that is on.
  List<Widget> _amounts(Clip clip, Iterable<ClipProp> effects) => [
    for (final p in effects)
      // At 0 the effect would be gone, and its slider too.
      if (clip.props.containsKey(p))
        _prop(clip, p, _effectName(p), _percent, min: 0.01),
  ];

  List<Widget> _drawing(Clip clip, Drawing drawing) {
    final first = drawing.strokes.first;
    return [
      ChoiceRow(label: 'Colour', [
        for (final color in swatchColors)
          ColorDot(
            label: 'Colour $color',
            color: color,
            selected: drawing.strokes.every((s) => s.color == color),
            onTap: () =>
                _c.edit('drawing_set', {'clipId': clip.id, 'color': color}),
          ),
      ]),
      _slider(
        'Thickness',
        first.width,
        0.002,
        0.05,
        (v) => '${(v * 1000).round()}',
        (v) => _c.edit('drawing_set', {
          'clipId': clip.id,
          'width': v,
        }, group: _group),
      ),
      _prop(clip, ClipProp.drawn, 'Drawn', _percent),
      Align(
        alignment: Alignment.centerLeft,
        child: FilterChip(
          label: const Text('Appear as if drawn'),
          selected: clip.prop(ClipProp.drawn).moves,
          onSelected: _c.drawOn,
        ),
      ),
    ];
  }

  Placement _place(Clip clip) => Placement.of(
    clip,
    _c.project.mediaById(clip.mediaId),
    _c.timeline,
    _c.position.value.clamp(clip.start, clip.end),
  );

  List<Widget> _mask(Clip clip) {
    final mask = clip.mask;
    void set(String shape, {bool? inverted}) => _c.edit('mask_set', {
      'clipId': clip.id,
      'shape': shape,
      'inverted': ?inverted,
    });
    Widget prop(
      ClipProp p,
      String label, {
      double min = 0,
      double max = 1,
      String Function(double) format = _percent,
    }) => _prop(clip, p, label, format, min: min, max: max);
    return [
      Wrap(
        spacing: 8,
        children: [
          for (final shape in [
            null,
            ...MaskShape.values.where((s) => s != MaskShape.free),
          ])
            ChoiceChip(
              label: Text(switch (shape) {
                null => 'None',
                MaskShape.line => 'Line',
                MaskShape.band => 'Band',
                MaskShape.circle => 'Circle',
                MaskShape.rectangle => 'Rectangle',
                MaskShape.free => 'Drawn',
              }),
              selected: mask?.shape == shape,
              onSelected: (_) => set(shape?.name ?? 'none'),
            ),
          // Words and drawings can have any size, so they have no picture to
          // draw on.
          if (clip.text == null && clip.drawing == null) ...[
            for (final tool in const [DrawTool.heart, DrawTool.star])
              ActionChip(
                label: Text(toolName(tool)),
                onPressed: () => _c.setMaskShape(clip, tool, _place(clip)),
              ),
            ValueListenableBuilder(
              valueListenable: _c.touch,
              builder: (_, touch, _) => ChoiceChip(
                avatar: const Icon(SceneIcons.draw, size: 18),
                label: const Text('Draw it'),
                showCheckmark: false,
                selected: touch == PreviewTouch.maskDraw,
                onSelected: (on) => _c.touch.value = on
                    ? PreviewTouch.maskDraw
                    : PreviewTouch.mask,
              ),
            ),
          ],
          if (mask != null)
            FilterChip(
              label: const Text('Show outside'),
              selected: mask.inverted,
              onSelected: (v) => set(mask.shape.name, inverted: v),
            ),
        ],
      ),
      ValueListenableBuilder(
        valueListenable: _c.touch,
        builder: (_, touch, _) => touch == PreviewTouch.maskDraw
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Draw around what you want to keep, on the picture above.',
                ),
              )
            : const SizedBox.shrink(),
      ),
      if (mask == null)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: Text(
            'A mask shows only a part of the clip. The tracks below show in '
            'the rest.',
          ),
        )
      else ...[
        prop(ClipProp.maskFeather, 'Soft edge'),
        if (mask.shape != MaskShape.line && mask.shape != MaskShape.band)
          prop(ClipProp.maskWidth, 'Width', max: 3),
        if (mask.shape != MaskShape.line)
          prop(ClipProp.maskHeight, 'Height', max: 3),
        if (mask.shape == MaskShape.rectangle)
          prop(ClipProp.maskRound, 'Corners'),
        prop(ClipProp.maskX, 'Left, right', min: -1),
        prop(ClipProp.maskY, 'Up, down', min: -1),
        prop(
          ClipProp.maskRotation,
          'Turn',
          min: -180,
          max: 180,
          format: (v) => '${v.round()}°',
        ),
      ],
    ];
  }

  List<Widget> _key(Clip clip) {
    final key = clip.key;
    void set(Map<String, Object?> values, {String? group}) =>
        _c.edit('key_set', {'clipId': clip.id, ...values}, group: group);
    Widget slider(String label, String name, double value) => _slider(
      label,
      value,
      0,
      1,
      _percent,
      (v) => set({name: v}, group: _group),
    );
    return [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Remove the background colour'),
        subtitle: const Text('Tap the background in the preview to pick it'),
        secondary: key == null
            ? null
            : CircleAvatar(
                radius: 14,
                backgroundColor: Color(
                  0xFF000000 | int.parse(key.color.substring(1), radix: 16),
                ),
              ),
        value: key != null,
        onChanged: (on) => set(on ? {} : {'color': 'none'}),
      ),
      if (key != null) ...[
        slider('Strength', 'strength', key.strength),
        slider('Soft edge', 'edge', key.edge),
        slider('Clean up', 'spill', key.spill),
      ],
    ];
  }

  void _set(Clip clip, Map<String, Object?> values, {String? group}) =>
      _c.edit('clip_set', {'clipId': clip.id, ...values}, group: group);

  Widget _crop(Clip clip, String label, double value, String key) => _slider(
    label,
    value,
    0,
    0.9,
    _percent,
    (v) => _set(clip, {key: v}, group: _group),
  );

  Widget _fade(Clip clip, String label, int ticks, String key, double max) =>
      _slider(
        label,
        ticks / ticksPerSecond,
        0,
        max < 5 ? max : 5,
        (v) => '${v.toStringAsFixed(1)} s',
        (v) => _set(clip, {
          key: _c.timeline.frameRate.nearestFrame((v * ticksPerSecond).round()),
        }, group: _group),
      );

  Widget _prop(
    Clip clip,
    ClipProp prop,
    String label,
    String Function(double) format, {
    double? min,
    double? max,
  }) {
    final here = _c.keyframeHere(prop);
    final value = clip.valueAt(prop, _c.position.value);
    return _slider(
      label,
      value,
      min ?? prop.min,
      max ?? prop.max,
      format,
      (v) => _c.setProps({prop: v}, group: _group),
      onReset: () => _set(clip, {prop.name: prop.initial}),
      trailing: IconButton(
        tooltip: here == null
            ? 'Add $label keyframe'
            : 'Delete $label keyframe',
        onPressed: () => _c.toggleKeyframe(prop),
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

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    String Function(double) format,
    void Function(double) onChanged, {
    VoidCallback? onReset,
    Widget? trailing,
  }) => SettingSlider(
    label: label,
    value: value,
    min: min,
    max: max,
    format: format,
    onStart: () => _group = randomId(),
    onChanged: onChanged,
    onReset: onReset,
    trailing: trailing,
  );
}
