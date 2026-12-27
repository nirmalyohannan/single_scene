import 'dart:async';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../smart/model_dialogs.dart';
import '../smart/smart_models.dart';
import '../widgets/progress_dialog.dart';
import '../widgets/scene_icons.dart';
import 'editor_controller.dart';

/// Lets the next touch of the preview select an object.
Future<void> pickObject(BuildContext context, EditorController c) async {
  if (!await needModel(context, c.models, SmartModel.tracker)) return;
  if (context.mounted) c.touch.value = PreviewTouch.object;
}

/// The objects of the project that are known in the file of [clip].
Iterable<Finding> _known(EditorController c, Clip clip) =>
    c.project.findings.where(
      (f) =>
          f.kind == FindingKind.object &&
          f.mediaId == clip.mediaId &&
          f.covers(clip, c.project.mediaById(clip.mediaId)),
    );

void _use(EditorController c, String objectId, {String? group}) {
  c.setShape({
    'shape': MaskShape.object.name,
    'objectId': objectId,
  }, group: group);
  c.touch.value = PreviewTouch.mask;
}

/// Selects an object by touches, then follows it through the clip.
class ObjectTools extends StatefulWidget {
  const ObjectTools({super.key, required this.controller});
  final EditorController controller;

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
    final id = await withProgress(
      context,
      _c.engine,
      'Following the object',
      () => _c.objects.follow(group: group),
      say: _c.report,
    );
    if (id != null) _use(_c, id, group: group);
  }

  @override
  Widget build(BuildContext context) {
    final clip = _c.selected?.$2;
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
                    child: Text(still ? 'Use it' : 'Follow it'),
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
                      label: Text(f.name),
                      onPressed: () => _use(_c, f.id),
                    ),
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
            ? '${found.name}, followed in every frame. Tap "Object" to choose '
                  'another.'
            : 'The clip is longer now than when "${found.name}" was followed. '
                  'Tap "Object" and select it again to have it everywhere.',
      ),
    );
  }
}
