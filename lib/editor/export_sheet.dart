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

  /// What this device can do for each size. Null while it is being checked.
  Map<int, EncoderFacts?>? _encoders;
  var _running = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    final found = <int, EncoderFacts?>{};
    for (final size in _sizes.keys) {
      final (width, height) = scaledSize(widget.timeline, size);
      found[size] = await widget.engine.encoderFor(
        width,
        height,
        widget.timeline.frameRate,
      );
    }
    if (mounted) setState(() => _encoders = found);
  }

  Future<void> _export() async {
    setState(() {
      _running = true;
      _message = null;
    });
    final (width, height) = scaledSize(widget.timeline, _size);
    String? message;
    try {
      await widget.engine.export(
        sceneOf(widget.project, widget.timeline, width: width, height: height),
        '${widget.project.name} - ${widget.timeline.name}'.replaceAll(
          RegExp(r'[\\/:*?"<>|]'),
          '_',
        ),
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
    });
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
        child: Padding(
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
              const SizedBox(height: 12),
              Text(
                [
                  '$width × $height',
                  if (encoder != null)
                    '${encoder.format}, ${encoder.bitRate ~/ 1000000} Mbit/s',
                ].join(', '),
                textAlign: TextAlign.center,
              ),
              if (missing.isNotEmpty)
                Text(
                  'This device cannot export ${missing.join(' or ')}',
                  textAlign: TextAlign.center,
                ),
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
                FilledButton(
                  onPressed: encoder == null ? null : _export,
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
