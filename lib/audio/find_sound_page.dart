import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import '../editor/editor_controller.dart';
import 'audio_source.dart';

/// "3:07" or "1:02:03".
String clockTime(int ticks) {
  final seconds = ticks ~/ ticksPerSecond;
  String two(int n) => '$n'.padLeft(2, '0');
  final minutes = seconds ~/ 60;
  return minutes < 60
      ? '$minutes:${two(seconds % 60)}'
      : '${minutes ~/ 60}:${two(minutes % 60)}:${two(seconds % 60)}';
}

/// Searches YouTube, plays what it finds, and adds a part of it.
class FindSoundPage extends StatefulWidget {
  const FindSoundPage({
    super.key,
    required this.controller,
    required this.source,
  });
  final EditorController controller;
  final AudioSourceProvider source;

  @override
  State<FindSoundPage> createState() => _FindSoundPageState();
}

class _FindSoundPageState extends State<FindSoundPage> {
  final _words = TextEditingController();
  List<FoundSound>? _found;
  String? _problem;
  var _searching = false;

  /// Counts searches, so that a slow old one cannot replace a newer one.
  var _search = 0;

  /// What is heard, and whether it is still on its way.
  FoundSound? _heard;
  var _opening = false;

  FoundSound? _fetching;

  @override
  void dispose() {
    if (_fetching case final sound?) unawaited(widget.source.cancel(sound));
    _stopFetchingHeard();
    unawaited(widget.controller.stopListening());
    _words.dispose();
    super.dispose();
  }

  Future<void> _find() async {
    final words = _words.text.trim();
    if (words.isEmpty) return;
    FocusScope.of(context).unfocus();
    final search = ++_search;
    setState(() {
      _searching = true;
      _problem = null;
    });
    List<FoundSound>? found;
    String? problem;
    try {
      found = await widget.source.search(words);
      if (found.isEmpty) problem = 'Nothing found';
    } on PlatformException catch (e) {
      problem = e.message ?? 'The search failed';
    }
    if (!mounted || search != _search) return;
    setState(() {
      _searching = false;
      _found = found;
      _problem = problem;
    });
  }

  void _stopFetchingHeard() {
    final heard = _heard;
    if (heard == null || !_opening || heard.id == _fetching?.id) return;
    unawaited(widget.source.cancel(heard));
  }

  Future<void> _hear(FoundSound sound) async {
    _stopFetchingHeard();
    if (_heard?.id == sound.id) {
      setState(() => _heard = null);
      return widget.controller.stopListening();
    }
    setState(() {
      _heard = sound;
      _opening = true;
    });
    try {
      await widget.controller.stopListening();
      final file = await widget.source.download(sound);
      if (!mounted || _heard != sound) return;
      await widget.controller.listen(file);
      if (mounted && _heard == sound) setState(() => _opening = false);
    } on PlatformException catch (e) {
      if (!mounted || _heard != sound) return;
      setState(() => _heard = null);
      if (e.code == 'cancelled') return;
      _say(e.message ?? 'Could not play');
    }
  }

  Future<void> _add(FoundSound sound) async {
    if (_fetching != null) return;
    // Before it stops being heard, so that what it is fetching goes on.
    _fetching = sound;
    _stopFetchingHeard();
    setState(() => _heard = null);
    unawaited(widget.controller.stopListening());
    String? path;
    try {
      path = await widget.source.download(sound);
    } on PlatformException catch (e) {
      if (mounted && e.code != 'cancelled') {
        _say(e.message ?? 'The import failed');
      }
    }
    if (!mounted) return;
    setState(() => _fetching = null);
    if (path == null) return;
    final part = await showModalBottomSheet<(int, int)>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          PartSheet(controller: widget.controller, path: path!, sound: sound),
    );
    if (part == null || !mounted) return;
    final added = await widget.controller.addFoundSound(
      path,
      title: sound.title,
      author: sound.author,
      address: sound.address,
      from: part.$1,
      length: part.$2 - part.$1,
    );
    if (added && mounted) Navigator.pop(context);
  }

  void _say(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: TextField(
        controller: _words,
        autofocus: true,
        textInputAction: TextInputAction.search,
        decoration: const InputDecoration(
          hintText: 'Search YouTube, or paste a link',
          border: InputBorder.none,
        ),
        onSubmitted: (_) => unawaited(_find()),
      ),
      actions: [
        IconButton(
          tooltip: 'Search',
          icon: const Icon(Icons.search),
          onPressed: () => unawaited(_find()),
        ),
      ],
    ),
    body: _searching
        ? const Center(child: CircularProgressIndicator())
        : _problem != null || _found == null
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                _problem ??
                    'Only publish music that you have the rights to use.',
                textAlign: TextAlign.center,
              ),
            ),
          )
        : ListView(children: [for (final sound in _found!) _row(sound)]),
    bottomNavigationBar: _fetching == null ? null : _progressBar(),
  );

  Widget _row(FoundSound sound) {
    final heard = _heard?.id == sound.id;
    return ListTile(
      leading: SizedBox(
        width: 80,
        height: 45,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (sound.picture case final picture?)
              Image.network(
                picture,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox(),
              ),
            const ColoredBox(color: Colors.black38),
            if (heard && _opening)
              const Center(
                child: SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              Icon(
                heard ? Icons.stop : Icons.play_arrow,
                semanticLabel: heard ? 'Stop' : 'Listen',
              ),
          ],
        ),
      ),
      title: Text(sound.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [?sound.author, clockTime(sound.duration)].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: IconButton(
        tooltip: 'Add',
        icon: const Icon(Icons.add),
        onPressed: _fetching == null ? () => unawaited(_add(sound)) : null,
      ),
      onTap: () => unawaited(_hear(sound)),
    );
  }

  Widget _progressBar() => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: StreamBuilder(
              stream: widget.source.progress.where(
                (p) => p.$1 == _fetching?.id,
              ),
              builder: (_, progress) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _fetching!.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 8),
                  // YouTube needs some seconds before the first part arrives.
                  LinearProgressIndicator(value: progress.data?.$2),
                ],
              ),
            ),
          ),
          TextButton(
            onPressed: () => unawaited(widget.source.cancel(_fetching!)),
            child: const Text('Cancel'),
          ),
        ],
      ),
    ),
  );
}

/// Chooses which part of a sound to add. Returns its start and end in ticks.
class PartSheet extends StatefulWidget {
  const PartSheet({
    super.key,
    required this.controller,
    required this.path,
    required this.sound,
  });
  final EditorController controller;
  final String path;
  final FoundSound sound;

  @override
  State<PartSheet> createState() => _PartSheetState();
}

class _PartSheetState extends State<PartSheet> {
  late final Future<Uint8List?> _peaks = widget.controller.peaksOf(widget.path);
  late RangeValues _part;
  var _playing = false;

  double get _length => widget.sound.duration.toDouble();

  @override
  void initState() {
    super.initState();
    final room =
        widget.controller.timeline.duration - widget.controller.position.value;
    // As long as the rest of the video, which is what most people want.
    _part = RangeValues(
      0,
      room >= ticksPerSecond ? min(room.toDouble(), _length) : _length,
    );
  }

  @override
  void dispose() {
    unawaited(widget.controller.stopListening());
    super.dispose();
  }

  /// Moving the start keeps the length, so that a part can be looked for.
  void _change(RangeValues next) {
    final length = _part.end - _part.start;
    setState(() {
      _part = next.start != _part.start
          ? RangeValues(next.start, min(next.start + length, _length))
          : next;
    });
  }

  /// Puts the middle of the part at a place on the waveform.
  void _moveTo(double x, double width) {
    const side = _PartPainter.side;
    final length = _part.end - _part.start;
    final middle = (x - side) / (width - 2 * side) * _length;
    final start = (middle - length / 2).clamp(0.0, _length - length);
    setState(() => _part = RangeValues(start, start + length));
  }

  void _listenAgain() {
    if (!_playing) return;
    unawaited(widget.controller.listen(widget.path, from: _part.start.round()));
  }

  Future<void> _listen() async {
    if (_playing) {
      setState(() => _playing = false);
      return widget.controller.stopListening();
    }
    setState(() => _playing = true);
    try {
      await widget.controller.listen(widget.path, from: _part.start.round());
    } on PlatformException {
      if (mounted) setState(() => _playing = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.sound.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 16),
          FutureBuilder(
            future: _peaks,
            builder: (_, peaks) => LayoutBuilder(
              builder: (_, box) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) {
                  _moveTo(d.localPosition.dx, box.maxWidth);
                  _listenAgain();
                },
                onHorizontalDragUpdate: (d) =>
                    _moveTo(d.localPosition.dx, box.maxWidth),
                onHorizontalDragEnd: (_) => _listenAgain(),
                child: CustomPaint(
                  size: Size(box.maxWidth, 56),
                  painter: _PartPainter(
                    peaks.data,
                    _part.start / _length,
                    _part.end / _length,
                    Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ),
          ),
          RangeSlider(
            values: _part,
            max: _length,
            labels: RangeLabels(
              clockTime(_part.start.round()),
              clockTime(_part.end.round()),
            ),
            onChanged: _change,
            onChangeEnd: (_) => _listenAgain(),
          ),
          Row(
            children: [
              IconButton(
                tooltip: _playing ? 'Stop' : 'Listen from the start',
                icon: Icon(_playing ? Icons.stop : Icons.play_arrow),
                onPressed: () => unawaited(_listen()),
              ),
              Expanded(
                child: Text(
                  '${clockTime(_part.start.round())} to '
                  '${clockTime(_part.end.round())}',
                ),
              ),
              FilledButton(
                onPressed: _part.end - _part.start < ticksPerSecond ~/ 10
                    ? null
                    : () => Navigator.pop(context, (
                        _part.start.round(),
                        _part.end.round(),
                      )),
                child: const Text('Add'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// How loud the whole sound is, with the chosen part in colour.
class _PartPainter extends CustomPainter {
  _PartPainter(this.peaks, this.from, this.to, this.color);
  final Uint8List? peaks;
  final double from;
  final double to;
  final Color color;

  // The same distance from the sides as the slider's track.
  static const side = 24.0;

  @override
  void paint(Canvas canvas, Size size) {
    final peaks = this.peaks;
    if (peaks == null || peaks.isEmpty) return;
    final width = size.width - 2 * side;
    const step = 3.0;
    for (var x = 0.0; x < width; x += step) {
      final a = (x / width * peaks.length).floor();
      final b = min(((x + step) / width * peaks.length).ceil(), peaks.length);
      var peak = 0;
      for (var i = a; i < b; i++) {
        peak = max(peak, peaks[i]);
      }
      final half = max(0.5, peak / 255 * size.height / 2);
      final inside = x / width >= from && x / width < to;
      canvas.drawLine(
        Offset(side + x, size.height / 2 - half),
        Offset(side + x, size.height / 2 + half),
        Paint()
          ..color = inside ? color : Colors.white24
          ..strokeWidth = step - 1,
      );
    }
  }

  @override
  bool shouldRepaint(_PartPainter old) =>
      peaks != old.peaks || from != old.from || to != old.to;
}
