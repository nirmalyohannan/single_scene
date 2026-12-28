import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:scene_bridge/client.dart';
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
import '../audio/audio_source.dart';
import '../audio/find_sound_page.dart';
import '../audio/youtube.dart';
import '../theme.dart';
import 'editor_controller.dart';
import 'follow_panels.dart';
import 'editor_layout.dart';
import 'export_sheet.dart';
import 'format_sheet.dart';
import 'object_tools.dart';
import 'paste_look_sheet.dart';
import 'preview_view.dart';
import 'scopes_sheet.dart';
import 'silence_sheet.dart';
import 'sounds_sheet.dart';
import 'speech_sheet.dart';
import 'sticker_sheet.dart';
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

  /// The group of tools that the toolbar shows, if any.
  String? _group;

  /// The AI tools go away with the selected clip that they work on.
  void _closeGroup() {
    if (_group == 'AI tools' && _c.selected == null) _group = null;
  }

  void _showPanel(_Panel? panel) {
    setState(() => _panel = panel);
    // While one clip is worked on, nothing else gets in the way.
    _c.stayInClip(
      panel != null,
      alone: const {
        _Panel.erase,
        _Panel.blur,
        _Panel.steady,
        _Panel.hide,
      }.contains(panel),
    );
  }

  late final StreamSubscription<Notice> _messages;

  @override
  void initState() {
    super.initState();
    // The AI may still be working on it.
    final open = widget.ai.controllerFor(widget.project.id);
    _c = open ?? EditorController(widget.project, widget.store, widget.engine);
    if (open == null) unawaited(_c.restoreHistory());
    _c.addListener(_closeGroup);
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
    _c.removeListener(_closeGroup);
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
          _group == null,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (_working) return widget.others == null ? null : _leave();
        if (_large.value > 0) return _setLarge(false);
        if (_group != null) return setState(() => _group = null);
        if (_panel == null) return _c.select(null);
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
                  : switch (_c.selected == null ? null : _panel) {
                      _Panel.adjust => ClipPanel(
                        key: const ValueKey(_Panel.adjust),
                        controller: _c,
                      ),
                      _Panel.mask => ClipPanel(
                        key: const ValueKey(_Panel.mask),
                        controller: _c,
                        tab: ClipPanel.maskTab,
                      ),
                      _Panel.blur => ClipPanel(
                        key: const ValueKey(_Panel.blur),
                        controller: _c,
                        tab: ClipPanel.blurTab,
                      ),
                      _Panel.erase => ErasePanel(controller: _c),
                      _Panel.steady => SteadyPanel(controller: _c),
                      _Panel.attach => FollowPanel(
                        key: const ValueKey(_Panel.attach),
                        controller: _c,
                        use: FollowUse.attach,
                      ),
                      _Panel.middle => FollowPanel(
                        key: const ValueKey(_Panel.middle),
                        controller: _c,
                        use: FollowUse.middle,
                      ),
                      _Panel.hide => FollowPanel(
                        key: const ValueKey(_Panel.hide),
                        controller: _c,
                        use: FollowUse.hide,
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
                        panel: _panel,
                        onPanel: _showPanel,
                        group: _group,
                        onGroup: (group) => setState(() => _group = group),
                        pairing: () => widget.ai.pairing,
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
enum _Panel {
  adjust,
  mask,
  blur,
  erase,
  steady,
  attach,
  middle,
  hide,
  area,
  grade,
  text,
}

class _Tools extends StatelessWidget {
  const _Tools({
    required this.controller,
    required this.panel,
    required this.onPanel,
    required this.group,
    required this.onGroup,
    required this.pairing,
  });

  /// The id of the tool whose inner tools are shown instead of the others.
  final String? group;
  final ValueChanged<String?> onGroup;

  /// The computer that is paired now, if any.
  final Pairing? Function() pairing;
  final EditorController controller;
  final _Panel? panel;
  final ValueChanged<_Panel?> onPanel;

  /// The AI tools that open a panel, by their names.
  static const _smart = {
    _Panel.blur: 'Blur behind',
    _Panel.erase: 'Erase object',
    _Panel.steady: 'Stabilise',
    _Panel.attach: 'Attach',
    _Panel.middle: 'Keep in middle',
    _Panel.hide: 'Hide face',
  };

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
    final ways = [
      ToolItem(
        SceneIcons.gallery,
        c.importing ? 'Adding…' : 'Gallery',
        c.importing ? null : c.importMedia,
        id: 'Gallery',
      ),
      ToolItem(
        SceneIcons.camera,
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
                        (SceneIcons.video, 'Record a video', true),
                        (SceneIcons.camera, 'Take a photo', false),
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
      ToolItem(SceneIcons.files, 'Files', c.importing ? null : c.importFiles),
      c.recording
          ? ToolItem(SceneIcons.stopRecording, 'Stop', c.stopVoice, id: 'Voice')
          : ToolItem(SceneIcons.microphone, 'Voice', c.startVoice),
      ToolItem(
        SceneIcons.sounds,
        'Sounds',
        () => showModalBottomSheet<void>(
          context: context,
          builder: (_) => SoundsSheet(controller: c),
        ),
      ),
      ToolItem(
        SceneIcons.youtube,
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
          SceneIcons.nested,
          'Timeline',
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
                      leading: const Icon(SceneIcons.timeline),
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
    ];
    final layers = [
      ToolItem(
        SceneIcons.text,
        'Text',
        hasClips ? () => _addText(context) : null,
      ),
      ToolItem(SceneIcons.draw, 'Draw', hasClips ? c.startDrawing : null),
      ToolItem(
        SceneIcons.stickers,
        'Stickers',
        hasClips
            ? () => showModalBottomSheet<void>(
                context: context,
                builder: (_) => StickerSheet(controller: c),
              )
            : null,
      ),
      ToolItem(
        SceneIcons.adjustmentLayer,
        'Colour layer',
        hasClips
            ? () {
                c.addColorLayer();
                onPanel(_Panel.grade);
              }
            : null,
      ),
    ];
    final open = selected == null ? null : panel;
    ToolItem opens(_Panel to, IconData icon, String label) =>
        ToolItem(icon, label, () => onPanel(to), selected: open == to);
    final smart = ToolItem(
      SceneIcons.auto,
      'AI tools',
      () => onGroup('AI tools'),
      selected: _smart.containsKey(open),
      inside: aiTools(
        context,
        c,
        onBlur: () => onPanel(_Panel.blur),
        onErase: () => onPanel(_Panel.erase),
        onSteady: () => onPanel(_Panel.steady),
        onFollow: (use) => onPanel(switch (use) {
          FollowUse.attach => _Panel.attach,
          FollowUse.middle => _Panel.middle,
          FollowUse.hide => _Panel.hide,
        }),
      ),
    );
    final usual = [
      ToolItem(
        SceneIcons.media,
        c.importing ? 'Adding…' : 'Media',
        () => onGroup('Media'),
        id: 'Media',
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
        ],
        smart,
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
        () => onGroup('Layers'),
        inside: layers,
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
    if (usual.where((t) => t.inside.isNotEmpty && t.id == group).firstOrNull
        case final outer?) {
      return _ToolRow(
        name: outer.id,
        pinned: _Tool(SceneIcons.back, 'Back', () => onGroup(null)),
        tools: [
          for (final tool in outer.inside)
            _Tool(
              tool.icon,
              tool.label,
              switch (tool.onTap) {
                null => null,
                // Recording goes on here, with its button to stop.
                final use when tool.id == 'Voice' => use,
                final use => () {
                  onGroup(null);
                  use();
                },
              },
              selected: outer == smart && tool.label == _smart[open],
              onRefused: tool.why == null
                  ? null
                  : () => c.report(tool.why!, NoticeKind.warning),
            ),
        ],
      );
    }
    final tools = arranged(usual, c.toolOrder, (t) => t.id);
    return _ToolRow(
      name: 'tools',
      pinned: selected != null && panel != null
          ? _Tool(SceneIcons.timeline, 'Timeline', () => onPanel(null))
          : null,
      tools: [
        if (c.recording)
          _Tool(SceneIcons.stopRecording, 'Stop recording', c.stopVoice),
        for (final tool in tools)
          _Tool(
            tool.icon,
            tool.label,
            // A second tap closes what it opened.
            tool.selected && tool.inside.isEmpty
                ? () => onPanel(null)
                : tool.onTap,
            more: tool.inside.isNotEmpty,
            selected: tool.selected,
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

/// One row of tools. Another row takes its place with a movement: [pinned]
/// stays at the left while the rest scrolls.
class _ToolRow extends StatelessWidget {
  const _ToolRow({required this.name, this.pinned, required this.tools});
  final String name;
  final Widget? pinned;
  final List<_Tool> tools;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final time = still ? Duration.zero : const Duration(milliseconds: 260);
    // Inner tools come out of the one that holds them, and go back into it.
    final inner = name != 'tools';
    return SizedBox(
      height: 68,
      child: Row(
        children: [
          AnimatedSize(
            duration: time,
            curve: Curves.easeOutCubic,
            alignment: Alignment.centerLeft,
            child: pinned == null
                ? const SizedBox(height: 68)
                : DecoratedBox(
                    decoration: const BoxDecoration(
                      border: Border(
                        right: BorderSide(color: SceneColors.track),
                      ),
                    ),
                    child: SizedBox(height: 68, child: pinned),
                  ),
          ),
          Expanded(
            child: ClipRect(
              child: AnimatedSwitcher(
                duration: time,
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) {
                  final ways = child.key != const ValueKey('tools');
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween(
                        begin: Offset(ways ? 0.35 : -0.35, 0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  );
                },
                child: LayoutBuilder(
                  key: ValueKey(name),
                  builder: (_, box) {
                    // All of the ways at once, if they nearly fit.
                    final width = inner && box.maxWidth >= 40 * tools.length
                        ? (box.maxWidth / tools.length).clamp(54.0, _Tool.width)
                        : _Tool.width;
                    return ListView(
                      key: PageStorageKey('$name row'),
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final tool in tools) _Tool.sized(tool, width),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool(
    this.icon,
    this.label,
    this.onTap, {
    this.more = false,
    this.selected = false,
    this.onRefused,
  }) : least = width;

  _Tool.sized(_Tool t, this.least)
    : icon = t.icon,
      label = t.label,
      onTap = t.onTap,
      more = t.more,
      selected = t.selected,
      onRefused = t.onRefused;

  /// Long names take more, so that they can be read.
  static const width = 61.0;
  final double least;

  /// Says why it cannot be used, where [onTap] is null.
  final VoidCallback? onRefused;

  /// Whether it opens more tools.
  final bool more;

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
      constraints: BoxConstraints(minWidth: least),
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
          if (more)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(width: 12),
                Icon(icon),
                const Icon(SceneIcons.moreInside, size: 12),
              ],
            )
          else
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
