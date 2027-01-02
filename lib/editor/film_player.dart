import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';
import 'package:video_player/video_player.dart';

import '../widgets/scene_icons.dart';

/// Plays a finished video or a sound on the whole screen.
class FilmPlayer extends StatefulWidget {
  const FilmPlayer({
    super.key,
    required this.title,
    required this.address,
    this.hdr = false,
    this.sound = false,
    this.onShare,
  });
  final String title;

  /// Of a file, or of a video in the gallery.
  final Uri address;
  final bool hdr;

  /// Whether there is nothing to see.
  final bool sound;
  final VoidCallback? onShare;

  @override
  State<FilmPlayer> createState() => _FilmPlayerState();
}

class _FilmPlayerState extends State<FilmPlayer> {
  late final _video = widget.address.isScheme('file')
      ? VideoPlayerController.file(
          File.fromUri(widget.address),
          viewType: _view,
        )
      : VideoPlayerController.contentUri(widget.address, viewType: _view);

  /// Only a surface of its own shows HDR as it is.
  VideoViewType get _view =>
      widget.hdr ? VideoViewType.platformView : VideoViewType.textureView;
  late final AppLifecycleListener _lifecycle;
  var _shown = true;
  Timer? _hide;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: () => unawaited(_video.pause()));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive));
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      await _video.initialize();
      if (!mounted) return;
      setState(() {});
      await _video.play();
      _hideSoon();
    } on Object {
      if (mounted) setState(() => _problem = 'This cannot be played');
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    _lifecycle.dispose();
    unawaited(_video.dispose());
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  void _hideSoon() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && !widget.sound && _video.value.isPlaying) {
        setState(() => _shown = false);
      }
    });
  }

  void _toggleControls() {
    if (widget.sound) return;
    setState(() => _shown = !_shown);
    if (_shown) _hideSoon();
  }

  Future<void> _togglePlay() async {
    final now = _video.value;
    if (now.isPlaying) {
      _hide?.cancel();
      return _video.pause();
    }
    if (now.position >= now.duration) await _video.seekTo(Duration.zero);
    await _video.play();
    _hideSoon();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleControls,
          child: Center(
            child: _problem != null
                ? Text(_problem!)
                : _video.value.isInitialized
                ? widget.sound
                      ? const Icon(SceneIcons.sounds, size: 72)
                      : AspectRatio(
                          aspectRatio: _video.value.aspectRatio,
                          child: VideoPlayer(_video),
                        )
                : const CircularProgressIndicator(),
          ),
        ),
        IgnorePointer(
          ignoring: !_shown,
          child: AnimatedOpacity(
            opacity: _shown ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [_top(context), _bottom(context)],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _shade(Widget child, {required bool top}) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: top ? Alignment.topCenter : Alignment.bottomCenter,
        end: top ? Alignment.bottomCenter : Alignment.topCenter,
        colors: const [Color(0xB3000000), Color(0x00000000)],
      ),
    ),
    child: SafeArea(top: top, bottom: !top, child: child),
  );

  Widget _top(BuildContext context) => _shade(
    top: true,
    Row(
      children: [
        IconButton(
          tooltip: 'Back',
          onPressed: () => Navigator.pop(context),
          icon: const Icon(SceneIcons.back),
        ),
        Expanded(
          child: Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        if (widget.onShare case final share?)
          IconButton(
            tooltip: 'Share',
            onPressed: () {
              unawaited(_video.pause());
              share();
            },
            icon: const Icon(SceneIcons.share),
          ),
      ],
    ),
  );

  Widget _bottom(BuildContext context) => _shade(
    top: false,
    ValueListenableBuilder(
      valueListenable: _video,
      builder: (context, now, _) {
        final all = now.duration.inMilliseconds;
        final at = now.position.inMilliseconds.clamp(0, all);
        return Row(
          children: [
            IconButton(
              tooltip: now.isPlaying ? 'Pause' : 'Play',
              onPressed: now.isInitialized ? _togglePlay : null,
              icon: Icon(now.isPlaying ? SceneIcons.pause : SceneIcons.play),
            ),
            Text(timeInWords(at * ticksPerSecond ~/ 1000)),
            Expanded(
              child: Slider(
                value: at.toDouble(),
                max: all == 0 ? 1 : all.toDouble(),
                onChanged: all == 0
                    ? null
                    : (v) {
                        _hideSoon();
                        unawaited(
                          _video.seekTo(Duration(milliseconds: v.round())),
                        );
                      },
              ),
            ),
            Text(timeInWords(all * ticksPerSecond ~/ 1000)),
            const SizedBox(width: 16),
          ],
        );
      },
    ),
  );
}

/// Such as 1:05.
String timeInWords(int ticks) {
  final seconds = ticks ~/ ticksPerSecond;
  return '${seconds ~/ 60}:${'${seconds % 60}'.padLeft(2, '0')}';
}
