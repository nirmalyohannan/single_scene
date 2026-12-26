import 'dart:async';

import 'package:flutter/material.dart';
import 'package:scene_bridge/client.dart';
import 'package:scene_core/scene_core.dart';

import '../ai/ai_session.dart';
import '../ai/chat_page.dart';
import '../data/project_store.dart';
import '../engine/media_engine.dart';
import '../widgets/name_dialog.dart';
import '../grading/grade_panel.dart';
import 'clip_panel.dart';
import 'draw_panel.dart';
import '../audio/audio_source.dart';
import '../audio/find_sound_page.dart';
import '../audio/youtube.dart';
import '../theme.dart';
import 'editor_controller.dart';
import 'editor_layout.dart';
import 'export_sheet.dart';
import 'format_sheet.dart';
import 'preview_view.dart';
import 'silence_sheet.dart';
import 'sounds_sheet.dart';
import 'speech_sheet.dart';
import 'sticker_sheet.dart';
import 'text_panel.dart';
import 'timeline_view.dart';
import 'tool_search.dart';

class EditorPage extends StatefulWidget {
  const EditorPage({
    super.key,
    required this.project,
    required this.store,
    required this.engine,
    required this.ai,
  });

  final AiSession ai;
  final Project project;
  final ProjectStore store;
  final MediaEngine engine;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage>
    with SingleTickerProviderStateMixin {
  late final EditorController _c;
  late final AppLifecycleListener _lifecycle;
  var _exporting = false;

  /// 1 when the picture fills the screen.
  late final AnimationController _large =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 320),
      )..addStatusListener((status) {
        // Not during the animation, where it would cost frames. Its status is
        // "completed" at both ends.
        if (!status.isAnimating) unawaited(_c.showLarge(_large.value == 1));
        setState(() {});
      });
  _Panel? _panel;
  late final StreamSubscription<String> _messages;

  @override
  void initState() {
    super.initState();
    // The AI may still be working on it.
    final open = widget.ai.controllerFor(widget.project.id);
    _c = open ?? EditorController(widget.project, widget.store, widget.engine);
    if (open == null) unawaited(_c.restoreHistory());
    _lifecycle = AppLifecycleListener(
      onHide: () => unawaited(_c.suspend()),
      onShow: () {
        if (!_exporting) unawaited(_c.resume());
        _c.cameBack();
      },
    );
    _messages = _c.messages.listen((text) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    });
    unawaited(_c.resume());
    unawaited(_c.loadSpeechLanguages());
  }

  @override
  void dispose() {
    _large.dispose();
    _lifecycle.dispose();
    unawaited(_messages.cancel());
    widget.ai.release(_c);
    super.dispose();
  }

  bool get _mayGrow => _c.timeline.duration > 0 && _c.sketch.value == null;

  void _setLarge(bool on) {
    if (on && !_mayGrow) return;
    unawaited(_large.animateTo(on ? 1 : 0, curve: Curves.easeOutCubic));
  }

  void _drag(double down) {
    if (_mayGrow) _large.value += down / 280;
  }

  void _dragEnd(double speed) {
    if (_large.value == 0 || _large.value == 1) return;
    _setLarge(speed.abs() > 300 ? speed > 0 : _large.value > 0.5);
  }

  Future<void> _export() async {
    // Decoders are limited, so the preview gives its own back first.
    _exporting = true;
    await _c.suspend();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      isScrollControlled: true,
      enableDrag: false,
      showDragHandle: false,
      builder: (_) => ExportSheet(
        engine: widget.engine,
        project: _c.project,
        timeline: _c.timeline,
      ),
    );
    _exporting = false;
    if (mounted) await _c.resume();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _c,
    builder: (context, _) => PopScope(
      canPop: _large.value == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _setLarge(false);
      },
      child: Scaffold(
        body: EditorLayout(
          large: _large,
          header: _Header(
            large: _large,
            title: _c.project.name,
            onChat: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => ChatPage(session: widget.ai, controller: _c),
              ),
            ),
            onExport: _c.timeline.duration == 0 ? null : _export,
          ),
          tabs: _TimelineTabs(controller: _c),
          preview: PreviewView(
            controller: _c,
            large: _large.value > 0,
            onLarge: () => _setLarge(true),
            onDrag: _drag,
            onDragEnd: _dragEnd,
          ),
          controls: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onVerticalDragUpdate: (d) => _drag(d.delta.dy),
            onVerticalDragEnd: (d) => _dragEnd(d.velocity.pixelsPerSecond.dy),
            child: _Transport(
              controller: _c,
              large: _large,
              onEdit: () => _setLarge(false),
            ),
          ),
          panel: _c.sketch.value != null
              ? DrawPanel(controller: _c)
              : switch (_c.selected == null ? null : _panel) {
                  _Panel.adjust => ClipPanel(controller: _c),
                  _Panel.grade => GradePanel(controller: _c),
                  _Panel.text => TextPanel(controller: _c),
                  null => TimelineView(controller: _c),
                },
          tools: _c.sketch.value != null
              ? null
              : SafeArea(
                  top: false,
                  child: _Tools(
                    controller: _c,
                    panel: _panel,
                    onPanel: (panel) => setState(() => _panel = panel),
                    pairing: () => widget.ai.pairing,
                  ),
                ),
          strip: TimelineView(controller: _c, strip: true),
        ),
      ),
    ),
  );
}

/// Only the export button stays over a large picture.
class _Header extends StatelessWidget {
  const _Header({
    required this.large,
    required this.title,
    required this.onChat,
    required this.onExport,
  });
  final Animation<double> large;
  final String title;
  final VoidCallback onChat;
  final VoidCallback? onExport;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: AnimatedBuilder(
          animation: large,
          builder: (_, child) =>
              FadedPart(opacity: 1 - large.value * 2, child: child!),
          child: Row(
            children: [
              const BackButton(),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'AI chat',
                onPressed: onChat,
                icon: const Icon(Icons.auto_awesome_outlined),
              ),
            ],
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: FilledButton(onPressed: onExport, child: const Text('Export')),
      ),
    ],
  );
}

class _TimelineTabs extends StatelessWidget {
  const _TimelineTabs({required this.controller});
  final EditorController controller;

  Future<void> _rename(BuildContext context, Timeline timeline) async {
    final name = await showNameDialog(
      context,
      title: 'Rename timeline',
      initial: timeline.name,
    );
    if (name != null) {
      controller.run([
        CommandCall('timeline_rename', {
          'timelineId': timeline.id,
          'name': name,
        }),
      ]);
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 44,
    child: Row(
      children: [
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(left: 12),
            children: [
              for (final t in controller.project.timelines)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onLongPressStart: (_) => controller.compare(t.id),
                    onLongPressEnd: (_) => controller.compare(null),
                    onLongPressCancel: () => controller.compare(null),
                    child: ChoiceChip(
                      label: Text(t.name),
                      showCheckmark: false,
                      selected: t.id == controller.shown.id,
                      onSelected: (_) => controller.openTimeline(t.id),
                    ),
                  ),
                ),
            ],
          ),
        ),
        PopupMenuButton<VoidCallback>(
          tooltip: 'Timelines',
          icon: const Icon(Icons.add_to_photos_outlined),
          onSelected: (action) => action(),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: () => controller.addTimeline(clone: true),
              child: const Text('Clone this timeline'),
            ),
            PopupMenuItem(
              value: () => controller.addTimeline(clone: false),
              child: const Text('New empty timeline'),
            ),
            if (controller.project.timelines.length > 1)
              PopupMenuItem(
                value: () => controller.report(
                  'Hold the name of another timeline to see it at the same '
                  'moment',
                ),
                child: const Text('Compare timelines'),
              ),
            PopupMenuItem(
              value: () => _rename(context, controller.timeline),
              child: const Text('Rename'),
            ),
            PopupMenuItem(
              value: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => FormatSheet(controller: controller),
              ),
              child: const Text('Shape, frame rate and HDR'),
            ),
            CheckedPopupMenuItem(
              value: controller.toggleGuides,
              checked: controller.guides,
              child: const Text('Guide lines'),
            ),
            CheckedPopupMenuItem(
              value: controller.toggleFrames,
              checked: controller.showsFrames,
              child: const Text('Count in frames'),
            ),
            // Only on phones with a speech model of their own.
            if (controller.speechLanguages.isNotEmpty)
              PopupMenuItem(
                value: () => showModalBottomSheet<void>(
                  context: context,
                  builder: (_) => SpeechSheet(controller: controller),
                ),
                child: const Text('Captions from speech'),
              ),
            PopupMenuItem(
              value: controller.importSubtitles,
              child: const Text('Add captions from a file'),
            ),
            PopupMenuItem(
              value: controller.exportSubtitles,
              child: const Text('Save captions as a file'),
            ),
            if (controller.timeline != controller.project.timelines.first)
              PopupMenuItem(
                value: () => controller.moveTimeline(-1),
                child: const Text('Move left'),
              ),
            if (controller.timeline != controller.project.timelines.last)
              PopupMenuItem(
                value: () => controller.moveTimeline(1),
                child: const Text('Move right'),
              ),
            PopupMenuItem(
              enabled: controller.project.timelines.length > 1,
              value: () => controller.edit('timeline_delete', const {}),
              child: const Text('Delete this timeline'),
            ),
          ],
        ),
      ],
    ),
  );
}

class _Transport extends StatelessWidget {
  const _Transport({
    required this.controller,
    required this.large,
    required this.onEdit,
  });
  final EditorController controller;
  final Animation<double> large;

  /// Goes back from a large picture.
  final VoidCallback onEdit;

  String _format(int ticks) {
    if (controller.showsFrames) {
      return '${controller.timeline.frameRate.floorFrame(ticks)}';
    }
    final tenths = ticks * 10 ~/ ticksPerSecond;
    final seconds = '${tenths ~/ 10 % 60}'.padLeft(2, '0');
    return '${tenths ~/ 600}:$seconds.${tenths % 10}';
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: large,
    builder: (context, _) {
      final t = large.value;
      Widget usual(Widget child) => FadedPart(opacity: 1 - t * 2, child: child);
      return DecoratedBox(
        // White buttons would be lost on a bright picture.
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.transparent,
              Colors.black.withValues(alpha: 0.6 * t),
            ],
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: controller.playing ? 'Pause' : 'Play',
                  onPressed: controller.timeline.duration == 0
                      ? null
                      : controller.togglePlay,
                  icon: Icon(
                    controller.playing ? Icons.pause : Icons.play_arrow,
                  ),
                ),
                Expanded(
                  child: usual(
                    ValueListenableBuilder(
                      valueListenable: controller.position,
                      builder: (_, ticks, _) => Text(
                        '${_format(ticks)} / '
                        '${_format(controller.timeline.duration)}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
                usual(
                  IconButton(
                    tooltip: controller.linked
                        ? 'Other tracks follow the main track'
                        : 'Other tracks stay in place',
                    onPressed: controller.toggleLinked,
                    isSelected: controller.linked,
                    icon: Icon(controller.linked ? Icons.link : Icons.link_off),
                  ),
                ),
                usual(
                  IconButton(
                    tooltip: controller.snapping
                        ? 'Snapping on'
                        : 'Snapping off',
                    onPressed: controller.toggleSnapping,
                    isSelected: controller.snapping,
                    icon: Icon(
                      Icons.align_horizontal_center,
                      color: controller.snapping ? null : SceneColors.muted,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Undo',
                  onPressed: controller.editor.canUndo ? controller.undo : null,
                  icon: const Icon(Icons.undo),
                ),
                IconButton(
                  tooltip: 'Redo',
                  onPressed: controller.editor.canRedo ? controller.redo : null,
                  icon: const Icon(Icons.redo),
                ),
              ],
            ),
            if (t > 0)
              FadedPart(
                opacity: t * 2 - 1,
                child: TextButton(
                  onPressed: onEdit,
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.keyboard_arrow_up, size: 20),
                      Text('Edit', style: TextStyle(height: 1)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// What is shown in place of the timeline.
enum _Panel { adjust, grade, text }

class _Tools extends StatelessWidget {
  const _Tools({
    required this.controller,
    required this.panel,
    required this.onPanel,
    required this.pairing,
  });

  /// The computer that is paired now, if any.
  final Pairing? Function() pairing;
  final EditorController controller;
  final _Panel? panel;
  final ValueChanged<_Panel?> onPanel;

  Future<void> _addText(BuildContext context) async {
    final words = await showNameDialog(context, title: 'Text', lines: 4);
    if (words == null) return;
    controller.addText(words);
    onPanel(_Panel.text);
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final selected = c.selected;
    if (c.marked case final marked?) {
      final any = marked.isNotEmpty;
      return SizedBox(
        height: 68,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            _Tool(Icons.close, '${marked.length} selected', c.stopMarking),
            _Tool(
              Icons.control_point_duplicate,
              'Duplicate',
              any ? () => c.editMarked('clip_duplicate') : null,
            ),
            _Tool(
              Icons.volume_off_outlined,
              'Silence',
              any ? () => c.editMarked('clip_set', {'volume': 0}) : null,
            ),
            _Tool(
              Icons.delete_outline,
              'Delete',
              any ? () => c.editMarked('clip_delete') : null,
            ),
          ],
        ),
      );
    }
    final hasClips = c.timeline.duration > 0;
    final usual = [
      ToolItem(Icons.content_cut, 'Split', hasClips ? c.split : null),
      if (selected case (final track, final clip)) ...[
        if (panel != null)
          ToolItem(
            Icons.view_timeline_outlined,
            'Timeline',
            () => onPanel(null),
          ),
        if (panel != _Panel.text && clip.text != null)
          ToolItem(Icons.text_fields, 'Edit text', () => onPanel(_Panel.text)),
        if (panel != _Panel.adjust)
          ToolItem(Icons.tune, 'Adjust', () => onPanel(_Panel.adjust)),
        if (panel != _Panel.grade && track.kind == TrackKind.video)
          ToolItem(
            Icons.palette_outlined,
            'Colour',
            () => onPanel(_Panel.grade),
          ),
        if (c.ripples(track))
          ToolItem(Icons.layers_outlined, 'Overlay', c.moveToOverlay),
        if (c.selectedSounds) ...[
          if (c.selectedHasBeats)
            ToolItem(Icons.music_off_outlined, 'Clear beats', c.clearBeats)
          else
            ToolItem(
              Icons.graphic_eq,
              c.listening ? 'Listening…' : 'Beats',
              c.listening ? null : c.markBeats,
              id: 'Beats',
            ),
          ToolItem(
            Icons.voice_over_off_outlined,
            'Cut silences',
            () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => SilenceSheet(controller: c, clip: clip),
            ),
          ),
        ],
        if (c.selectedNested case final inside?)
          ToolItem(Icons.open_in_new, 'Open', () => c.openTimeline(inside.id)),
        ToolItem(Icons.copy_outlined, 'Copy', c.copy),
        ToolItem(
          Icons.control_point_duplicate,
          'Duplicate',
          () => c.edit('clip_duplicate', {'clipId': clip.id}),
        ),
        ToolItem(
          Icons.delete_outline,
          'Delete',
          () => c.edit('clip_delete', {
            'clipId': clip.id,
            'ripple': c.ripples(track),
          }),
        ),
      ],
      ToolItem(
        Icons.add_photo_alternate_outlined,
        c.importing ? 'Adding…' : 'Media',
        c.importing ? null : c.importMedia,
        id: 'Media',
      ),
      ToolItem(
        Icons.photo_camera_outlined,
        'Camera',
        c.importing
            ? null
            : () => showModalBottomSheet<void>(
                context: context,
                builder: (sheet) => SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (icon, label, video) in const [
                        (Icons.videocam_outlined, 'Record a video', true),
                        (Icons.photo_camera_outlined, 'Take a photo', false),
                      ])
                        ListTile(
                          leading: Icon(icon),
                          title: Text(label),
                          onTap: () {
                            Navigator.pop(sheet);
                            c.openCamera(video: video);
                          },
                        ),
                    ],
                  ),
                ),
              ),
      ),
      ToolItem(
        Icons.folder_open_outlined,
        'Files',
        c.importing ? null : c.importFiles,
      ),
      c.recording
          ? ToolItem(
              Icons.stop_circle_outlined,
              'Stop',
              c.stopVoice,
              id: 'Voice',
            )
          : ToolItem(Icons.mic_none, 'Voice', c.startVoice),
      ToolItem(
        Icons.library_music_outlined,
        'Sounds',
        () => showModalBottomSheet<void>(
          context: context,
          builder: (_) => SoundsSheet(controller: c),
        ),
      ),
      ToolItem(
        Icons.travel_explore,
        'YouTube',
        () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => FindSoundPage(
              controller: c,
              source: YouTube(YouTubeOnPhone(), switch (pairing()) {
                null => null,
                final p => YouTubeOnComputer(p),
              }),
            ),
          ),
        ),
      ),
      if (c.nestable.isNotEmpty)
        ToolItem(
          Icons.account_tree_outlined,
          'Add timeline',
          () => showModalBottomSheet<void>(
            context: context,
            builder: (sheet) => SafeArea(
              child: ListView(
                shrinkWrap: true,
                children: [
                  const ListTile(
                    title: Text('Show another timeline in this one'),
                    subtitle: Text('Later changes to it appear here too'),
                  ),
                  for (final t in c.nestable)
                    ListTile(
                      leading: const Icon(Icons.view_timeline_outlined),
                      title: Text(t.name),
                      onTap: () {
                        Navigator.pop(sheet);
                        c.nest(t);
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      ToolItem(Icons.title, 'Text', hasClips ? () => _addText(context) : null),
      ToolItem(Icons.brush_outlined, 'Draw', hasClips ? c.startDrawing : null),
      ToolItem(
        Icons.emoji_emotions_outlined,
        'Stickers',
        hasClips
            ? () => showModalBottomSheet<void>(
                context: context,
                builder: (_) => StickerSheet(controller: c),
              )
            : null,
      ),
      ToolItem(
        Icons.filter_b_and_w_outlined,
        'Colour layer',
        hasClips
            ? () {
                c.addColorLayer();
                onPanel(_Panel.grade);
              }
            : null,
      ),
      if (c.canPaste) ToolItem(Icons.content_paste, 'Paste', c.paste),
      if (hasClips) ...[
        ToolItem(Icons.checklist, 'Select', c.startMarking),
        ToolItem(Icons.bookmark_add_outlined, 'Marker', c.addMarker),
      ],
    ];
    final tools = arranged(usual, c.toolOrder, (t) => t.id);
    return SizedBox(
      height: 68,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final tool in tools) _Tool(tool.icon, tool.label, tool.onTap),
          _Tool(
            Icons.search,
            'Find tool',
            () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => ToolSearch(
                tools: tools,
                // Tools that are not shown now keep their places.
                onOrder: (ids) => c.saveToolOrder([
                  ...arranged(c.toolOrder, ids, (id) => id),
                  for (final id in ids)
                    if (!c.toolOrder.contains(id)) id,
                ]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 76,
    child: TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(padding: EdgeInsets.zero),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: onTap == null ? null : SceneColors.muted,
            ),
          ),
        ],
      ),
    ),
  );
}
