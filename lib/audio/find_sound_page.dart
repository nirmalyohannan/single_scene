import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import '../editor/editor_controller.dart';
import '../theme.dart';
import '../widgets/scene_icons.dart';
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

  @override
  void dispose() {
    unawaited(widget.source.clear());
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

  Future<void> _open(FoundSound sound) async {
    final part = await showModalBottomSheet<SoundPart>(
      context: context,
      isScrollControlled: true,
      builder: (_) => PartSheet(
        controller: widget.controller,
        source: widget.source,
        sound: sound,
      ),
    );
    if (part == null || !mounted) return;
    final added = await widget.controller.addFoundSound(
      part.path,
      title: sound.title,
      author: sound.author,
      address: sound.address,
      from: part.from,
      length: part.to - part.from,
    );
    if (added && mounted) Navigator.pop(context);
  }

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
          icon: const Icon(SceneIcons.search),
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
  );

  Widget _row(FoundSound sound) => ListTile(
    leading: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 80,
        height: 45,
        child: switch (sound.picture) {
          null => const ColoredBox(color: SceneColors.track),
          final picture => Image.network(
            picture,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) =>
                const ColoredBox(color: SceneColors.track),
          ),
        },
      ),
    ),
    title: Text(sound.title, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      [?sound.author, clockTime(sound.duration)].join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    onTap: () => unawaited(_open(sound)),
  );
}

/// The file of a sound, and the start and end of the wanted part in ticks.
typedef SoundPart = ({String path, int from, int to});

/// Fetches a sound, plays it, and lets the user choose which part to add.
/// Returns a [SoundPart].
class PartSheet extends StatefulWidget {
  const PartSheet({
    super.key,
    required this.controller,
    required this.source,
    required this.sound,
  });
  final EditorController controller;
  final AudioSourceProvider source;
  final FoundSound sound;

  @override
  State<PartSheet> createState() => _PartSheetState();
}

class _PartSheetState extends State<PartSheet> {
  /// Null until the sound has arrived.
  String? _path;
  String? _problem;
  Future<Uint8List?>? _peaks;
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
    unawaited(_fetch());
  }

  Future<void> _fetch() async {
    try {
      final path = await widget.source.download(widget.sound);
      if (!mounted) return;
      setState(() {
        _path = path;
        _peaks = widget.controller.peaksOf(path);
      });
      await _listen();
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() => _problem = e.message ?? 'The sound could not be fetched');
    }
  }

  void _retry() {
    setState(() => _problem = null);
    unawaited(_fetch());
  }

  @override
  void dispose() {
    if (_path == null && _problem == null) {
      unawaited(widget.source.cancel(widget.sound));
    }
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
    unawaited(widget.controller.listen(_path!, from: _part.start.round()));
  }

  Future<void> _listen() async {
    if (_playing) {
      setState(() => _playing = false);
      return widget.controller.stopListening();
    }
    setState(() => _playing = true);
    try {
      await widget.controller.listen(_path!, from: _part.start.round());
    } on PlatformException {
      if (mounted) setState(() => _playing = false);
    }
  }

  Widget _waiting() => switch (_problem) {
    null => StreamBuilder(
      stream: widget.source.progress.where((p) => p.$1 == widget.sound.id),
      // YouTube needs some seconds before the first part arrives.
      builder: (_, progress) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: LinearProgressIndicator(
          value: progress.data?.$2,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    ),
    final problem => Row(
      children: [
        Expanded(
          child: Text(problem, maxLines: 3, overflow: TextOverflow.ellipsis),
        ),
        TextButton(onPressed: _retry, child: const Text('Try again')),
      ],
    ),
  };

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
          if (_path == null)
            SizedBox(height: 56, child: Center(child: _waiting()))
          else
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
                icon: Icon(_playing ? SceneIcons.stop : SceneIcons.play),
                onPressed: _path == null ? null : () => unawaited(_listen()),
              ),
              Expanded(
                child: Text(
                  '${clockTime(_part.start.round())} to '
                  '${clockTime(_part.end.round())}',
                ),
              ),
              FilledButton(
                onPressed:
                    _path == null ||
                        _part.end - _part.start < ticksPerSecond ~/ 10
                    ? null
                    : () => Navigator.pop<SoundPart>(context, (
                        path: _path!,
                        from: _part.start.round(),
                        to: _part.end.round(),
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
