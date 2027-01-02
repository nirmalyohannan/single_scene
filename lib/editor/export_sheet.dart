import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import '../data/exports.dart';
import '../engine/media_engine.dart';
import '../engine/work.dart';
import '../widgets/notice.dart';
import '../widgets/scene_icons.dart';
import 'export_strip.dart';
import 'shared_edits.dart';

/// Exports a timeline to the gallery, and others with the same choices.
class ExportSheet extends StatefulWidget {
  const ExportSheet({
    super.key,
    required this.engine,
    required this.exports,
    required this.project,
    required this.timeline,
    this.onLeave,
    this.onDone,
  });

  /// Goes to the other projects during the export.
  final VoidCallback? onLeave;

  /// Told how it ended.
  final void Function(String message, NoticeKind kind)? onDone;

  final MediaEngine engine;
  final Exports exports;
  final Project project;
  final Timeline timeline;

  @override
  State<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<ExportSheet> {
  static const _sizes = {1080: 'HD', 1440: '2K', 2160: '4K'};

  var _size = 1080;
  var _settings = const ExportSettings();

  /// The original, if the timeline shows it unchanged and it can be copied.
  OriginalPart? _original;
  var _copies = false;

  /// Other timelines to export after this one.
  final _also = <String>{};

  /// The timeline being exported, when there are several.
  String? _current;

  /// Where the only finished video is in the gallery.
  String? _saved;

  /// What this device can do for each size. Null while it is being checked.
  Map<int, EncoderFacts?>? _encoders;
  var _running = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
    unawaited(_findOriginal());
    unawaited(widget.exports.refresh());
  }

  Future<void> _findOriginal() async {
    final part = untouchedPart(widget.project, widget.timeline);
    if (part == null || !await widget.engine.canCopy(part) || !mounted) return;
    setState(() {
      _original = part;
      _copies = true;
    });
  }

  void _choose(ExportSettings settings) {
    _settings = settings;
    unawaited(_check());
  }

  Future<void> _check() async {
    final settings = _settings;
    final found = <int, EncoderFacts?>{};
    for (final size in _sizes.keys) {
      final (width, height) = scaledSize(widget.timeline, size);
      found[size] = await widget.engine.encoderFor(
        width,
        height,
        widget.timeline.frameRate,
        hdr: widget.timeline.hdr,
        settings: settings,
      );
    }
    if (!mounted || settings != _settings) return;
    setState(() {
      final possible = _sizes.keys.where((s) => found[s] != null);
      // Start with the size of the footage, so that no detail is lost.
      if (_encoders == null && possible.isNotEmpty) {
        _size = keepingSize(
          possible,
          sharpestLines(widget.project, widget.timeline),
        );
      }
      _encoders = found;
    });
  }

  Work get _work => widget.engine.work;

  Future<void> _export() async {
    if (_work.problem case final problem?) {
      return setState(() => _message = problem);
    }
    setState(() {
      _running = true;
      _message = null;
      _saved = null;
    });
    final timelines = [
      widget.timeline,
      for (final t in widget.project.timelines)
        if (_also.contains(t.id)) t,
    ];
    final several = timelines.length > 1;
    var done = 0;
    _work.begin(WorkItem(widget.project.id, widget.project.name, 'Exporting'));
    var kind = NoticeKind.success;
    String? message;
    String? saved;
    try {
      // Checked before the first, so that it does not end halfway.
      for (final t in timelines.skip(1)) {
        final (width, height) = scaledSize(t, _size);
        final encoder = await widget.engine.encoderFor(
          width,
          height,
          t.frameRate,
          hdr: t.hdr,
          settings: _settingsFor(t),
        );
        if (encoder == null) {
          throw PlatformException(
            code: 'failed',
            message: 'this device cannot export ${t.name} in this size',
          );
        }
      }
      for (final t in timelines) {
        if (several && mounted) {
          setState(
            () => _current = '${t.name}, ${done + 1} of ${timelines.length}',
          );
        }
        saved = await _exportOne(t, more: t != timelines.last);
        unawaited(
          widget.exports.add(
            saved,
            name: t.name,
            duration: t.duration,
            hdr: t.hdr,
          ),
        );
        done++;
      }
      message = several
          ? 'Saved $done videos to Movies/Single Scene'
          : 'Saved to Movies/Single Scene';
    } on PlatformException catch (e) {
      kind = e.code == 'cancelled' ? NoticeKind.info : NoticeKind.error;
      message = [
        if (e.code == 'cancelled')
          'Export cancelled'
        else
          'Export failed: ${e.message}',
        if (done > 0) '$done of ${timelines.length} were saved',
      ].join('. ');
    } finally {
      _work.end();
    }
    widget.onDone?.call(message, kind);
    if (!mounted) return;
    setState(() {
      _running = false;
      _current = null;
      _message = message;
      _saved = several ? null : saved;
    });
  }

  /// Phones play 10-bit video only as HEVC.
  ExportSettings _settingsFor(Timeline t) => t.hdr && _settings.h264
      ? ExportSettings(quality: _settings.quality)
      : _settings;

  Future<String> _exportOne(Timeline t, {required bool more}) {
    final name = exportName(widget.project, t);
    if (_copies && t == widget.timeline) {
      return widget.engine.copyOriginal(_original!, name, more: more);
    }
    final (width, height) = scaledSize(t, _size);
    return widget.engine.export(
      sceneOf(widget.project, t, width: width, height: height),
      name,
      _settingsFor(t),
      more: more,
    );
  }

  Widget _others(List<Timeline> others) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Also export', style: Theme.of(context).textTheme.titleSmall),
        Wrap(
          spacing: 8,
          children: [
            for (final t in others)
              FilterChip(
                label: Text(t.name),
                selected: _also.contains(t.id),
                onSelected: _running
                    ? null
                    : (v) => setState(
                        () => v ? _also.add(t.id) : _also.remove(t.id),
                      ),
              ),
          ],
        ),
      ],
    ),
  );

  List<Widget> _choices(
    int width,
    int height,
    EncoderFacts? encoder,
    List<String> missing,
  ) {
    final small = Theme.of(context).textTheme.bodySmall;
    final losses = exportLosses(
      widget.project,
      widget.timeline,
      width,
      height,
      _settings,
    );
    return [
      SegmentedButton<int>(
        segments: [
          for (final MapEntry(:key, :value) in _sizes.entries)
            ButtonSegment(
              value: key,
              label: Text(value),
              enabled: _encoders?[key] != null,
            ),
        ],
        selected: {_size},
        onSelectionChanged: _running
            ? null
            : (s) => setState(() => _size = s.single),
      ),
      const SizedBox(height: 8),
      SegmentedButton<ExportQuality>(
        showSelectedIcon: false,
        segments: [
          for (final q in ExportQuality.values)
            ButtonSegment(value: q, label: Text(q.label)),
        ],
        selected: {_settings.quality},
        onSelectionChanged: _running
            ? null
            : (s) => _choose(
                ExportSettings(h264: _settings.h264, quality: s.single),
              ),
      ),
      const SizedBox(height: 8),
      // Phones play 10-bit video only as HEVC.
      if (!widget.timeline.hdr)
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: false, label: Text('HEVC')),
            ButtonSegment(value: true, label: Text('H.264')),
          ],
          selected: {_settings.h264},
          onSelectionChanged: _running
              ? null
              : (s) => _choose(
                  ExportSettings(h264: s.single, quality: _settings.quality),
                ),
        ),
      const SizedBox(height: 12),
      Text(
        [
          '$width × $height',
          if (encoder != null)
            '${encoder.format}${widget.timeline.hdr ? ' HDR' : ''}, '
                '${encoder.bitRate ~/ 1000000} Mbit/s',
        ].join(', '),
        textAlign: TextAlign.center,
      ),
      if (missing.isNotEmpty)
        Text(
          'This device cannot export ${missing.join(' or ')}'
          '${widget.timeline.hdr ? ' in HDR' : ''}',
          textAlign: TextAlign.center,
        ),
      for (final loss in losses)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            children: [
              const Icon(SceneIcons.info, size: 18),
              const SizedBox(width: 8),
              Expanded(child: Text(loss, style: small)),
            ],
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final (width, height) = scaledSize(widget.timeline, _size);
    final encoder = _encoders?[_size];
    final missing = [
      for (final MapEntry(:key, :value) in _sizes.entries)
        if (_encoders != null && _encoders![key] == null) value,
    ];
    final others = [
      for (final t in widget.project.timelines)
        if (t.id != widget.timeline.id && t.duration > 0) t,
    ];
    return PopScope(
      canPop: !_running,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Export ${widget.timeline.name}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              ExportStrip(exports: widget.exports, enabled: !_running),
              if (_original != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Exact copy of the original'),
                  subtitle: const Text(
                    'Nothing was changed, so it can be saved without any loss, '
                    'in its own size and frame rate',
                  ),
                  value: _copies,
                  onChanged: _running
                      ? null
                      : (v) => setState(() => _copies = v),
                ),
              if (!_copies || _also.isNotEmpty)
                ..._choices(width, height, encoder, missing),
              if (others.isNotEmpty) _others(others),
              const SizedBox(height: 16),
              if (_running) ...[
                if (_current case final current?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(current, textAlign: TextAlign.center),
                  ),
                ListenableBuilder(
                  listenable: _work,
                  builder: (_, _) =>
                      LinearProgressIndicator(value: _work.now?.part ?? 0),
                ),
                const SizedBox(height: 16),
                if (widget.onLeave case final leave?) ...[
                  FilledButton(
                    onPressed: leave,
                    child: const Text('Run in background'),
                  ),
                  const SizedBox(height: 8),
                ],
                OutlinedButton(
                  onPressed: () => unawaited(widget.engine.cancelExport()),
                  child: const Text('Cancel'),
                ),
              ] else ...[
                if (_message != null) ...[
                  Text(_message!, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                ],
                if (_saved case final saved?) ...[
                  OutlinedButton.icon(
                    onPressed: () => unawaited(widget.engine.share(saved)),
                    icon: const Icon(SceneIcons.share),
                    label: const Text('Share'),
                  ),
                  const SizedBox(height: 8),
                ],
                FilledButton(
                  onPressed: encoder == null && !_copies ? null : _export,
                  child: const Text('Export'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
