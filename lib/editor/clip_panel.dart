import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart' hide Easing;
import 'package:scene_core/scene_core.dart';

import '../widgets/colour_row.dart';
import '../widgets/sample_card.dart';
import '../widgets/scene_icons.dart';
import '../widgets/panel_tabs.dart';
import '../widgets/setting_slider.dart';
import 'editor_controller.dart';
import 'volume_graph.dart';
import 'improver.dart';
import 'depth_tools.dart';
import 'mask_controls.dart';
import 'speed_sheet.dart';
import 'timeline_math.dart';
import '../widgets/notice.dart';

/// Every setting of the selected clip, shown below the preview.
class ClipPanel extends StatefulWidget {
  const ClipPanel({super.key, required this.controller, this.tab = ''});
  final EditorController controller;

  /// What to show first.
  final String tab;
  static const maskTab = 'Mask';
  static const edgesTab = 'In and out';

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
  static const _edgesTab = ClipPanel.edgesTab;
  static const _tiltTab = 'Perspective';
  static const _blurTab = 'Background blur';
  static const _keyTab = 'Green screen';

  static const _icons = {
    'Drawing': SceneIcons.draw,
    'Picture': SceneIcons.picture,
    _tiltTab: SceneIcons.perspective,
    _edgesTab: SceneIcons.transition,
    'Speed': SceneIcons.speed,
    'Volume': SceneIcons.volumeLine,
    'Sound': SceneIcons.sound,
    'Crop': SceneIcons.crop,
    'Effects': SceneIcons.effects,
    _maskTab: SceneIcons.mask,
    _blurTab: SceneIcons.focus,
    _keyTab: SceneIcons.greenScreen,
  };

  void _show(String tab) {
    setState(() => _tab = tab);
    _c.useTouch(this, switch (tab) {
      _maskTab => PreviewTouch.mask,
      _keyTab => PreviewTouch.keyColor,
      _blurTab => PreviewTouch.focus,
      _ => PreviewTouch.clip,
    });
  }

  @override
  void dispose() {
    // The preview cannot rebuild while widgets are being removed.
    final c = _c;
    scheduleMicrotask(() => c.releaseTouch(this));
    super.dispose();
  }

  static String _percent(double v) => '${(v * 100).round()}%';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_c, _c.position, _c.samples]),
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
              _prop(
                clip,
                ClipProp.rotation,
                'Turn',
                (v) => '${v.round()}°',
                min: -180,
                max: 180,
              ),
              _prop(clip, ClipProp.x, 'Left, right', _percent, min: -1, max: 1),
              _prop(clip, ClipProp.y, 'Up, down', _percent, min: -1, max: 1),
            ],
            _prop(clip, ClipProp.opacity, 'Opacity', _percent),
            if (!clip.isBuiltIn)
              _prop(clip, ClipProp.corners, 'Round corners', _percent),
            if (_c.easingHere case final easing?)
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('From this keyframe'),
                  for (final e in Easing.values)
                    ChoiceChip(
                      label: Text(easingName(e)),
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
                  if (!layer)
                    SampleCards(label: 'Mix with what is below', [
                      for (final blend in Blend.values)
                        SampleCard(
                          blend.label,
                          picture: _c.samples.blend(blend),
                          selected: clip.blend == blend,
                          onTap: () => _set(clip, {'blend': blend.name}),
                        ),
                    ]),
                ],
              ),
          ],
        if (picture && !layer) ...{
          _tiltTab: _tilt(clip),
          _edgesTab: _edges(track, clip),
        },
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
              normal: 1,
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
                    // There are two ways, each with its own advantages.
                    onSelected: (v) {
                      final problem = ImproveTool.slow.problem(_c);
                      if (!v && problem != null) {
                        return _set(clip, {'smooth': false});
                      }
                      if (problem != null) {
                        return _c.report(problem, NoticeKind.warning);
                      }
                      showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        builder: (_) => SafeArea(
                          child: ImproveTools(
                            controller: _c,
                            page: context,
                            tool: ImproveTool.slow,
                          ),
                        ),
                      );
                    },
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
          'Volume': [
            VolumeGraph(
              key: ValueKey(clip.id),
              controller: _c,
              clip: clip,
              media: media,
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
                      label: Text(effectName(p)),
                      selected: clip.props.containsKey(p),
                      onSelected: _c.listening
                          ? null
                          : (on) => on && p == ClipProp.sndClean
                                ? _c.cleanSound()
                                : _set(clip, {p.name: on ? _soundAmount : 0}),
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
        if (picture && !clip.isBuiltIn) _blurTab: [DepthTools(controller: _c)],
        if (picture && media.kind.isFile) _keyTab: _key(clip),
      };
      final tab = tabs.containsKey(_tab) ? _tab : tabs.keys.first;
      return Column(
        children: [
          PanelTabs(
            tabs: {for (final name in tabs.keys) name: (_icons[name]!, name)},
            chosen: tab,
            onChosen: _show,
          ),
          Expanded(
            child: ListView(
              key: ValueKey(tab),
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
              children: packed(tabs[tab]!),
            ),
          ),
        ],
      );
    },
  );

  List<Widget> _tilt(Clip clip) {
    Widget degrees(ClipProp prop, String label, double most) =>
        _prop(clip, prop, label, (v) => '${v.round()}°', min: -most, max: most);
    return [
      degrees(ClipProp.tiltX, 'Lean back', 80),
      degrees(ClipProp.tiltY, 'Turn away', 80),
      degrees(ClipProp.skewX, 'Slant', 45),
      degrees(ClipProp.skewY, 'Slope', 45),
      _prop(clip, ClipProp.perspective, 'Depth', _percent),
      Align(
        alignment: Alignment.centerLeft,
        child: ActionChip(
          avatar: const Icon(SceneIcons.undo, size: 18),
          label: const Text('Make it flat'),
          onPressed: clip.props.keys.any((p) => p.isTilt)
              ? () => _set(clip, {
                  for (final p in ClipProp.values)
                    if (p.isTilt) p.name: p.initial,
                })
              : null,
        ),
      ),
    ];
  }

  /// How the clip appears and leaves on its own.
  List<Widget> _edges(Track track, Clip clip) {
    final i = track.clips.indexWhere((c) => c.id == clip.id);
    final real = track.edgesOf(i);
    void set(Map<String, Object?> values, {String? group}) =>
        _c.edit('clip_set_edges', {'clipId': clip.id, ...values}, group: group);
    return [
      if (clip.text != null)
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: Text('"Edit text" has more ways for words to come and go.'),
        ),
      for (final (key, label, edge, shown, leaving) in [
        ('intro', 'Appears', clip.intro, real.intro, false),
        ('outro', 'Leaves', clip.outro, real.outro, true),
      ]) ...[
        SampleCards(label: label, [
          for (final kind in [null, ...TransitionKind.edges])
            SampleCard(
              kind?.edgeLabel ?? 'None',
              film: () => _c.samples.edge(kind, leaving: leaving),
              selected: edge?.kind == kind,
              onTap: () {
                set({key: kind?.name ?? 'none'});
                if (kind != null) _c.playEdge(clip.id, leaving: leaving);
              },
            ),
        ]),
        if (edge != null)
          _slider(
            leaving ? 'Leaving takes' : 'Appearing takes',
            edge.duration / ticksPerSecond,
            0.1,
            3,
            (v) => '${v.toStringAsFixed(1)} s',
            (v) => set({
              '${key}Frames': max(
                1,
                _c.timeline.frameRate.nearestFrame(
                  (v * ticksPerSecond).round(),
                ),
              ),
            }, group: _group),
            normal: 0.5,
          ),
        if (edge != null && shown == 0)
          Text(
            leaving
                ? 'The transition to the next clip replaces this.'
                : 'The transition from the clip before replaces this.',
          ),
      ],
    ];
  }

  List<Widget> _effects(Clip clip) {
    final all = ClipProp.values.where((p) => p.isEffect);
    return [
      effectCards(
        _c.samples,
        all,
        clip.props,
        (p, on) => _set(clip, {p.name: on ? 0.5 : 0}),
      ),
      ..._amounts(clip, all),
    ];
  }

  /// How strong a sound effect is at first.
  static const _soundAmount = 0.6;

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
        _prop(
          clip,
          p,
          effectName(p),
          _percent,
          min: 0.01,
          normal: p.isSound ? _soundAmount : 0.5,
        ),
  ];

  List<Widget> _drawing(Clip clip, Drawing drawing) {
    final first = drawing.strokes.first;
    return [
      ColourRow(
        label: 'Colour',
        value: first.color,
        onPick: (color, group) => _c.edit('drawing_set', {
          'clipId': clip.id,
          'color': color,
        }, group: group),
      ),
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
        normal: EditorController.usualDrawWidth,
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

  List<Widget> _mask(Clip clip) {
    final mask = clip.mask;
    return [
      ShapeChips(controller: _c, clip: clip),
      if (mask == null)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: Text(
            'A mask shows only a part of the clip. The tracks below show in '
            'the rest. To change the colours of a part, use "Selection".',
          ),
        )
      else
        ...maskSliders(_c, mask),
    ];
  }

  List<Widget> _key(Clip clip) {
    final key = clip.key;
    void set(Map<String, Object?> values, {String? group}) =>
        _c.edit('key_set', {'clipId': clip.id, ...values}, group: group);
    const usual = ChromaKey('#000000');
    Widget slider(String label, String name, double value, double normal) =>
        _slider(
          label,
          value,
          0,
          1,
          _percent,
          (v) => set({name: v}, group: _group),
          normal: normal,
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
        slider('Strength', 'strength', key.strength, usual.strength),
        slider('Soft edge', 'edge', key.edge, usual.edge),
        slider('Clean up', 'spill', key.spill, usual.spill),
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
    normal: 0,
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
        normal: 0,
      );

  Widget _prop(
    Clip clip,
    ClipProp prop,
    String label,
    String Function(double) format, {
    double? min,
    double? max,
    double? normal,
  }) => PropSlider(
    controller: _c,
    prop: prop,
    label: label,
    format: format,
    min: min,
    max: max,
    normal: normal,
  );

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    String Function(double) format,
    void Function(double) onChanged, {
    double? normal,
  }) => SettingSlider(
    label: label,
    value: value,
    min: min,
    max: max,
    format: format,
    onStart: () => _group = randomId(),
    onChanged: onChanged,
    normal: normal,
  );
}
