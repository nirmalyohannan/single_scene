import 'package:flutter/material.dart' hide Easing;
import 'package:scene_core/scene_core.dart';

import 'editor_controller.dart';
import 'speed_sheet.dart';

/// Every setting of the selected clip, shown below the preview.
class ClipPanel extends StatefulWidget {
  const ClipPanel({super.key, required this.controller});
  final EditorController controller;

  @override
  State<ClipPanel> createState() => _ClipPanelState();
}

class _ClipPanelState extends State<ClipPanel> {
  /// One drag of a slider is one undo step.
  var _group = randomId();
  var _tab = 'Picture';

  EditorController get _c => widget.controller;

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
      final seconds = clip.duration / ticksPerSecond;
      final tabs = <String, List<Widget>>{
        if (picture)
          'Picture': [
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
            Wrap(
              spacing: 8,
              children: [
                ActionChip(
                  label: const Text('Fit'),
                  onPressed: () => _c.fit(cover: false),
                ),
                ActionChip(
                  label: const Text('Fill'),
                  onPressed: () => _c.fit(cover: true),
                ),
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
            Wrap(
              spacing: 8,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.show_chart, size: 18),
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
                    avatar: const Icon(Icons.ac_unit, size: 18),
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
            _prop(clip, ClipProp.volume, 'Volume', _percent, max: 2),
            _fade(clip, 'Fade in', clip.fadeIn, 'fadeInFrames', seconds),
            _fade(clip, 'Fade out', clip.fadeOut, 'fadeOutFrames', seconds),
            if (picture)
              Align(
                alignment: Alignment.centerLeft,
                child: ActionChip(
                  avatar: const Icon(Icons.graphic_eq, size: 18),
                  label: const Text('Extract sound'),
                  onPressed: () =>
                      _c.edit('clip_extract_audio', {'clipId': clip.id}),
                ),
              ),
          ],
        if (picture)
          'Crop': [
            _crop(clip, 'Crop left', clip.crop.left, 'cropLeft'),
            _crop(clip, 'Crop right', clip.crop.right, 'cropRight'),
            _crop(clip, 'Crop top', clip.crop.top, 'cropTop'),
            _crop(clip, 'Crop bottom', clip.crop.bottom, 'cropBottom'),
          ],
      };
      final tab = tabs.containsKey(_tab) ? _tab : tabs.keys.first;
      return Column(
        children: [
          SegmentedButton<String>(
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: [
              for (final name in tabs.keys)
                ButtonSegment(value: name, label: Text(name)),
            ],
            selected: {tab},
            onSelectionChanged: (v) => setState(() => _tab = v.single),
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
          here == null ? Icons.diamond_outlined : Icons.diamond,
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
  }) => SizedBox(
    height: 44,
    child: Row(
      children: [
        SizedBox(
          width: 84,
          child: GestureDetector(onDoubleTap: onReset, child: Text(label)),
        ),
        Expanded(
          child: Slider(
            label: label,
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChangeStart: (_) => _group = randomId(),
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 52,
          child: Text(format(value), textAlign: TextAlign.end),
        ),
        SizedBox(width: 44, child: trailing),
      ],
    ),
  );
}
