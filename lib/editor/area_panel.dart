import 'dart:async';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../grading/grade_panel.dart';
import '../widgets/scene_icons.dart';
import 'editor_controller.dart';
import 'mask_controls.dart';

enum _Tab { area, colour, effects }

/// Chooses parts of the selected clip and gives them colours and effects.
class AreaPanel extends StatefulWidget {
  const AreaPanel({super.key, required this.controller});
  final EditorController controller;

  @override
  State<AreaPanel> createState() => _AreaPanelState();
}

class _AreaPanelState extends State<AreaPanel> {
  var _tab = _Tab.area;

  /// Whether the area is shown in red. Until chosen, as long as it changes
  /// nothing and could not be seen otherwise.
  bool? _red;

  EditorController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    // The preview cannot rebuild while this is being built.
    scheduleMicrotask(() {
      if (!mounted) return;
      _c
        ..openAreas()
        ..useTouch(this, PreviewTouch.mask)
        ..addListener(_showArea);
      _showArea();
    });
  }

  @override
  void dispose() {
    final c = _c..removeListener(_showArea);
    // The preview cannot rebuild while widgets are being removed.
    scheduleMicrotask(() {
      c.closeAreas();
      c.areaEdge = false;
      c.releaseTouch(this);
    });
    super.dispose();
  }

  bool _isRed(Area area) =>
      _red ?? area.grade.isNone && !area.props.keys.any((p) => p.isEffect);

  void _showArea() {
    final area = _c.area;
    final placing = area != null && _tab == _Tab.area;
    _c
      ..areaEdge = placing
      ..tintedArea = placing && _isRed(area) ? area.id : null;
  }

  void _show(_Tab tab) {
    setState(() => _tab = tab);
    _c.useTouch(this, PreviewTouch.mask);
    _showArea();
  }

  void _choose(String? id) {
    _red = null;
    _c.chooseArea(id);
    _show(_Tab.area);
  }

  /// With a number if there are several of a kind.
  String _name(Clip clip, Area area) {
    String nameOf(Mask mask) => bodyPart(_c.project, mask) ?? shapeName(mask);
    final name = nameOf(area.mask);
    final same = [
      for (final a in clip.areas)
        if (nameOf(a.mask) == name) a.id,
    ];
    return same.length < 2 ? name : '$name ${same.indexOf(area.id) + 1}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_c, _c.position]),
    builder: (context, _) {
      final (track, clip) = _c.selected ?? (null, null);
      if (track == null || clip == null) {
        return const Center(child: Text('Select a clip first'));
      }
      if (clip.isBuiltIn || track.kind != TrackKind.video) {
        return const Center(
          child: Text('Selections are for videos and photos'),
        );
      }
      final area = _c.area;
      return Column(
        children: [
          if (clip.areas.isNotEmpty)
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  _menu(clip, area),
                  if (area != null)
                    for (final tab in _Tab.values)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: ChoiceChip(
                          showCheckmark: false,
                          label: Text(switch (tab) {
                            _Tab.area => 'Area',
                            _Tab.colour => 'Colour',
                            _Tab.effects => 'Effects',
                          }),
                          selected: _tab == tab,
                          onSelected: (_) => _show(tab),
                        ),
                      ),
                ],
              ),
            ),
          Expanded(
            child: area != null && _tab == _Tab.colour
                ? GradePanel(key: ValueKey(area.id), controller: _c)
                : ListView(
                    key: ValueKey((area?.id, _tab)),
                    padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
                    children: area == null
                        ? _new()
                        : _tab == _Tab.area
                        ? _place(area)
                        : _effects(area),
                  ),
          ),
        ],
      );
    },
  );

  Widget _menu(Clip clip, Area? area) => PopupMenuButton<VoidCallback>(
    tooltip: 'Selections',
    onSelected: (action) => action(),
    itemBuilder: (_) => [
      for (final a in clip.areas)
        CheckedPopupMenuItem(
          value: () => _choose(a.id),
          checked: a.id == area?.id,
          child: Text(_name(clip, a)),
        ),
      if (clip.areas.length < Area.most)
        PopupMenuItem(
          value: () => _choose(null),
          child: const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(SceneIcons.add),
            title: Text('New selection'),
          ),
        ),
      if (area != null)
        PopupMenuItem(
          value: _c.deleteArea,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(SceneIcons.delete),
            title: Text('Delete ${_name(clip, area)}'),
          ),
        ),
    ],
    child: Chip(
      avatar: const Icon(SceneIcons.selection, size: 18),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Text(area == null ? 'New selection' : _name(clip, area)),
          const Icon(SceneIcons.down, size: 14),
        ],
      ),
    ),
  );

  List<Widget> _new() => [
    const Text(
      'Select a part of the picture. Colours and effects then change only '
      'there.',
    ),
    const SizedBox(height: 8),
    ShapeChips(controller: _c, clip: _c.edited!),
  ];

  List<Widget> _place(Area area) => [
    ShapeChips(
      controller: _c,
      clip: _c.edited!,
      first: [
        FilterChip(
          label: const Text('Show it in red'),
          selected: _isRed(area),
          onSelected: (on) {
            setState(() => _red = on);
            _showArea();
          },
        ),
      ],
    ),
    if (area.mask.shape == MaskShape.people)
      Text(
        area.mask.inverted
            ? 'Everything but the people, found again in every frame.'
            : 'The people, found again in every frame.',
      )
    else
      ...maskSliders(_c, area.mask),
  ];

  List<Widget> _effects(Area area) {
    final all = ClipProp.values.where((p) => p.isEffect && Area.has(p));
    return [
      Wrap(
        spacing: 8,
        children: [
          for (final p in all)
            FilterChip(
              showCheckmark: false,
              label: Text(effectName(p)),
              selected: area.props.containsKey(p),
              onSelected: (on) => _c.fixProp(p, on ? 0.5 : 0),
            ),
        ],
      ),
      for (final p in all)
        // At 0 the effect would be gone, and its slider too.
        if (area.props.containsKey(p))
          PropSlider(
            key: ValueKey(p),
            controller: _c,
            prop: p,
            label: effectName(p),
            min: 0.01,
          ),
    ];
  }
}
