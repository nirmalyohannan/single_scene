import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../smart/model_dialogs.dart';
import '../smart/smart_models.dart';
import '../widgets/panel_tabs.dart';
import '../widgets/scene_icons.dart';
import 'cut_out_tools.dart';
import 'depth_tools.dart';
import 'editor_controller.dart';
import 'follow.dart';
import 'follow_panels.dart';
import 'improver.dart';
import 'object_tools.dart';
import 'touch_panel.dart';

/// The tools that work with models. All are always there: those that cannot
/// be used now say why.
enum AiTool {
  cutOut('Cut out', SceneIcons.people),
  erase(
    'Erase object',
    SceneIcons.erase,
    needs: [SmartModel.tracker, SmartModel.eraser],
    alone: true,
  ),
  steady('Stabilise', SceneIcons.steady, alone: true),
  // A place in the scene needs no model, so the panel asks for it.
  attach('Attach', SceneIcons.link),
  middle('Keep in middle', SceneIcons.middle, needs: [SmartModel.tracker]),
  hide(
    'Hide face',
    SceneIcons.hideObject,
    needs: [SmartModel.tracker],
    alone: true,
  ),
  blur('Blur behind', SceneIcons.focus, alone: true),
  noise('Less noise', SceneIcons.noise, way: ImproveTool.noise),
  light('Brighten', SceneIcons.brighten, way: ImproveTool.light),
  haze('Clear haze', SceneIcons.haze, way: ImproveTool.haze),
  size('Enlarge', SceneIcons.enlarge, way: ImproveTool.size),
  slow('Slow motion', SceneIcons.slow, way: ImproveTool.slow),
  speech('Clean speech', SceneIcons.voice, way: ImproveTool.speech),
  split('Split sounds', SceneIcons.splitSound, way: ImproveTool.split);

  const AiTool(
    this.label,
    this.icon, {
    this.needs = const [],
    this.alone = false,
    this.way,
  });
  final String label;
  final IconData icon;

  /// The models that must be there before it opens.
  final List<SmartModel> needs;

  /// Whether the pictures of all other clips are hidden meanwhile.
  final bool alone;

  /// For those that make a better copy.
  final ImproveTool? way;

  /// Why it cannot be used with the selected clip on this phone, in words for
  /// the user, or null if it can.
  String? problem(EditorController c) {
    final (track, clip) = c.selected ?? (null, null);
    if (track == null || clip == null) return 'Select a clip first';
    final kind = c.project.mediaById(clip.mediaId).kind;
    String? picture({bool videoOnly = false, bool model = true}) {
      final fits =
          track.kind == TrackKind.video &&
          (kind == MediaKind.video || kind == MediaKind.image && !videoOnly);
      if (!fits) {
        return 'This is only for ${videoOnly ? '' : 'photos and '}videos';
      }
      return model ? c.models.problem : null;
    }

    return switch (this) {
      cutOut =>
        picture(model: false) ??
            (clip.isBuiltIn ? 'This is only for photos and videos' : null),
      erase || hide => picture(),
      steady =>
        picture(videoOnly: true, model: false) ??
            (clip.freezeAt != null ? 'This clip stands still' : null),
      attach
          when track.kind != TrackKind.video || kind == MediaKind.adjustment =>
        'This is for text, stickers and pictures above a video',
      attach
          when Follower.below(c.project, c.timeline, clip, c.position.value) ==
              null =>
        'This is for text, stickers and pictures above a video. Move to '
            'where both are seen',
      attach => null,
      middle => picture(videoOnly: true),
      // What was found before can always be changed.
      blur => picture(model: clip.depthId == null),
      // Where a quick way needs no model, the panel says what the other needs.
      slow => picture(videoOnly: true, model: false) ?? way!.problem(c),
      speech => way!.problem(c),
      split => way!.problem(c) ?? c.models.problem,
      noise =>
        picture(model: false) ??
            way!.problem(c) ??
            (kind == MediaKind.video ? null : c.models.problem),
      light ||
      haze ||
      size => picture(model: false) ?? way!.problem(c) ?? c.models.problem,
    };
  }

  /// Asks for the models that are missing. Returns whether all are there.
  Future<bool> prepare(BuildContext context, EditorController c) async {
    for (final model in needs) {
      if (!context.mounted || !await needModel(context, c.models, model)) {
        return false;
      }
    }
    return true;
  }

  /// Whether it opens without asking or refusing.
  bool isReady(EditorController c) =>
      problem(c) == null && needs.every(c.models.has);
}

/// All [AiTool]s for the selected clip, each on a tab.
class AiPanel extends StatelessWidget {
  const AiPanel({
    super.key,
    required this.controller,
    required this.tool,
    required this.onTool,
  });
  final EditorController controller;

  /// Null if none can be used.
  final AiTool? tool;
  final ValueChanged<AiTool> onTool;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Column(
      children: [
        PanelTabs(
          tabs: {for (final t in AiTool.values) t: (t.icon, t.label)},
          chosen: tool,
          faded: {
            for (final t in AiTool.values)
              if (t.problem(c) != null) t,
          },
          onChosen: onTool,
        ),
        Expanded(
          child: switch (tool) {
            null => const _Note('None of these can be used with this clip.'),
            // Moving the playhead can help here, as its panel says.
            AiTool.attach => _panel(AiTool.attach),
            final tool => switch (tool.problem(c)) {
              null => _panel(tool),
              // Such as after enlarging, when it is large enough.
              final problem => _Note(problem),
            },
          },
        ),
      ],
    );
  }

  Widget _panel(AiTool tool) {
    final c = controller;
    Widget follow(FollowUse use) =>
        FollowPanel(key: ValueKey(use), controller: c, use: use);
    return switch (tool) {
      AiTool.cutOut => CutOutTools(controller: c),
      AiTool.erase => ErasePanel(controller: c),
      AiTool.steady => SteadyPanel(controller: c),
      AiTool.attach => follow(FollowUse.attach),
      AiTool.middle => follow(FollowUse.middle),
      AiTool.hide => follow(FollowUse.hide),
      AiTool.blur => TouchPanel(
        key: const ValueKey(AiTool.blur),
        controller: c,
        touch: PreviewTouch.focus,
        children: () => [const SizedBox(height: 8), DepthTools(controller: c)],
      ),
      _ => ImproveTools(key: ValueKey(tool), controller: c, tool: tool.way!),
    };
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}
