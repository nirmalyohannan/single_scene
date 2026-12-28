import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../editor/editor_controller.dart';
import '../editor/scopes_sheet.dart';
import '../engine/samples.dart';
import '../widgets/name_dialog.dart';
import '../widgets/sample_card.dart';
import '../widgets/scene_icons.dart';
import '../widgets/panel_tabs.dart';
import '../widgets/setting_slider.dart';
import 'color_wheel.dart';
import 'curve_editor.dart';
import 'looks.dart';

enum _Tab { looks, luts, log, light, color, hues, wheels, curves, range }

/// Colour controls of the selected clip, or of an area of it, shown below the preview.
class GradePanel extends StatefulWidget {
  const GradePanel({super.key, required this.controller});
  final EditorController controller;

  @override
  State<GradePanel> createState() => _GradePanelState();
}

class _GradePanelState extends State<GradePanel> {
  static const _tabs = {
    _Tab.looks: (SceneIcons.filters, 'Filters'),
    _Tab.luts: (SceneIcons.lut, 'LUT'),
    _Tab.log: (SceneIcons.log, 'Log'),
    _Tab.light: (SceneIcons.brighten, 'Light'),
    _Tab.color: (SceneIcons.tint, 'Colour'),
    _Tab.hues: (SceneIcons.hues, 'Hues'),
    _Tab.wheels: (SceneIcons.wheels, 'Wheels'),
    _Tab.curves: (SceneIcons.curve, 'Curves'),
    _Tab.range: (SceneIcons.pickColour, 'Only some colours'),
  };
  static const _light = {
    GradeProp.exposure: 'Exposure',
    GradeProp.contrast: 'Contrast',
    GradeProp.highlights: 'Highlights',
    GradeProp.shadows: 'Shadows',
    GradeProp.whites: 'Whites',
    GradeProp.blacks: 'Blacks',
    GradeProp.brightness: 'Brightness',
  };
  static const _color = {
    GradeProp.temperature: 'Warmth',
    GradeProp.tint: 'Tint',
    GradeProp.saturation: 'Saturation',
    GradeProp.vibrance: 'Vibrance',
    GradeProp.fade: 'Fade',
    GradeProp.sharpen: 'Sharpen',
    GradeProp.denoise: 'Denoise',
    GradeProp.vignette: 'Vignette',
  };
  static const _bandColors = {
    HueBand.red: Colors.red,
    HueBand.orange: Colors.orange,
    HueBand.yellow: Colors.yellow,
    HueBand.green: Colors.green,
    HueBand.aqua: Colors.cyan,
    HueBand.blue: Colors.blue,
    HueBand.purple: Colors.deepPurpleAccent,
    HueBand.magenta: Colors.pinkAccent,
  };
  static const _channelColors = {
    CurveChannel.master: Colors.white,
    CurveChannel.red: Colors.redAccent,
    CurveChannel.green: Colors.greenAccent,
    CurveChannel.blue: Colors.lightBlueAccent,
  };

  var _tab = _Tab.looks;
  var _band = HueBand.red;
  var _channel = CurveChannel.master;

  /// One drag is one undo step.
  var _group = randomId();

  EditorController get _c => widget.controller;
  void _start() => _group = randomId();

  void _open(_Tab tab) {
    setState(() => _tab = tab);
    final range = tab == _Tab.range;
    if (range) return _c.useTouch(this, PreviewTouch.rangeColor);
    _c.releaseTouch(this);
    _c.showRange = false;
  }

  @override
  void dispose() {
    // The preview cannot rebuild while widgets are being removed.
    final c = _c;
    scheduleMicrotask(() {
      c.releaseTouch(this);
      c.showRange = false;
    });
    super.dispose();
  }

  static String _percent(double v) => '${(v * 100).round()}';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_c, _c.samples]),
    builder: (context, _) {
      final clip = _c.edited;
      if (clip == null) {
        return const Center(child: Text('Select a clip to grade it'));
      }
      final grade = clip.grade;
      return Column(
        children: [
          _actions(grade),
          PanelTabs(
            tabs: {
              for (final MapEntry(key: tab, :value) in _tabs.entries)
                // A file is log as a whole.
                if (tab != _Tab.log || _c.area == null) tab: value,
            },
            chosen: _tab,
            onChosen: _open,
          ),
          Expanded(
            child: switch (_tab) {
              _Tab.looks => _looks(grade),
              _Tab.luts => _luts(grade),
              _Tab.log => _log(),
              _Tab.light => _props(grade, _light),
              _Tab.color => _props(grade, _color),
              _Tab.hues => _hues(grade),
              _Tab.wheels => _wheels(grade),
              _Tab.curves => _curves(grade),
              _Tab.range => _range(grade),
            },
          ),
        ],
      );
    },
  );

  Widget _actions(Grade grade) => Row(
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      Expanded(
        child: Listener(
          onPointerDown: (_) => _c.showOriginal(true),
          onPointerUp: (_) => _c.showOriginal(false),
          onPointerCancel: (_) => _c.showOriginal(false),
          child: const Tooltip(
            message:
                'Shows the picture without colour changes while you hold it',
            triggerMode: TooltipTriggerMode.manual,
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Row(
                spacing: 6,
                children: [
                  Icon(SceneIcons.show, size: 18),
                  Flexible(
                    child: Text(
                      'Hold to see the original',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      IconButton(
        tooltip: 'Scopes',
        onPressed: () => showScopes(context, _c),
        icon: const Icon(SceneIcons.scopes),
      ),
      if (_c.area == null)
        IconButton(
          tooltip: 'Use on all clips',
          onPressed: () => _c.editGrade('grade_copy'),
          icon: const Icon(SceneIcons.applyToAll),
        ),
      IconButton(
        tooltip: 'Remove the grade',
        onPressed: grade.isNone && grade.range == null
            ? null
            : () => _c.editGrade('grade_reset'),
        icon: const Icon(SceneIcons.reset),
      ),
    ],
  );

  SampleCard _card(Look look, Grade grade, {VoidCallback? onDelete}) {
    // How strong it is does not make it another one.
    String colours(Grade g) =>
        jsonEncode(g.withStrength(1).withRange(null).toJson());
    return SampleCard(
      look.name,
      picture: _c.samples.look(look.grade),
      selected: colours(look.grade) == colours(grade),
      onTap: () => _c.applyLook(look.grade),
      onDelete: onDelete,
    );
  }

  void _choosePhoto() => showModalBottomSheet<void>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              'The clip gets the light and colours of a photo you choose. '
              'You can change every slider afterwards.',
            ),
          ),
          for (final (icon, label, files) in const [
            (SceneIcons.gallery, 'Gallery', false),
            (SceneIcons.files, 'Files', true),
          ])
            ListTile(
              leading: Icon(icon),
              title: Text(label),
              onTap: () {
                Navigator.pop(sheet);
                unawaited(_c.matchPhoto(fromFiles: files));
              },
            ),
        ],
      ),
    ),
  );

  Widget _looks(Grade grade) => ListView(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
    children: packed([
      SampleCards([
        SampleCard(
          'Original',
          selected: grade.isNone,
          onTap: () => _c.applyLook(Grade.none),
        ),
        if (_c.area == null &&
            _c.project.mediaById(_c.selected!.$2.mediaId).kind.isFile) ...[
          SampleCard.action('Auto', SceneIcons.auto, onTap: _c.autoCorrect),
          SampleCard.action(
            _c.matching ? 'Matching…' : 'Match a photo',
            SceneIcons.media,
            faded: _c.matching,
            onTap: _choosePhoto,
          ),
          if (_c.stylePhoto case final photo?)
            SampleCard(
              'Same photo',
              picture: photo.picture,
              onTap: () => _c.matchStyleOf(photo),
            ),
        ],
        for (final look in builtInLooks) _card(look, grade),
        for (final look in _c.savedLooks)
          _card(look, grade, onDelete: () => _c.deleteLook(look)),
        if (!grade.isNone)
          SampleCard.action(
            'Save this',
            SceneIcons.save,
            onTap: () async {
              final name = await showNameDialog(
                context,
                title: 'Save this grade',
              );
              if (name != null) await _c.saveLook(Look(name, grade));
            },
          ),
      ]),
      if (!grade.isNone)
        SettingSlider(
          label: 'Strength',
          value: grade.strength,
          min: 0,
          max: 1,
          format: _percent,
          onStart: _start,
          normal: 1,
          onChanged: (v) => _c.editGrade('grade_set', {'strength': v}, _group),
        ),
    ]),
  );

  Widget _luts(Grade grade) {
    final use = grade.lut;
    void set(String? id, {double? strength, bool? first, String? group}) =>
        _c.editGrade('grade_set_lut', {
          'lutId': ?id,
          'strength': strength ?? use?.strength ?? 1,
          'first': first ?? use?.first ?? false,
        }, group);
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      children: packed([
        SampleCards([
          SampleCard('None', selected: use == null, onTap: () => set(null)),
          for (final lut in _c.project.luts)
            SampleCard(
              lut.name,
              picture: _c.samples.look(
                Grade(lut: LutUse(lut.id)),
                _c.project.luts,
              ),
              selected: use?.lutId == lut.id,
              onTap: () => set(lut.id),
            ),
          SampleCard.action(
            'Add .cube file',
            SceneIcons.add,
            onTap: _c.importLut,
          ),
        ]),
        if (use != null) ...[
          SettingSlider(
            label: 'Strength',
            value: use.strength,
            min: 0,
            max: 1,
            format: _percent,
            onStart: _start,
            normal: 1,
            onChanged: (v) => set(use.lutId, strength: v, group: _group),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Before other changes'),
            subtitle: const Text('For tables that convert log footage'),
            value: use.first,
            onChanged: (v) => set(use.lutId, first: v),
          ),
        ],
      ]),
    );
  }

  /// How the file was recorded: the first step before any grading.
  Widget _log() {
    final media = _c.project.mediaById(_c.selected!.$2.mediaId);
    if (media.kind != MediaKind.video && media.kind != MediaKind.image) {
      return const Center(child: Text('Only for footage from a camera'));
    }
    if (media.isHdr) {
      return const Center(child: Text('This is HDR video, not log'));
    }
    final others = _c.project.media.where((m) => m.kind == MediaKind.video);
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      children: [
        const Text('Flat, grey footage needs the format it was recorded in'),
        const SizedBox(height: 8),
        SampleCards([
          SampleCard(
            'Normal video',
            note: 'Not log',
            selected: media.log == null,
            onTap: () => _c.setLog(null),
          ),
          for (final log in CameraLog.values)
            if (log.label.split(' (') case [final name, ...final makers])
              SampleCard(
                name,
                note: makers.firstOrNull?.replaceAll(')', '') ?? 'iPhone',
                asset: Samples.logPhoto(log),
                selected: media.log == log,
                onTap: () => _c.setLog(log),
              ),
        ]),
        if (others.length > 1)
          Align(
            alignment: Alignment.centerLeft,
            child: ActionChip(
              avatar: const Icon(SceneIcons.applyToAll, size: 18),
              label: const Text('Same for all videos'),
              onPressed: () => _c.setLog(media.log, everywhere: true),
            ),
          ),
      ],
    );
  }

  Widget _props(Grade grade, Map<GradeProp, String> labels) => ListView(
    key: ValueKey(_tab),
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
    children: packed([
      for (final MapEntry(key: p, value: label) in labels.entries)
        SettingSlider(
          label: label,
          value: grade[p],
          min: p.min,
          max: p.max,
          format: p == GradeProp.exposure
              ? (v) => v.toStringAsFixed(1)
              : _percent,
          onStart: _start,
          normal: 0,
          onChanged: (v) => _c.editGrade('grade_set', {p.name: v}, _group),
        ),
    ]),
  );

  Widget _hues(Grade grade) {
    final value = grade.hsl[_band] ?? const Hsl();
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      children: packed([
        Row(
          children: [
            for (final MapEntry(key: band, value: color) in _bandColors.entries)
              Expanded(
                child: IconButton(
                  tooltip: band.name,
                  isSelected: _band == band,
                  onPressed: () => setState(() => _band = band),
                  icon: Icon(
                    _band == band
                        ? SceneIcons.chosenDot
                        : grade.hsl.containsKey(band)
                        ? SceneIcons.changedDot
                        : SceneIcons.dot,
                    color: color,
                  ),
                ),
              ),
          ],
        ),
        for (final (label, key, v) in [
          ('Hue', 'hue', value.hue),
          ('Saturation', 'saturation', value.saturation),
          ('Luminance', 'luminance', value.luminance),
        ])
          SettingSlider(
            label: label,
            value: v,
            min: -1,
            max: 1,
            format: _percent,
            onStart: _start,
            normal: 0,
            onChanged: (v) => _c.editGrade('grade_set_hsl', {
              'band': _band.name,
              key: v,
            }, _group),
          ),
      ]),
    );
  }

  Widget _range(Grade grade) {
    final range = grade.range;
    void set(Map<String, Object?> args, [String? group]) =>
        _c.editGrade('grade_set_range', args, group);
    if (range == null) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Touch a colour in the picture, such as skin or sky. The grade '
            'then changes only that colour.',
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: ActionChip(
              label: const Text('Choose by brightness'),
              onPressed: () => set({'lightTo': 0.5}),
            ),
          ),
        ],
      );
    }
    final every = range.hueWidth >= 180;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      children: packed([
        Wrap(
          spacing: 8,
          children: [
            FilterChip(
              label: const Text('Show the range'),
              selected: _c.showRange,
              onSelected: (v) => _c.showRange = v,
            ),
            FilterChip(
              label: const Text('All but these'),
              selected: range.invert,
              onSelected: (v) => set({'invert': v}),
            ),
            ActionChip(
              label: const Text('All colours'),
              onPressed: () {
                _c.showRange = false;
                set({'remove': true});
              },
            ),
          ],
        ),
        for (final (label, key, value, low, high, normal) in [
          (
            'Light from',
            'lightFrom',
            range.lightFrom,
            0.0,
            range.lightTo - 0.01,
            0.0,
          ),
          (
            'Light to',
            'lightTo',
            range.lightTo,
            range.lightFrom + 0.01,
            1.0,
            1.0,
          ),
          if (!every) ('Hue', 'hue', range.hue, 0.0, 360.0, null),
          ('Hue width', 'hueWidth', range.hueWidth, 1.0, 180.0, 180.0),
          ('Saturation', 'saturationFrom', range.saturationFrom, 0.0, 1.0, 0.0),
          ('Softness', 'softness', range.softness, 0.0, 1.0, 0.3),
        ])
          SettingSlider(
            label: label,
            value: value.clamp(low, high),
            min: low,
            max: high,
            format: high > 1 ? (v) => '${v.round()}°' : _percent,
            onStart: _start,
            normal: normal,
            onChanged: (v) => set({key: v}, _group),
          ),
      ]),
    );
  }

  Widget _wheels(Grade grade) => ListView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
    children: [
      for (final (wheel, label) in const [
        (Wheel.lift, 'Shadows'),
        (Wheel.gamma, 'Midtones'),
        (Wheel.gain, 'Highlights'),
        (Wheel.offset, 'Everything'),
      ])
        Padding(
          padding: const EdgeInsets.only(right: 20),
          child: ColorWheel(
            label: label,
            value: grade.wheels[wheel] ?? const Rgb(),
            onStart: _start,
            onChanged: (v) => _c.editGrade('grade_set_wheel', {
              'wheel': wheel.name,
              'red': v.red,
              'green': v.green,
              'blue': v.blue,
            }, _group),
          ),
        ),
    ],
  );

  Widget _curves(Grade grade) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    child: Row(
      children: [
        Column(
          children: [
            for (final MapEntry(key: channel, value: color)
                in _channelColors.entries)
              IconButton(
                tooltip: '${channel.name} curve',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _channel = channel),
                icon: Icon(
                  _channel == channel
                      ? SceneIcons.chosenDot
                      : grade.curves.containsKey(channel)
                      ? SceneIcons.changedDot
                      : SceneIcons.dot,
                  color: color,
                ),
              ),
          ],
        ),
        const SizedBox(width: 8),
        Expanded(
          child: CurveEditor(
            key: ValueKey(_channel),
            points: grade.curves[_channel] ?? straightCurve,
            color: _channelColors[_channel]!,
            onStart: _start,
            onChanged: (points) => _c.editGrade('grade_set_curve', {
              'channel': _channel.name,
              'points': [
                for (final (x, y) in points) [x, y],
              ],
            }, _group),
          ),
        ),
        IconButton(
          tooltip: 'Reset this curve',
          onPressed: grade.curves.containsKey(_channel)
              ? () => _c.editGrade('grade_set_curve', {
                  'channel': _channel.name,
                  'points': const <Object?>[],
                })
              : null,
          icon: const Icon(SceneIcons.reset),
        ),
      ],
    ),
  );
}
