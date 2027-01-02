import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import '../data/space.dart' show sizeInWords;
import '../editor/editor_controller.dart';
import '../theme.dart';
import '../widgets/choice_row.dart';
import '../widgets/scene_icons.dart';
import '../widgets/setting_slider.dart';
import 'audio_source.dart';
import 'find_sound_page.dart';
import 'playlist_pages.dart';
import 'search_filter.dart';
import 'try_out.dart';

/// "3:07.4".
String exactTime(int ticks) =>
    '${clockTime(ticks)}.${ticks * 10 ~/ ticksPerSecond % 10}';

/// Plays a found sound or video together with the open timeline, to choose its
/// part and its place before it is added. Returns true once it is.
class ReviewPage extends StatefulWidget {
  const ReviewPage({
    super.key,
    required this.controller,
    required this.source,
    required this.found,
    this.video = false,
  });
  final EditorController controller;
  final AudioSourceProvider source;
  final FoundSound found;
  final bool video;

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  late final _try = TryOut(
    _c,
    length: widget.found.duration,
    video: widget.video,
  );
  String? _path;
  String? _problem;
  Uint8List? _peaks;

  /// The sizes of a video, the one that is played and the one to add.
  var _sizes = <VideoQuality>[];
  VideoQuality? _shown;
  VideoQuality? _wanted;

  /// Set while the wanted size is fetched and added.
  var _adding = false;

  /// What is on its way, to stop it when the page is closed.
  (VideoQuality?,)? _coming;

  EditorController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(_fetch());
  }

  @override
  void dispose() {
    if (_coming case (final size,)) {
      unawaited(widget.source.cancel(widget.found, size));
    }
    _try.dispose();
    super.dispose();
  }

  Future<String> _download(VideoQuality? size) async {
    final coming = _coming = (size,);
    try {
      return await widget.source.download(widget.found, size);
    } finally {
      if (identical(_coming, coming)) _coming = null;
    }
  }

  Future<void> _fetch() async {
    try {
      if (widget.video && _sizes.isEmpty) {
        _sizes = await widget.source.qualities(widget.found);
        if (!mounted) return;
        if (_sizes.isEmpty) {
          throw PlatformException(
            code: 'failed',
            message: 'This video cannot be fetched without losing quality',
          );
        }
        setState(() {
          final t = _c.timeline;
          _wanted = VideoQuality.fitting(_sizes, min(t.width, t.height));
          _shown = VideoQuality.quick(_sizes);
        });
      }
      final path = await _download(_shown);
      if (!mounted) return;
      final facts = await _c.factsOf(path);
      if (!mounted) return;
      if (facts == null) {
        throw PlatformException(
          code: 'failed',
          message: 'The phone cannot play this file',
        );
      }
      await _try.setFile(path, facts);
      if (!mounted) return;
      setState(() => _path = path);
      if (!_c.playing) _c.togglePlay();
      final peaks = await _c.peaksOf(path);
      if (mounted) setState(() => _peaks = peaks);
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() => _problem = e.message ?? 'It could not be fetched');
    }
  }

  void _retry() {
    setState(() => _problem = null);
    unawaited(_fetch());
  }

  Future<void> _add() async {
    if (_c.playing) _c.togglePlay();
    setState(() {
      _adding = true;
      _problem = null;
    });
    try {
      var path = _path!;
      if (_wanted?.lines != _shown?.lines) path = await _download(_wanted);
      if (!mounted) return;
      final alone = _try.alone;
      final added = await _c.addFoundSound(
        path,
        title: widget.found.title,
        author: widget.found.author,
        address: widget.found.address,
        from: _try.from,
        length: _try.to - _try.from,
        at: alone ? null : _try.start,
        volume: _try.volume,
        onTop: widget.video && !alone,
      );
      if (!mounted) return;
      if (added) return Navigator.pop(context, true);
    } on PlatformException catch (e) {
      if (!mounted) return;
      _problem = e.message ?? 'It could not be fetched';
    }
    setState(() => _adding = false);
  }

  Widget _preview() => ListenableBuilder(
    listenable: _c,
    builder: (_, _) {
      final texture = _c.textureId;
      final shown = _c.shown;
      return Center(
        child: AspectRatio(
          aspectRatio: shown.width / shown.height,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: GestureDetector(
              onTap: _c.togglePlay,
              child: ColoredBox(
                color: Colors.black,
                child: texture == null ? null : Texture(textureId: texture),
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _waiting(VideoQuality? size) => StreamBuilder(
    stream: widget.source.progress.where(
      (p) => p.$1 == widget.found.keyOf(size),
    ),
    // YouTube needs some seconds before the first part arrives.
    builder: (_, progress) => Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        Text(
          _adding && size != null
              ? 'Fetching ${size.label}…'
              : widget.video
              ? 'Fetching the video…'
              : 'Fetching the sound…',
          style: const TextStyle(color: SceneColors.muted, fontSize: 12),
        ),
        LinearProgressIndicator(
          value: progress.data?.$2,
          borderRadius: BorderRadius.circular(2),
        ),
      ],
    ),
  );

  Widget _label(String text, [String? value]) => Padding(
    padding: const EdgeInsets.only(top: 10, bottom: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        if (value != null)
          Text(value, style: const TextStyle(color: SceneColors.muted)),
      ],
    ),
  );

  /// The place in the open timeline, with the stretch where the sound is.
  Widget _videoLine() => ValueListenableBuilder(
    valueListenable: _c.position,
    builder: (_, now, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label('Your video', '${exactTime(now)} / ${exactTime(_try.end)}'),
        _Line(
          label: 'Place in your video',
          height: 28,
          from: 0,
          to: _try.end,
          now: now,
          marked: (_try.start, _try.start + _try.to - _try.from),
          onMoved: (at, done) => _try.moveVideo(at, done: done),
        ),
      ],
    ),
  );

  Widget _between() => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      children: [
        IconButton(
          tooltip: _try.together
              ? 'They move together. Tap to move one alone'
              : 'They move alone. Tap to move both together',
          isSelected: _try.together,
          onPressed: () => _try.together = !_try.together,
          icon: const Icon(SceneIcons.unlinked),
          selectedIcon: const Icon(SceneIcons.linked),
        ),
        Expanded(
          child: Text(
            _try.together
                ? 'Starts at ${exactTime(_try.start)} of your video'
                : 'Starts at ${exactTime(_try.start)}. Move either line to '
                      'line them up',
            style: const TextStyle(fontSize: 12),
          ),
        ),
        for (final (label, text, by) in const [
          ('A frame earlier', '−1', -1),
          ('A frame later', '+1', 1),
        ])
          TextButton(
            onPressed: () => _try.setStart(
              _try.start + _c.timeline.frameRate.toTicks(by.abs()) * by,
            ),
            style: TextButton.styleFrom(
              minimumSize: const Size(40, 36),
              padding: EdgeInsets.zero,
            ),
            child: Text(text, semanticsLabel: label),
          ),
        IconButton(
          tooltip: 'Start at this moment of your video',
          onPressed: () => _try.setStart(_c.position.value),
          icon: const Icon(SceneIcons.startHere),
        ),
      ],
    ),
  );

  /// The chosen part over its whole length, with the place that plays.
  Widget _partLine() => ValueListenableBuilder(
    valueListenable: _c.position,
    builder: (_, _, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label(
          widget.video ? 'The chosen part' : 'The sound',
          '${exactTime(_try.heard - _try.from)} / '
          '${exactTime(_try.to - _try.from)}',
        ),
        _Line(
          label: 'Place in the chosen part',
          height: 52,
          from: _try.from,
          to: _try.to,
          now: _try.heard,
          peaks: _peaks,
          length: _try.media?.duration ?? _try.length,
          faded: !_try.inside,
          onMoved: (at, done) => _try.moveSound(at, done: done),
        ),
      ],
    ),
  );

  /// All of it, to choose the part.
  Widget _trimmer() {
    final length = _try.length.toDouble();
    void change(RangeValues next, {required bool done}) {
      final from = next.start.round();
      // Moving the start keeps the length, so that a part can be looked for.
      _try.setPart(
        from,
        from != _try.from
            ? min(from + _try.to - _try.from, _try.length)
            : next.end.round(),
        done: done,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label('Trim', '${clockTime(_try.from)} to ${clockTime(_try.to)}'),
        // By ear, which is finer than the handles in a long mix.
        Row(
          spacing: 8,
          children: [
            for (final (label, trim) in [
              ('Begin at this moment', _try.trimStart),
              ('End at this moment', _try.trimEnd),
            ])
              Expanded(
                child: OutlinedButton(
                  onPressed: trim,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                  child: Text(label),
                ),
              ),
          ],
        ),
        Stack(
          alignment: Alignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: CustomPaint(
                size: const Size(double.infinity, 40),
                painter: _Peaks(
                  peaks: _peaks,
                  from: 0,
                  to: _try.length,
                  length: _try.media?.duration ?? _try.length,
                  marked: (_try.from, _try.to),
                ),
              ),
            ),
            RangeSlider(
              values: RangeValues(
                _try.from.toDouble(),
                _try.to.toDouble().clamp(0, length),
              ),
              max: length,
              labels: RangeLabels(clockTime(_try.from), clockTime(_try.to)),
              onChanged: (v) => change(v, done: false),
              onChangeEnd: (_) => _try.setPart(_try.from, _try.to),
            ),
          ],
        ),
      ],
    );
  }

  Widget _mix() {
    final tracks = _try.tracks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_try.alone && tracks.isNotEmpty)
          ChoiceRow(label: 'Hear also', [
            for (final (id, name) in tracks)
              FilterChip(
                showCheckmark: false,
                avatar: Icon(
                  _try.muted.contains(id) ? SceneIcons.mute : SceneIcons.sound,
                  size: 18,
                  color: _try.muted.contains(id)
                      ? SceneColors.muted
                      : Colors.black,
                ),
                label: Text(name),
                selected: !_try.muted.contains(id),
                onSelected: (on) => _try.mute(id, !on),
              ),
          ]),
        const SizedBox(height: 6),
        if (_try.media?.hasAudio ?? true)
          SettingSlider(
            label: 'Its volume',
            value: _try.volume,
            min: 0,
            max: 2,
            normal: 1,
            format: (v) => '${(v * 100).round()}%',
            onChanged: (v) => _try.setVolume(v, done: false),
            onEnd: () => _try.setVolume(_try.volume),
          ),
      ],
    );
  }

  Widget _videoChoices() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_sizes.isNotEmpty)
        ChoiceRow([
          for (final size in _sizes)
            ChoiceChip(
              showCheckmark: false,
              label: Text(
                size.bytes == 0
                    ? size.label
                    : '${size.label} · ${sizeInWords(size.bytes)}',
              ),
              selected: size == _wanted,
              onSelected: _adding
                  ? null
                  : (_) => setState(() => _wanted = size),
            ),
        ]),
      if (_try.total > 0)
        ChoiceRow(label: 'Place', [
          for (final (alone, name) in const [
            (true, 'After your video'),
            (false, 'Over your video'),
          ])
            ChoiceChip(
              showCheckmark: false,
              label: Text(name),
              selected: _try.alone == alone,
              onSelected: (_) => _try.alone = alone,
            ),
        ]),
    ],
  );

  Widget _transport() => ListenableBuilder(
    listenable: _c,
    builder: (_, _) => Row(
      children: [
        IconButton(
          tooltip: 'Again and again',
          isSelected: _try.again,
          onPressed: () => _try.again = !_try.again,
          icon: Icon(
            SceneIcons.again,
            color: _try.again ? Colors.white : SceneColors.muted,
          ),
        ),
        IconButton(
          tooltip: widget.video
              ? 'Play from where it starts'
              : 'Play from where the sound starts',
          onPressed: _try.playSound,
          icon: const Icon(SceneIcons.toStart),
        ),
        const Spacer(),
        IconButton.filled(
          tooltip: _c.playing ? 'Pause' : 'Play',
          iconSize: 28,
          style: onWhiteButton,
          onPressed: _c.togglePlay,
          icon: Icon(_c.playing ? SceneIcons.pause : SceneIcons.play),
        ),
        const Spacer(),
        const SizedBox(width: 24),
        FilledButton(
          onPressed: _path == null || _adding ? null : _add,
          child: const Text('Add'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.found.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16),
          ),
          if (widget.found.author case final author?)
            Text(
              author,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: SceneColors.muted),
            ),
        ],
      ),
      actions: [
        if (!widget.video)
          KeepButton(playlists: _c.playlists, sound: widget.found),
      ],
    ),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: _try,
        builder: (context, _) => LayoutBuilder(
          builder: (context, room) => Column(
            children: [
              // The rest scrolls where there is too little room for both.
              SizedBox(
                height: room.maxHeight * 0.38,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _preview(),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!_try.alone) ...[_videoLine(), _between()],
                      if (_path != null) ...[
                        _partLine(),
                        _trimmer(),
                      ] else if (_problem case final problem?)
                        _Problem(problem, onRetry: _retry)
                      else
                        SizedBox(height: 76, child: _waiting(_shown)),
                      if (widget.video) _videoChoices(),
                      _mix(),
                    ],
                  ),
                ),
              ),
              // In view wherever the rest is scrolled to.
              if (_path != null && (_adding || _problem != null))
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: switch (_problem) {
                    null => _waiting(_wanted),
                    final problem => _Problem(problem),
                  },
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: _transport(),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Problem extends StatelessWidget {
  const _Problem(this.text, {this.onRetry});
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Row(
      children: [
        Expanded(
          child: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis),
        ),
        if (onRetry != null)
          TextButton(onPressed: onRetry, child: const Text('Try again')),
      ],
    ),
  );
}

/// A stretch of time from [from] to [to], where a finger chooses the moment.
class _Line extends StatelessWidget {
  const _Line({
    required this.label,
    required this.height,
    required this.from,
    required this.to,
    required this.now,
    this.marked,
    this.peaks,
    this.length = 1,
    this.faded = false,
    required this.onMoved,
  });
  final String label;
  final double height;
  final int from;
  final int to;
  final int now;

  /// A part in another colour.
  final (int, int)? marked;

  /// How loud all of it is, which lasts [length].
  final Uint8List? peaks;
  final int length;
  final bool faded;

  /// The moment, and whether the finger is up again.
  final void Function(int at, bool done) onMoved;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      int at(Offset p) =>
          from + ((p.dx / room.maxWidth).clamp(0.0, 1.0) * (to - from)).round();
      var last = now;
      return Semantics(
        container: true,
        label: label,
        slider: true,
        value: clockTime(now),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => onMoved(at(d.localPosition), true),
          onHorizontalDragStart: (d) =>
              onMoved(last = at(d.localPosition), false),
          onHorizontalDragUpdate: (d) =>
              onMoved(last = at(d.localPosition), false),
          onHorizontalDragEnd: (d) => onMoved(last, true),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: ColoredBox(
              color: SceneColors.box,
              child: CustomPaint(
                size: Size(room.maxWidth, height),
                painter: _Peaks(
                  peaks: peaks,
                  from: from,
                  to: to,
                  length: length,
                  marked: marked,
                  now: now,
                  faded: faded,
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _Peaks extends CustomPainter {
  _Peaks({
    required this.peaks,
    required this.from,
    required this.to,
    required this.length,
    this.marked,
    this.now,
    this.faded = false,
  });
  final Uint8List? peaks;
  final int from;
  final int to;
  final int length;
  final (int, int)? marked;
  final int? now;
  final bool faded;

  @override
  void paint(Canvas canvas, Size size) {
    if (to <= from) return;
    double x(int ticks) => (ticks - from) / (to - from) * size.width;
    final peaks = this.peaks;
    final marked = this.marked;
    if (peaks == null || peaks.isEmpty) {
      if (marked != null) {
        canvas.drawRRect(
          RRect.fromLTRBR(
            max(0, x(marked.$1)),
            size.height * 0.25,
            min(size.width, x(marked.$2)),
            size.height * 0.75,
            const Radius.circular(4),
          ),
          Paint()..color = SceneColors.sound,
        );
      }
    } else {
      const step = 3.0;
      for (var left = 0.0; left < size.width; left += step) {
        double index(double x) =>
            (from + x / size.width * (to - from)) / length * peaks.length;
        final a = index(left).floor();
        final b = min(index(left + step).ceil(), peaks.length);
        var peak = 0;
        for (var i = a; i < b; i++) {
          peak = max(peak, peaks[i]);
        }
        final half = max(0.5, peak / 255 * (size.height / 2 - 2));
        final inside =
            marked == null || left >= x(marked.$1) && left < x(marked.$2);
        canvas.drawLine(
          Offset(left + 1, size.height / 2 - half),
          Offset(left + 1, size.height / 2 + half),
          Paint()
            ..color = inside && !faded ? Colors.white70 : Colors.white24
            ..strokeWidth = step - 1,
        );
      }
    }
    if (now case final now?) {
      final at = x(now).clamp(1.5, max(1.5, size.width - 1.5)).toDouble();
      canvas.drawLine(
        Offset(at, 0),
        Offset(at, size.height),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 3,
      );
    }
  }

  @override
  bool shouldRepaint(_Peaks old) =>
      peaks != old.peaks ||
      from != old.from ||
      to != old.to ||
      marked != old.marked ||
      now != old.now ||
      faded != old.faded;
}
