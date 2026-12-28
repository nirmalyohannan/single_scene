import 'dart:async';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../smart/model_dialogs.dart';
import '../smart/smart_models.dart';
import '../widgets/progress_dialog.dart';
import '../widgets/setting_slider.dart';
import 'editor_controller.dart';
import 'follow.dart';
import 'object_tools.dart';
import '../engine/media_engine.dart';

/// Makes the picture of a shaky camera calm.
class SteadyPanel extends StatefulWidget {
  const SteadyPanel({super.key, required this.controller});
  final EditorController controller;

  @override
  State<SteadyPanel> createState() => _SteadyPanelState();
}

class _SteadyPanelState extends State<SteadyPanel> {
  EditorController get _c => widget.controller;
  String? _group;

  /// How much larger the picture is, and for which setting.
  double? _zoom;
  String? _zoomOf;

  Future<void> _find() async {
    final (track, clip) = _c.selected ?? (null, null);
    if (track == null || clip == null) return;
    final timelineId = _c.timeline.id;
    final group = randomId();
    final id = await withProgress(
      context,
      _c.engine,
      'Following the camera',
      () => _c.objects.findCamera(_c.project, track, clip, group: group),
      say: _c.report,
    );
    if (id == null) return;
    _c.run([
      CommandCall('clip_steady', {
        'timelineId': timelineId,
        'clipId': clip.id,
        'cameraId': id,
      }),
    ], group: group);
  }

  Future<void> _measure(Clip clip) async {
    final steady = steadyOf(_c.project, clip);
    final key = '$steady';
    if (steady == null || key == _zoomOf) return;
    _zoomOf = key;
    try {
      final zoom = await _c.engine.steadyZoom(steady);
      if (mounted && key == _zoomOf) setState(() => _zoom = zoom);
    } on Exception catch (e) {
      if (!mounted || key != _zoomOf) return;
      _c.report('The movement of the camera cannot be read: $e');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _c,
    builder: (context, _) {
      final clip = _c.selected?.$2;
      if (clip == null) return const SizedBox.shrink();
      final steady = clip.steady;
      if (steady == null) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          children: [
            const Text(
              'Takes the shaking out of a handheld video. First this phone '
              'looks at how the camera moved. No new file is made, and the '
              'edges that move are cut off.',
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                onPressed: _find,
                child: const Text('Make it steady'),
              ),
            ),
          ],
        );
      }
      unawaited(_measure(clip));
      final whole = _c.project.findings
          .firstWhere((f) => f.id == steady.cameraId)
          .covers(clip, _c.project.mediaById(clip.mediaId));
      final cut = _zoom == null ? null : (100 * (1 - 1 / _zoom!)).ceil();
      void set(Map<String, Object?> values) =>
          _c.edit('clip_steady', {'clipId': clip.id, ...values}, group: _group);
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        children: [
          SettingSlider(
            label: 'Strength',
            value: steady.strength,
            min: 0,
            max: 1,
            format: (v) => '${(v * 100).round()}%',
            onStart: () => _group = randomId(),
            onChanged: (v) => set({'strength': v}),
            onReset: () => set({'strength': 0.5}),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Tripod'),
            subtitle: const Text(
              'Holds the picture still. Where the camera moved too far for '
              'that, it goes along gently',
            ),
            value: steady.still,
            onChanged: (on) {
              _group = null;
              set({'still': on});
            },
          ),
          if (cut != null)
            Text('Cuts off $cut% of the width and height at the edges.'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              ActionChip(
                label: const Text('As filmed'),
                onPressed: () =>
                    _c.edit('clip_steady', {'clipId': clip.id, 'off': true}),
              ),
              if (!whole)
                ActionChip(
                  label: const Text('Look at the new part of the clip too'),
                  onPressed: _find,
                ),
            ],
          ),
        ],
      );
    },
  );
}

/// What following something is for.
enum FollowUse {
  /// The selected text, sticker or clip goes with it.
  attach,

  /// The picture moves so that it stays in the middle.
  middle,

  /// It cannot be recognised.
  hide,
}

/// Makes sure that the model that follows objects is there.
Future<bool> canStartFollowing(BuildContext context, EditorController c) =>
    needModel(context, c.models, SmartModel.tracker);

/// Follows something in the video, for one of the [FollowUse]s.
class FollowPanel extends StatefulWidget {
  const FollowPanel({super.key, required this.controller, required this.use});
  final EditorController controller;
  final FollowUse use;

  @override
  State<FollowPanel> createState() => _FollowPanelState();
}

class _FollowPanelState extends State<FollowPanel> {
  EditorController get _c => widget.controller;

  /// To attach, one first chooses what to attach to.
  late var _picks = widget.use != FollowUse.attach;
  var _sized = false;
  var _closeness = 1.3;
  var _round = true;
  var _hiding = Hiding.blur;

  @override
  void initState() {
    super.initState();
    // The preview cannot rebuild while this is being built.
    scheduleMicrotask(() {
      if (!mounted) return;
      _c.touchesBelow = widget.use == FollowUse.attach;
      if (_picks) _c.useTouch(this, PreviewTouch.object);
    });
  }

  @override
  void dispose() {
    final c = _c;
    scheduleMicrotask(() {
      c
        ..releaseTouch(this)
        ..touchesBelow = false;
    });
    super.dispose();
  }

  Future<void> _pick() async {
    if (_c.models.problem case final problem?) return _c.report(problem);
    if (!await canStartFollowing(context, _c) || !mounted) return;
    _c.useTouch(this, PreviewTouch.object);
    setState(() => _picks = true);
  }

  Follower get _follower => Follower(_c.engine, _c.project, _c.timeline);

  /// Runs what [work] returns as part of the undo step [group].
  Future<void> _do(
    String title,
    String group,
    Future<List<CommandCall>> Function() work,
    String done,
  ) async {
    final edits = await withProgress(
      context,
      _c.engine,
      title,
      work,
      say: _c.report,
    );
    if (edits != null && _c.run(edits, group: group) != null) _c.report(done);
  }

  Future<void> _attachToScene() async {
    final over = _c.selected?.$2;
    final (track, clip) = _c.touched ?? (null, null);
    if (over == null || track == null || clip == null) return;
    final at = _c.position.value;
    final group = randomId();
    await _do('Following the camera', group, () async {
      final id = await _c.objects.findCamera(
        _c.project,
        track,
        clip,
        group: group,
      );
      return _follower.attachToScene(
        over,
        clip,
        _c.project.findings.firstWhere((f) => f.id == id),
        at: at,
      );
    }, 'It stays at this place of the scene now');
  }

  Future<void> _use(Finding object, String group) async {
    final clip = _c.selected?.$2;
    final below = _c.touched?.$2;
    if (clip == null || below == null || !mounted) return;
    final at = _c.position.value;
    final name = object.name;
    switch (widget.use) {
      case FollowUse.attach:
        await _do(
          'Attaching',
          group,
          () => _follower.attachToObject(
            clip,
            below,
            object,
            at: at,
            sized: _sized,
          ),
          'It goes along with $name now. Undo takes that back',
        );
      case FollowUse.middle:
        await _do(
          'Moving the picture',
          group,
          () => _follower.keepInMiddle(clip, object, closeness: _closeness),
          '$name stays in the middle now, as far as the picture reaches',
        );
      case FollowUse.hide:
        await _do(
          'Hiding it',
          group,
          () => hideObject(
            _c,
            _c.timeline.id,
            clip.id,
            object,
            round: _round,
            hiding: _hiding,
            group: group,
          ),
          '$name is hidden. Play the whole clip once to check it. "Selection" '
              'changes how it looks',
        );
    }
  }

  Widget _choices<T>(
    List<(String, T)> choices,
    T now,
    ValueChanged<T> onChoose,
  ) => Wrap(
    spacing: 8,
    children: [
      for (final (label, value) in choices)
        ChoiceChip(
          label: Text(label),
          showCheckmark: false,
          selected: value == now,
          onSelected: (_) => setState(() => onChoose(value)),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_c, _c.position]),
    builder: (context, _) {
      final below = _c.touched?.$2;
      if (widget.use == FollowUse.attach && below == null) {
        return const Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'There is no video below this clip here. Move to a moment where '
            'there is one.',
          ),
        );
      }
      final isVideo =
          below != null &&
          _c.project.mediaById(below.mediaId).kind == MediaKind.video;
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        children: [
          ...switch (widget.use) {
            FollowUse.attach when !_picks => [
              const Text(
                'Put it where it should be at this moment. Then choose what '
                'it goes along with:',
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton(
                    onPressed: _pick,
                    child: const Text('Something that moves'),
                  ),
                  FilledButton.tonal(
                    onPressed: isVideo ? _attachToScene : null,
                    child: const Text('A place in the scene'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'A place in the scene is for walls, streets or the sky: it '
                'stays there while the camera moves.',
              ),
            ],
            FollowUse.attach => [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Size changes too'),
                subtitle: const Text('It grows when the object comes nearer'),
                value: _sized,
                onChanged: (on) => setState(() => _sized = on),
              ),
            ],
            FollowUse.middle => [
              _choices(
                const [('Wide', 1.0), ('Closer', 1.3), ('Very close', 1.7)],
                _closeness,
                (v) => _closeness = v,
              ),
              const Text(
                'A wide picture only has room to move if the video has '
                'another shape than the frame.',
              ),
            ],
            FollowUse.hide => [
              _choices(
                const [('Blur', Hiding.blur), ('Pixels', Hiding.pixels)],
                _hiding,
                (v) => _hiding = v,
              ),
              _choices(
                const [
                  ('Round, for faces', true),
                  ('Square, for signs', false),
                ],
                _round,
                (v) => _round = v,
              ),
            ],
          },
          if (_picks) ObjectTools(controller: _c, use: _use),
        ],
      );
    },
  );
}

/// Makes an area over [object] and returns the edits that let it follow.
Future<List<CommandCall>> hideObject(
  EditorController c,
  String timelineId,
  String clipId,
  Finding object, {
  required bool round,
  required Hiding hiding,
  required String group,
}) async {
  Timeline timeline() =>
      c.project.timelines.firstWhere((t) => t.id == timelineId);
  Clip clip() =>
      [for (final t in timeline().tracks) ...t.clips]
          .firstWhere((x) => x.id == clipId);
  final before = Follower(c.engine, c.project, timeline());
  // An area is only made when it is known where it goes.
  final test = await before.coverPath(clip(), 'new', object);
  final made = c.editor.apply([
    before.cover(clip(), round: round, hiding: hiding),
  ], group: group);
  final id = made.createdIds.single;
  return [
    for (final call in test)
      CommandCall(call.name, {...call.args, 'areaId': id}),
  ];
}
