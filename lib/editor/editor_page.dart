import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../ai/ai_session.dart';
import '../ai/auto_edit_page.dart';
import '../data/project_store.dart';
import '../engine/media_engine.dart';
import '../engine/work.dart';
import '../widgets/progress_dialog.dart';
import '../widgets/name_dialog.dart';
import '../grading/grade_panel.dart';
import '../widgets/scene_icons.dart';
import '../widgets/working_border.dart';
import 'ai_tools.dart';
import 'area_panel.dart';
import 'clip_panel.dart';
import 'draw_panel.dart';
import '../theme.dart';
import 'editor_controller.dart';
import 'editor_layout.dart';
import 'export_sheet.dart';
import 'format_sheet.dart';
import 'layer_panel.dart';
import 'media_panel.dart';
import 'paste_look_sheet.dart';
import 'preview_view.dart';
import 'scopes_sheet.dart';
import 'silence_sheet.dart';
import 'speech_sheet.dart';
import 'text_panel.dart';
import 'timeline_view.dart';
import 'tool_search.dart';
import '../widgets/notice.dart';

class EditorPage extends StatefulWidget {
  const EditorPage({
    super.key,
    required this.project,
    required this.store,
    required this.engine,
    required this.ai,
    this.others,
  });

  /// The other projects, to go there while something long is going on here.
  final WidgetBuilder? others;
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
  ModalRoute<void>? _exportSheet;

  /// Whether the user went to the other projects while work goes on here.
  var _away = false;
  Timer? _closing;
  Work get _work => widget.engine.work;
  bool get _working => !_exporting && _work.now?.projectId == _c.project.id;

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

  /// What the panels with tabs show. It stays for the next time.
  var _layer = LayerTool.text;
  AiTool? _ai;

  /// The panel that is shown now. Most need a selected clip.
  _Panel? get _open => switch (_panel) {
    _ when _c.marked != null => null,
    _Panel.media => _Panel.media,
    _Panel.layers => _c.timeline.duration > 0 ? _Panel.layers : null,
    final panel => _c.selected == null ? null : panel,
  };

  void _showPanel(_Panel? panel) {
    setState(() => _panel = panel);
    // While one clip is worked on, nothing else gets in the way.
    _c.stayInClip(
      panel != null && panel != _Panel.media && panel != _Panel.layers,
      alone: panel == _Panel.ai && (_ai?.alone ?? false),
    );
  }

  /// Opens the AI tools at the one of the last time, or at the first that can
  /// be used.
  void _showAi() {
    if (_ai == null || !_ai!.isReady(_c)) {
      _ai = AiTool.values.where((t) => t.isReady(_c)).firstOrNull;
    }
    _showPanel(_Panel.ai);
  }

  Future<void> _useAi(AiTool tool) async {
    if (tool.problem(_c) case final problem?) {
      return _c.report(problem, NoticeKind.warning);
    }
    if (!await tool.prepare(context, _c) || !mounted) return;
    _ai = tool;
    _showPanel(_Panel.ai);
  }

  void _showLayers([LayerTool? tool]) {
    _layer = tool ?? _layer;
    _showPanel(_Panel.layers);
  }

  Future<void> _addText() async {
    final words = await showNameDialog(context, title: 'Text', lines: 4);
    if (words == null || !mounted) return;
    _c.addText(words);
    _showPanel(_Panel.text);
  }

  List<ToolItem> get _ways => mediaWays(context, _c, () => widget.ai.pairing);

  late final StreamSubscription<Notice> _messages;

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
        if (!_exporting && !_away) unawaited(_c.resume());
        _c.cameBack();
      },
    );
    _messages = _c.messages.listen((notice) {
      if (!mounted) return;
      final (:text, :kind) = notice;
      if (_away) _work.results[_c.project.id] = text;
      showNotice(context, _away ? '${_c.project.name}: $text' : text, kind);
    });
    unawaited(_c.resume());
    unawaited(_c.loadSpeechLanguages());
    _work.addListener(_onWork);
  }

  /// Leaves the project open behind a new list of projects, because what is
  /// going on needs it.
  void _leave() {
    final navigator = Navigator.of(context);
    final page = ModalRoute.of(context)!;
    final list = MaterialPageRoute<void>(builder: widget.others!);
    _away = true;
    unawaited(_c.suspend());
    _work.parked = (projectId: _c.project.id, back: navigator.pop);
    _closing = null;
    _afterwards = () {
      // The list that was there before is of no use either.
      if (_exportSheet case final sheet? when sheet.isActive) {
        navigator.removeRoute(sheet);
      }
      navigator.removeRoute(page);
      if (!list.isFirst) navigator.removeRouteBelow(list);
    };
    unawaited(
      navigator.push(list).then((_) {
        _away = false;
        _closing?.cancel();
        _work.parked = null;
        _work.results.remove(_c.project.id);
        if (mounted && !_exporting) unawaited(_c.resume());
      }),
    );
  }

  /// Closes the project after [_leave].
  VoidCallback? _afterwards;

  void _onWork() {
    if (!_away || _work.now != null) return;
    // One thing can follow another, such as finding an object and erasing it.
    _closing?.cancel();
    _closing = Timer(const Duration(milliseconds: 600), () {
      if (!mounted || !_away || _work.now != null) return;
      _afterwards!();
      _work.parked = null;
    });
  }

  @override
  void dispose() {
    _work.removeListener(_onWork);
    _closing?.cancel();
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
      builder: (context) {
        _exportSheet = ModalRoute.of(context) as ModalRoute<void>?;
        return ExportSheet(
          engine: widget.engine,
          exports: _c.exports,
          project: _c.project,
          timeline: _c.timeline,
          onLeave: widget.others == null ? null : _leave,
          onDone: (message, kind) {
            if (_away) _c.report(message, kind);
          },
        );
      },
    );
    _exporting = false;
    _exportSheet = null;
    if (mounted && !_away) await _c.resume();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_c, _work]),
    builder: (context, _) => PopScope(
      // Back first closes what is open.
      canPop:
          !_working &&
          _large.value == 0 &&
          _c.selected == null &&
          _open == null,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (_working) return widget.others == null ? null : _leave();
        if (_large.value > 0) return _setLarge(false);
        if (_open == null) return _c.select(null);
        _showPanel(null);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Scaffold(
            body: EditorLayout(
              large: _large,
              header: _Header(
                large: _large,
                title: _c.project.name,
                onAi: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        AutoEditPage(session: widget.ai, controller: _c),
                  ),
                ),
                onExport: _c.timeline.duration == 0 ? null : _export,
              ),
              tabs: ListenableBuilder(
                listenable: widget.ai,
                builder: (_, _) => _TimelineTabs(
                  controller: _c,
                  workingOn: widget.ai.busyTimelineId,
                ),
              ),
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
                onVerticalDragEnd: (d) =>
                    _dragEnd(d.velocity.pixelsPerSecond.dy),
                child: _Transport(
                  controller: _c,
                  large: _large,
                  onEdit: () => _setLarge(false),
                ),
              ),
              panel: _c.sketch.value != null
                  ? DrawPanel(controller: _c)
                  : switch (_open) {
                      _Panel.media => MediaPanel(
                        ways: _ways,
                        onUsed: () => _showPanel(null),
                      ),
                      _Panel.layers => LayerPanel(
                        controller: _c,
                        tool: _layer,
                        onTool: _showLayers,
                        onText: _addText,
                        onDraw: () {
                          _showPanel(null);
                          _c.startDrawing();
                        },
                        onColour: () {
                          _c.addColorLayer();
                          _showPanel(_Panel.grade);
                        },
                      ),
                      _Panel.ai => AiPanel(
                        controller: _c,
                        tool: _ai,
                        onTool: _useAi,
                      ),
                      _Panel.adjust => ClipPanel(
                        key: const ValueKey(_Panel.adjust),
                        controller: _c,
                      ),
                      _Panel.mask => ClipPanel(
                        key: const ValueKey(_Panel.mask),
                        controller: _c,
                        tab: ClipPanel.maskTab,
                      ),
                      _Panel.edges => ClipPanel(
                        key: const ValueKey(_Panel.edges),
                        controller: _c,
                        tab: ClipPanel.edgesTab,
                      ),
                      _Panel.area => AreaPanel(controller: _c),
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
                        panel: _open,
                        onPanel: _showPanel,
                        ways: _ways,
                        onLayers: _showLayers,
                        onAi: _showAi,
                        onAiTool: _useAi,
                      ),
                    ),
              strip: TimelineView(controller: _c, strip: true),
            ),
          ),
          if (_working) ...[
            const ModalBarrier(dismissible: false, color: Colors.black54),
            ProgressCard(
              work: _work,
              onLeave: widget.others == null ? null : _leave,
            ),
          ],
        ],
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header({
    required this.large,
    required this.title,
    required this.onAi,
    required this.onExport,
  });
  final Animation<double> large;
  final String title;
  final VoidCallback onAi;
  final VoidCallback? onExport;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: large,
    builder: (_, child) =>
        FadedPart(opacity: 1 - large.value * 2, child: child!),
    child: Row(
      children: [
        BackButton(
          // Leaves at once, unlike the phone's own Back.
          onPressed: () => large.value > 0
              ? Navigator.maybePop(context)
              : Navigator.pop(context),
        ),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        IconButton(
          tooltip: 'Auto Edit',
          onPressed: onAi,
          icon: const Icon(SceneIcons.ai),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: FilledButton(
            onPressed: onExport,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 18),
            ),
            child: const Text('Export'),
          ),
        ),
      ],
    ),
  );
}

class _TimelineTabs extends StatelessWidget {
  const _TimelineTabs({required this.controller, required this.workingOn});
  final EditorController controller;

  /// The timeline that the AI is editing.
  final String? workingOn;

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
                    child: Center(
                      child: WorkingBorder(
                        working: t.id == workingOn,
                        child: ChoiceChip(
                          avatar: t.id == workingOn
                              ? Icon(
                                  SceneIcons.ai,
                                  size: 16,
                                  semanticLabel: 'AI editing',
                                  color: t.id == controller.shown.id
                                      ? SceneColors.background
                                      : Colors.white,
                                )
                              : null,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          label: Text(t.name),
                          showCheckmark: false,
                          selected: t.id == controller.shown.id,
                          onSelected: (_) => controller.openTimeline(t.id),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        PopupMenuButton<VoidCallback>(
          tooltip: 'Timelines',
          icon: const Icon(SceneIcons.timelineAdd),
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
            PopupMenuItem(
              value: () => showScopes(context, controller),
              child: const Text('Scopes'),
            ),
            CheckedPopupMenuItem(
              value: controller.toggleFrames,
              checked: controller.showsFrames,
              child: const Text('Count in frames'),
            ),
            CheckedPopupMenuItem(
              value: () => controller.proxies.turn(!controller.proxies.on),
              checked: controller.proxies.on,
              child: const Text('Preview with small copies (proxies)'),
            ),
            if (controller.proxies.paths.isNotEmpty)
              PopupMenuItem(
                value: controller.proxies.clear,
                child: const Text('Delete the small copies'),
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
                    controller.playing ? SceneIcons.pause : SceneIcons.play,
                  ),
                ),
                Expanded(
                  child: usual(
                    ValueListenableBuilder(
                      valueListenable: controller.position,
                      builder: (_, ticks, _) => Text(
                        switch (controller.range) {
                          // The clip alone, with a time of its own.
                          (final from, final to) =>
                            '${_format(max(0, ticks - from))} / '
                                '${_format(to - from)}',
                          null =>
                            '${_format(ticks)} / '
                                '${_format(controller.timeline.duration)}',
                        },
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
                    icon: Icon(
                      controller.linked ? SceneIcons.link : SceneIcons.unlink,
                    ),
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
                      SceneIcons.snap,
                      color: controller.snapping ? null : SceneColors.muted,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Undo',
                  onPressed: controller.editor.canUndo ? controller.undo : null,
                  icon: const Icon(SceneIcons.undo),
                ),
                IconButton(
                  tooltip: 'Redo',
                  onPressed: controller.editor.canRedo ? controller.redo : null,
                  icon: const Icon(SceneIcons.redo),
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
                      Icon(SceneIcons.up, size: 20),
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
enum _Panel { media, layers, ai, adjust, mask, edges, area, grade, text }

class _Tools extends StatelessWidget {
  const _Tools({
    required this.controller,
    required this.panel,
    required this.onPanel,
    required this.ways,
    required this.onLayers,
    required this.onAi,
    required this.onAiTool,
  });

  /// What the Media panel has, to find it by its name too.
  final List<ToolItem> ways;
  final void Function([LayerTool?]) onLayers;
  final VoidCallback onAi;
  final ValueChanged<AiTool> onAiTool;
  final EditorController controller;
  final _Panel? panel;
  final ValueChanged<_Panel?> onPanel;

  void _pasteLook(BuildContext context, Clip from) {
    if (!LookPart.values.any((part) => part.isIn(from))) {
      return controller.report('The copied clip has no adjustments yet');
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => PasteLookSheet(controller: controller, from: from),
    );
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
            _Tool(SceneIcons.close, '${marked.length} selected', c.stopMarking),
            _Tool(
              SceneIcons.duplicate,
              'Duplicate',
              any ? () => c.editMarked('clip_duplicate') : null,
            ),
            if (c.copiedClip case final from?)
              _Tool(
                SceneIcons.applyToAll,
                'Paste adjustments',
                any ? () => _pasteLook(context, from) : null,
              ),
            _Tool(
              SceneIcons.mute,
              'Silence',
              any ? () => c.editMarked('clip_set', {'volume': 0}) : null,
            ),
            _Tool(
              SceneIcons.delete,
              'Delete',
              any ? () => c.editMarked('clip_delete') : null,
            ),
          ],
        ),
      );
    }
    final hasClips = c.timeline.duration > 0;
    ToolItem opens(_Panel to, IconData icon, String label) =>
        ToolItem(icon, label, () => onPanel(to), selected: panel == to);
    final usual = [
      ToolItem(
        SceneIcons.media,
        c.importing ? 'Adding…' : 'Media',
        () => onPanel(_Panel.media),
        id: 'Media',
        selected: panel == _Panel.media,
        inside: ways,
      ),
      ToolItem(SceneIcons.split, 'Split', hasClips ? c.split : null),
      if (selected case (final track, final clip)) ...[
        if (clip.text != null)
          opens(_Panel.text, SceneIcons.editText, 'Edit text'),
        opens(_Panel.adjust, SceneIcons.adjust, 'Adjust'),
        if (track.kind == TrackKind.video) ...[
          opens(_Panel.grade, SceneIcons.colour, 'Colour'),
          if (!clip.isBuiltIn)
            opens(_Panel.area, SceneIcons.selection, 'Selection'),
          opens(_Panel.mask, SceneIcons.mask, 'Mask'),
          if (clip.mediaId != 'adjustment')
            opens(_Panel.edges, SceneIcons.transition, 'In and out'),
        ],
        ToolItem(
          SceneIcons.auto,
          'AI tools',
          onAi,
          selected: panel == _Panel.ai,
          inside: [
            for (final tool in AiTool.values)
              switch (tool.problem(c)) {
                null => ToolItem(tool.icon, tool.label, () => onAiTool(tool)),
                final why => ToolItem(tool.icon, tool.label, null, why: why),
              },
          ],
        ),
        if (c.ripples(track))
          ToolItem(SceneIcons.overlay, 'Overlay', c.moveToOverlay),
        if (c.selectedSounds) ...[
          if (c.selectedHasBeats)
            ToolItem(SceneIcons.clearBeats, 'Clear beats', c.clearBeats)
          else
            ToolItem(
              SceneIcons.beats,
              c.listening ? 'Listening…' : 'Beats',
              c.listening ? null : c.markBeats,
              id: 'Beats',
            ),
          ToolItem(
            SceneIcons.muteOriginal,
            'Cut silences',
            () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => SilenceSheet(controller: c, clip: clip),
            ),
          ),
        ],
        if (c.selectedNested case final inside?)
          ToolItem(SceneIcons.open, 'Open', () => c.openTimeline(inside.id)),
        ToolItem(SceneIcons.copy, 'Copy', c.copy),
        if (c.copiedClip case final from? when from.id != clip.id)
          ToolItem(
            SceneIcons.applyToAll,
            'Paste adjustments',
            () => _pasteLook(context, from),
          ),
        ToolItem(
          SceneIcons.duplicate,
          'Duplicate',
          () => c.edit('clip_duplicate', {'clipId': clip.id}),
        ),
        ToolItem(
          SceneIcons.delete,
          'Delete',
          () => c.edit('clip_delete', {
            'clipId': clip.id,
            'ripple': c.ripples(track),
          }),
        ),
      ],
      ToolItem(
        SceneIcons.layers,
        'Layers',
        hasClips ? onLayers : null,
        why: 'Add a video or photo first',
        selected: panel == _Panel.layers,
        inside: [
          for (final tool in LayerTool.values)
            ToolItem(
              tool.icon,
              tool.label,
              hasClips ? () => onLayers(tool) : null,
            ),
        ],
      ),
      if (c.canPaste) ToolItem(SceneIcons.paste, 'Paste', c.paste),
      if (hasClips) ...[
        ToolItem(
          SceneIcons.select,
          'Select clips',
          c.startMarking,
          id: 'Select',
        ),
        ToolItem(
          SceneIcons.markerAdd,
          selected == null ? 'Marker' : 'Clip marker',
          c.addMarker,
          id: 'Marker',
        ),
        ToolItem(SceneIcons.scopes, 'Scopes', () => showScopes(context, c)),
      ],
    ];
    final tools = arranged(usual, c.toolOrder, (t) => t.id);
    return _ToolRow(
      pinned: panel != null
          ? _Tool(SceneIcons.timeline, 'Timeline', () => onPanel(null))
          : null,
      tools: [
        if (c.recording)
          _Tool(SceneIcons.stopRecording, 'Stop recording', c.stopVoice),
        for (final tool in tools)
          if (tool.id == 'Split' && hasClips)
            // Only this one depends on where the playhead is.
            ValueListenableBuilder(
              valueListenable: c.position,
              builder: (_, _, _) => _Tool(
                tool.icon,
                tool.label,
                c.canSplit ? c.split : null,
                onRefused: c.split,
              ),
            )
          else
            _Tool(
              tool.icon,
              tool.label,
              // A second tap closes what it opened.
              tool.selected ? () => onPanel(null) : tool.onTap,
              selected: tool.selected,
              onRefused: tool.why == null
                  ? null
                  : () => c.report(tool.why!, NoticeKind.warning),
            ),
        _Tool(
          SceneIcons.search,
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
    );
  }
}

/// One row of tools: [pinned] stays at the left while the rest scrolls.
class _ToolRow extends StatelessWidget {
  const _ToolRow({this.pinned, required this.tools});
  final Widget? pinned;
  final List<Widget> tools;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 68,
    child: Row(
      children: [
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          alignment: Alignment.centerLeft,
          child: pinned == null
              ? const SizedBox(height: 68)
              : DecoratedBox(
                  decoration: const BoxDecoration(
                    border: Border(right: BorderSide(color: SceneColors.track)),
                  ),
                  child: SizedBox(height: 68, child: pinned),
                ),
        ),
        Expanded(
          key: const ValueKey('tools'),
          child: ListView(
            key: const PageStorageKey('tools row'),
            scrollDirection: Axis.horizontal,
            children: tools,
          ),
        ),
      ],
    ),
  );
}

class _Tool extends StatelessWidget {
  const _Tool(
    this.icon,
    this.label,
    this.onTap, {
    this.selected = false,
    this.onRefused,
  });

  /// Long names take more, so that they can be read.
  static const width = 61.0;

  /// Says why it cannot be used, where [onTap] is null.
  final VoidCallback? onRefused;

  /// Whether what it opens is open now.
  final bool selected;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween<double>(begin: 0, end: selected ? 1 : 0),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260),
    curve: Curves.easeOutCubic,
    // The Timeline button that comes at the left may push it out of view. That
    // ends in the same frame, so look after it.
    onEnd: () {
      if (!selected) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 120),
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      });
    },
    builder: (context, t, _) => ConstrainedBox(
      constraints: const BoxConstraints(minWidth: width),
      child: MergeSemantics(
        child: Semantics(
          selected: selected,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: _button(context, t),
          ),
        ),
      ),
    ),
  );

  /// White with dark letters at [t] 1, like a chosen tab.
  Widget _button(BuildContext context, double t) {
    final front = Color.lerp(Colors.white, SceneColors.background, t);
    return TextButton(
      onPressed: onTap ?? onRefused,
      style: TextButton.styleFrom(
        minimumSize: Size.zero,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        backgroundColor: Colors.white.withValues(alpha: t),
        foregroundColor: onTap == null
            ? Theme.of(context).disabledColor
            : front,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w600 : null,
              color: onTap == null
                  ? null
                  : Color.lerp(SceneColors.muted, SceneColors.background, t),
            ),
          ),
        ],
      ),
    );
  }
}
