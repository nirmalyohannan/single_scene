import 'dart:async';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../ai/ai_session.dart';
import '../ai/chat_page.dart';
import '../data/project_store.dart';
import '../engine/media_engine.dart';
import '../widgets/name_dialog.dart';
import 'editor_controller.dart';
import 'export_sheet.dart';
import 'format_sheet.dart';
import 'timeline_view.dart';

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

class _EditorPageState extends State<EditorPage> {
  late final EditorController _c;
  late final AppLifecycleListener _lifecycle;
  var _exporting = false;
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
      },
    );
    _messages = _c.messages.listen((text) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    });
    unawaited(_c.resume());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_messages.cancel());
    widget.ai.release(_c);
    super.dispose();
  }

  Future<void> _export() async {
    // Decoders are limited, so the preview gives its own back first.
    _exporting = true;
    await _c.suspend();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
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
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        title: Text(_c.project.name),
        actions: [
          IconButton(
            tooltip: 'AI chat',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => ChatPage(session: widget.ai, controller: _c),
              ),
            ),
            icon: const Icon(Icons.auto_awesome_outlined),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed: _c.timeline.duration == 0 ? null : _export,
              child: const Text('Export'),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          _TimelineTabs(controller: _c),
          Expanded(flex: 5, child: _Preview(controller: _c)),
          _Transport(controller: _c),
          Expanded(flex: 4, child: TimelineView(controller: _c)),
          SafeArea(top: false, child: _Tools(controller: _c)),
        ],
      ),
    ),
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
                  child: ChoiceChip(
                    label: Text(t.name),
                    showCheckmark: false,
                    selected: t.id == controller.timeline.id,
                    onSelected: (_) => controller.openTimeline(t.id),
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
            PopupMenuItem(
              value: () => _rename(context, controller.timeline),
              child: const Text('Rename'),
            ),
            PopupMenuItem(
              value: () => showModalBottomSheet<void>(
                context: context,
                builder: (_) => FormatSheet(controller: controller),
              ),
              child: const Text('Shape and frame rate'),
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
              value: () => controller.edit('timeline_delete'),
              child: const Text('Delete this timeline'),
            ),
          ],
        ),
      ],
    ),
  );
}

class _Preview extends StatelessWidget {
  const _Preview({required this.controller});
  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    final texture = controller.textureId;
    final timeline = controller.timeline;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Center(
        child: AspectRatio(
          aspectRatio: timeline.width / timeline.height,
          child: ColoredBox(
            color: Colors.black,
            child: timeline.duration == 0
                ? Center(
                    child: TextButton.icon(
                      onPressed: controller.importMedia,
                      icon: const Icon(Icons.add),
                      label: const Text('Add media'),
                    ),
                  )
                : texture == null
                ? null
                : Texture(textureId: texture),
          ),
        ),
      ),
    );
  }
}

class _Transport extends StatelessWidget {
  const _Transport({required this.controller});
  final EditorController controller;

  static String _format(int ticks) {
    final tenths = ticks * 10 ~/ ticksPerSecond;
    final seconds = '${tenths ~/ 10 % 60}'.padLeft(2, '0');
    return '${tenths ~/ 600}:$seconds.${tenths % 10}';
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconButton(
        tooltip: controller.playing ? 'Pause' : 'Play',
        onPressed: controller.timeline.duration == 0
            ? null
            : controller.togglePlay,
        icon: Icon(controller.playing ? Icons.pause : Icons.play_arrow),
      ),
      Expanded(
        child: ValueListenableBuilder(
          valueListenable: controller.position,
          builder: (_, ticks, _) => Text(
            '${_format(ticks)} / ${_format(controller.timeline.duration)}',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
      IconButton(
        tooltip: controller.linked
            ? 'Other tracks follow the main track'
            : 'Other tracks stay in place',
        onPressed: controller.toggleLinked,
        isSelected: controller.linked,
        icon: Icon(controller.linked ? Icons.link : Icons.link_off),
      ),
      IconButton(
        tooltip: controller.snapping ? 'Snapping on' : 'Snapping off',
        onPressed: controller.toggleSnapping,
        isSelected: controller.snapping,
        icon: const Icon(Icons.align_horizontal_center),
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
  );
}

class _Tools extends StatelessWidget {
  const _Tools({required this.controller});
  final EditorController controller;

  Future<void> _adjust(
    BuildContext context, {
    required String title,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String Function(double) label,
    required void Function(double) onDone,
  }) async {
    var current = value;
    final result = await showModalBottomSheet<double>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('$title: ${label(current)}'),
                Slider(
                  value: current.clamp(min, max),
                  min: min,
                  max: max,
                  divisions: divisions,
                  onChanged: (v) => setState(() => current = v),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, current),
                  child: const Text('Apply'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (result != null && result != value) onDone(result);
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final selected = c.selected;
    final hasClips = c.timeline.duration > 0;
    return SizedBox(
      height: 68,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          _Tool(
            Icons.add_photo_alternate_outlined,
            c.importing ? 'Adding…' : 'Media',
            c.importing ? null : c.importMedia,
          ),
          _Tool(
            Icons.folder_open_outlined,
            'Files',
            c.importing ? null : c.importFiles,
          ),
          _Tool(Icons.content_cut, 'Split', hasClips ? c.split : null),
          if (c.canPaste) _Tool(Icons.content_paste, 'Paste', c.paste),
          if (selected case (final track, final clip)) ...[
            if (c.project.mediaById(clip.mediaId).kind != MediaKind.image)
              _Tool(
                Icons.speed,
                'Speed',
                () => _adjust(
                  context,
                  title: 'Speed',
                  value: clip.speedPercent / 100,
                  min: 0.1,
                  max: 4,
                  divisions: 39,
                  label: (v) => '${v.toStringAsFixed(1)}×',
                  onDone: (v) => c.edit('clip_set_speed', {
                    'clipId': clip.id,
                    'percent': (v * 100).round(),
                    'ripple': c.ripples(track),
                  }),
                ),
              ),
            if (c.project.mediaById(clip.mediaId).hasAudio)
              _Tool(
                Icons.volume_up_outlined,
                'Volume',
                () => _adjust(
                  context,
                  title: 'Volume',
                  value: clip.volume,
                  min: 0,
                  max: 2,
                  divisions: 40,
                  label: (v) => '${(v * 100).round()}%',
                  onDone: (v) => c.edit('clip_set_volume', {
                    'clipId': clip.id,
                    'volume': v,
                  }),
                ),
              ),
            if (c.ripples(track))
              _Tool(Icons.layers_outlined, 'Overlay', c.moveToOverlay),
            _Tool(Icons.copy_outlined, 'Copy', c.copy),
            _Tool(
              Icons.control_point_duplicate,
              'Duplicate',
              () => c.edit('clip_duplicate', {'clipId': clip.id}),
            ),
            _Tool(
              Icons.delete_outline,
              'Delete',
              () => c.edit('clip_delete', {
                'clipId': clip.id,
                'ripple': c.ripples(track),
              }),
            ),
          ],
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
          Text(label, style: const TextStyle(fontSize: 11)),
        ],
      ),
    ),
  );
}
