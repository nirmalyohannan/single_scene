import 'dart:async';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../engine/media_engine.dart';
import '../smart/model_dialogs.dart';
import '../smart/smart_models.dart';
import '../widgets/scene_icons.dart';
import 'editor_controller.dart';
import 'improver.dart';
import 'work_on.dart';
import '../widgets/notice.dart';

/// Lets the next touch of the preview select an object.
Future<void> pickObject(BuildContext context, EditorController c) async {
  if (c.models.problem case final problem?) {
    return c.report(problem, NoticeKind.warning);
  }
  if (!await needModel(context, c.models, SmartModel.tracker)) return;
  if (context.mounted) c.touch.value = PreviewTouch.object;
}

/// The objects of the project that are known in the file of [clip].
Iterable<Finding> _known(EditorController c, Clip clip) =>
    c.objects.known(clip, FindingKind.object);

/// Selects the hair, skin or clothes of the people in the chosen clip.
Future<void> pickBody(
  BuildContext context,
  EditorController c,
  String part,
) async {
  if (c.models.problem case final problem?) {
    return c.report(problem, NoticeKind.warning);
  }
  final (track, clip) = c.selected ?? (null, null);
  if (track == null || clip == null) return;
  if (!await needModel(context, c.models, SmartModel.body)) return;
  if (!context.mounted) return;
  final group = randomId();
  final ids = await workOn(
    c,
    'Looking for hair, skin and clothes',
    () => c.objects.findBody(c.project, track, clip, group: group),
  );
  if (ids != null) _use(c, ids[part]!, group: group);
}

void _use(EditorController c, String objectId, {String? group}) {
  c.setShape({
    'shape': MaskShape.object.name,
    'objectId': objectId,
  }, group: group);
  c.touch.value = PreviewTouch.mask;
}

/// Makes sure that both models for removing objects are there.
Future<bool> canStartErasing(BuildContext context, EditorController c) async =>
    await needModel(context, c.models, SmartModel.tracker) &&
    context.mounted &&
    await needModel(context, c.models, SmartModel.eraser);

/// Takes an object out of the chosen clip.
class ErasePanel extends StatefulWidget {
  const ErasePanel({super.key, required this.controller});
  final EditorController controller;

  @override
  State<ErasePanel> createState() => _ErasePanelState();
}

class _ErasePanelState extends State<ErasePanel> {
  @override
  void initState() {
    super.initState();
    // The preview cannot rebuild while this is being built.
    scheduleMicrotask(() {
      if (mounted) widget.controller.useTouch(this, PreviewTouch.object);
    });
  }

  @override
  void dispose() {
    final c = widget.controller;
    scheduleMicrotask(() => c.releaseTouch(this));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (_, _) => ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: [
        ObjectTools(controller: widget.controller, erases: true),
        const SizedBox(height: 12),
        const Text(
          'What is behind it comes from other moments of the clip, and is '
          'made up where it is never seen. It works best when the camera '
          'stays or turns. A shadow has to be tapped too.',
        ),
      ],
    ),
  );
}

/// Selects an object by touches, then follows it through the clip.
class ObjectTools extends StatefulWidget {
  const ObjectTools({
    super.key,
    required this.controller,
    this.erases = false,
    this.use,
  });
  final EditorController controller;

  /// What is done with the object, instead of making it a shape. The group is
  /// that of the undo step.
  final Future<void> Function(Finding object, String group)? use;

  /// Whether the object is taken out, instead of becoming a shape.
  final bool erases;

  @override
  State<ObjectTools> createState() => _ObjectToolsState();
}

class _ObjectToolsState extends State<ObjectTools> {
  EditorController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(_c.engine.pause());
  }

  @override
  void dispose() {
    final objects = _c.objects;
    // The preview cannot rebuild while widgets are being removed.
    scheduleMicrotask(objects.close);
    super.dispose();
  }

  Future<void> _follow() async {
    final group = randomId();
    final id = await workOn(
      _c,
      'Following the object',
      () => _c.objects.follow(group: group),
    );
    if (id == null) return;
    final object = _c.project.findings.firstWhere((f) => f.id == id);
    if (widget.use case final use?) return use(object, group);
    if (!widget.erases) return _use(_c, id, group: group);
    await _erase(object, group: group);
  }

  Future<void> _erase(Finding object, {String? group}) async {
    if (!mounted) return;
    final done = await improveSelected(
      context,
      _c,
      Improvement.erase,
      'Removing the object',
      group: group,
      object: object,
    );
    if (done) {
      _c.report(
        '${object.name} is gone. Undo brings it back',
        NoticeKind.success,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final clip = _c.touched?.$2;
    if (clip == null) return const SizedBox.shrink();
    final still = _c.project.mediaById(clip.mediaId).kind == MediaKind.image;
    return ListenableBuilder(
      listenable: _c.objects,
      builder: (_, _) {
        final objects = _c.objects;
        final any = objects.touches.isNotEmpty;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                objects.busy
                    ? 'Looking…'
                    : !any
                    ? 'Tap the object on the picture above.'
                    : 'Red is selected. Tap again to add a missing part, or '
                          'choose "Leave out" and tap what does not belong.',
              ),
            ),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (any) ...[
                  FilledButton(
                    onPressed: objects.busy || objects.picture == null
                        ? null
                        : _follow,
                    child: Text(
                      widget.erases
                          ? 'Remove it'
                          : still
                          ? 'Use it'
                          : 'Follow it',
                    ),
                  ),
                  for (final (label, adds) in const [
                    ('Add', true),
                    ('Leave out', false),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      showCheckmark: false,
                      selected: objects.adds == adds,
                      onSelected: (_) => objects.adds = adds,
                    ),
                  ActionChip(
                    avatar: const Icon(SceneIcons.reset, size: 18),
                    label: const Text('Start again'),
                    onPressed: objects.reset,
                  ),
                ] else ...[
                  for (final f in _known(_c, clip))
                    ActionChip(
                      label: Text(widget.erases ? 'Remove ${f.name}' : f.name),
                      onPressed: () => switch (widget.use) {
                        final use? => use(f, randomId()),
                        null => widget.erases ? _erase(f) : _use(_c, f.id),
                      },
                    ),
                  if (!widget.erases && widget.use == null)
                    ActionChip(
                      avatar: const Icon(SceneIcons.back, size: 18),
                      label: const Text('Other shapes'),
                      onPressed: () => _c.touch.value = PreviewTouch.mask,
                    ),
                ],
              ],
            ),
          ],
        );
      },
    );
  }
}

/// Says what an object mask does, and when the object is not known everywhere.
class ObjectNote extends StatelessWidget {
  const ObjectNote({
    super.key,
    required this.controller,
    required this.clip,
    required this.mask,
  });
  final EditorController controller;
  final Clip clip;
  final Mask mask;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final found = c.project.findings.firstWhere((f) => f.id == mask.objectId);
    final whole = found.covers(clip, c.project.mediaById(clip.mediaId));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        whole
            ? found.kind == FindingKind.body
                  ? '${found.name} of the people, in every frame.'
                  : '${found.name}, followed in every frame. Tap "Object" to '
                        'choose another.'
            : 'The clip is longer now than when "${found.name}" was followed. '
                  '${found.kind == FindingKind.body ? 'Tap "${found.name}"' : 'Tap "Object" and select it'} '
                  'again to have it everywhere.',
      ),
    );
  }
}
