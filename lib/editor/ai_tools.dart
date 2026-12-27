import 'dart:async';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../widgets/scene_icons.dart';
import 'cut_out_sheet.dart';
import 'editor_controller.dart';
import 'improver.dart';
import 'object_tools.dart';
import 'tool_search.dart';

/// Why a tool cannot be used with the selected clip on this phone, in words
/// for the user, or null if it can. [videoOnly] tools need moving pictures,
/// and those with [model] a phone that can run it.
String? whyNot(
  EditorController c, {
  bool videoOnly = false,
  bool model = true,
}) {
  final (track, clip) = c.selected ?? (null, null);
  if (track == null || clip == null) return 'Select a clip first';
  final kind = c.project.mediaById(clip.mediaId).kind;
  final fits =
      track.kind == TrackKind.video &&
      (kind == MediaKind.video || kind == MediaKind.image && !videoOnly);
  if (!fits) return 'This is only for ${videoOnly ? '' : 'photos and '}videos';
  return model ? c.models.problem : null;
}

/// The tools that work with models. All are always there: those that cannot
/// be used now say why.
List<ToolItem> aiTools(
  BuildContext context,
  EditorController c, {
  required VoidCallback onBlur,
  required VoidCallback onErase,
}) {
  final clip = c.selected?.$2;
  final kind = clip == null ? null : c.project.mediaById(clip.mediaId).kind;
  void sheet(WidgetBuilder builder) => unawaited(
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: builder,
    ),
  );
  ToolItem tool(
    IconData icon,
    String label,
    String? problem,
    VoidCallback use,
  ) => ToolItem(icon, label, problem == null ? use : null, why: problem);
  return [
    tool(
      SceneIcons.people,
      'Cut out',
      whyNot(c, model: false) ??
          (clip!.isBuiltIn ? 'This is only for photos and videos' : null),
      () => sheet((_) => CutOutSheet(controller: c, page: context)),
    ),
    tool(SceneIcons.erase, 'Erase object', whyNot(c), () async {
      if (await canStartErasing(context, c)) onErase();
    }),
    tool(
      SceneIcons.focus,
      'Blur behind',
      // What was found before can always be changed.
      whyNot(c, model: clip?.depthId == null),
      onBlur,
    ),
    // Where a quick way needs no model, the sheet says what the other needs.
    for (final (icon, way, model) in [
      (SceneIcons.noise, ImproveTool.noise, kind != MediaKind.video),
      (SceneIcons.brighten, ImproveTool.light, true),
      (SceneIcons.haze, ImproveTool.haze, true),
      (SceneIcons.enlarge, ImproveTool.size, true),
      (SceneIcons.slow, ImproveTool.slow, false),
      (SceneIcons.voice, ImproveTool.speech, false),
      (SceneIcons.splitSound, ImproveTool.split, true),
    ])
      tool(
        icon,
        way == ImproveTool.slow ? 'Slow motion' : way.title,
        (way.isSound
                ? null
                : whyNot(
                    c,
                    model: false,
                    videoOnly: way == ImproveTool.slow,
                  )) ??
            way.problem(c) ??
            (model ? c.models.problem : null),
        () =>
            sheet((_) => ImproveSheet(controller: c, page: context, tool: way)),
      ),
  ];
}
