import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import '../engine/media_engine.dart';

/// Exports one timeline to the gallery.
class ExportSheet extends StatefulWidget {
  const ExportSheet({
    super.key,
    required this.engine,
    required this.project,
    required this.timeline,
  });

  final MediaEngine engine;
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

  /// Where the finished video is in the gallery.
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

  Future<void> _export() async {
    setState(() {
      _running = true;
      _message = null;
      _saved = null;
    });
    final (width, height) = scaledSize(widget.timeline, _size);
    final name = '${widget.project.name} - ${widget.timeline.name}'.replaceAll(
      RegExp(r'[\\/:*?"<>|]'),
      '_',
    );
    String? message;
    String? saved;
    try {
      saved = _copies
          ? await widget.engine.copyOriginal(_original!, name)
          : await widget.engine.export(
              sceneOf(
                widget.project,
                widget.timeline,
                width: width,
                height: height,
              ),
              name,
              _settings,
            );
      message = 'Saved to Movies/Single Scene';
    } on PlatformException catch (e) {
      message = e.code == 'cancelled'
          ? 'Export cancelled'
          : 'Export failed: ${e.message}';
    }
    if (!mounted) return;
    setState(() {
      _running = false;
      _message = message;
      _saved = saved;
    });
  }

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
              const Icon(Icons.info_outline, size: 18),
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
              if (!_copies) ..._choices(width, height, encoder, missing),
              const SizedBox(height: 16),
              if (_running) ...[
                StreamBuilder(
                  stream: widget.engine.exportProgress,
                  builder: (context, snapshot) =>
                      LinearProgressIndicator(value: snapshot.data ?? 0),
                ),
                const SizedBox(height: 16),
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
                    icon: const Icon(Icons.share),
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
