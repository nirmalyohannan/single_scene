import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:scene_core/scene_core.dart';

import '../editor/editor_controller.dart';
import '../engine/media_engine.dart';

/// A found sound or video that plays together with the open timeline before it
/// is added. Nothing of it is in the project yet.
///
/// There is one clock, that of the timeline, so that both always play and stop
/// together. Where the sound is follows from where it [start]s.
class TryOut extends ChangeNotifier {
  TryOut(this.c, {required this.length, this.video = false})
    : total = c.timeline.duration,
      _alone = video,
      start = c.timeline.frameRate.floorFrame(c.position.value) {
    start = _rate.toTicks(start);
    final room = total - start;
    // As long as the rest of the video, which is what most people want.
    to = !video && room >= ticksPerSecond ? min(room, length) : length;
    c.position.addListener(_onMoved);
    unawaited(_show());
  }

  static const _id = 'trial';

  final EditorController c;

  /// Whether it has a picture.
  final bool video;

  /// How long the sound is, and the open timeline.
  int length;
  final int total;

  /// Null until it has been fetched.
  MediaItem? _media;
  MediaItem? get media => _media;

  /// Where on the timeline it begins.
  int start;

  /// The chosen part of it.
  int from = 0;
  late int to;

  /// Whether moving one of sound and video moves the other too. Otherwise it
  /// changes where the sound starts.
  var _together = true;
  bool get together => _together;
  set together(bool on) {
    _together = on;
    notifyListeners();
  }

  /// Whether it plays from its start again when it ends.
  var _again = false;
  bool get again => _again;
  set again(bool on) {
    _again = on;
    notifyListeners();
  }

  /// Tracks that are silent while trying. The project is not changed.
  final muted = <String>{};

  var _volume = 1.0;
  double get volume => _volume;

  /// Whether a video is shown by itself and not over the timeline.
  bool _alone;
  bool get alone => _alone;
  set alone(bool on) {
    final into = heard - from;
    _alone = on;
    unawaited(_show());
    // By itself, its own clock is that of the preview.
    c.seek(_begins + into);
    notifyListeners();
  }

  FrameRate get _rate => c.timeline.frameRate;
  int _whole(int ticks) => _rate.toTicks(_rate.floorFrame(ticks));
  int get _begins => _alone ? 0 : start;

  /// How long the two are together.
  int get end => _alone ? to - from : max(total, start + to - from);

  /// The moment of the sound that plays now, or the nearest that will.
  int get heard => (from + c.position.value - _begins).clamp(from, to);

  /// Whether the sound plays at this moment of the video.
  bool get inside =>
      c.position.value >= _begins && c.position.value < _begins + to - from;

  /// The tracks with sound, and what they are called.
  List<(String, String)> get tracks {
    var videos = 0;
    var sounds = 0;
    return [
      for (final t in c.timeline.tracks)
        if (t.clips.isNotEmpty && !t.muted)
          if (t.clips.any((k) => c.project.mediaById(k.mediaId).hasAudio))
            (
              t.id,
              t.kind == TrackKind.audio
                  ? 'Sound ${++sounds}'
                  : ++videos == 1
                  ? 'Video'
                  : 'Video $videos',
            ),
    ];
  }

  /// Uses [path] from now on, which has arrived. Done once it can play.
  Future<void> setFile(String path, MediaFacts facts) {
    _media = MediaItem(
      id: _id,
      kind: facts.kind,
      path: path,
      name: _id,
      duration: facts.duration,
      width: facts.width,
      height: facts.height,
      hasAudio: facts.hasAudio,
    );
    // Its page can promise a little more than the file has.
    length = min(length, facts.duration);
    to = min(to, length);
    from = min(from, to - _rate.toTicks(1));
    final shown = _show();
    notifyListeners();
    return shown;
  }

  void mute(String track, bool on) {
    on ? muted.add(track) : muted.remove(track);
    unawaited(_show());
    notifyListeners();
  }

  /// [done] is false while the finger is still down.
  void setVolume(double volume, {bool done = true}) {
    _volume = volume;
    if (done) unawaited(_show());
    notifyListeners();
  }

  /// Chooses the part. The sound goes on starting at the same moment of the
  /// video.
  void setPart(int from, int to, {bool done = true}) {
    this.from = max(0, from);
    this.to = min(max(to, this.from + _rate.toTicks(1)), length);
    if (done) unawaited(_show());
    notifyListeners();
  }

  /// Begins the part with what is heard now. What is left stays where it is
  /// in the video.
  void trimStart() {
    final cut = heard - from;
    if (!_alone) start = max(0, _whole(start + cut));
    setPart(from + cut, to);
    if (_alone) c.seek(0);
  }

  /// Ends the part with what is heard now.
  void trimEnd() {
    if (heard > from) setPart(from, heard);
  }

  /// Begins at another moment of the video.
  void setStart(int ticks, {bool done = true}) {
    start = max(0, _whole(ticks));
    if (done) unawaited(_show());
    notifyListeners();
  }

  /// Goes to a moment of the sound.
  void moveSound(int at, {bool done = true}) {
    final into = at.clamp(from, to) - from;
    if (_together || _alone) return c.seek(_begins + into);
    setStart(c.position.value - into, done: done);
  }

  /// Goes to a moment of the video. The sound stays where it is if they do not
  /// move together.
  void moveVideo(int ticks, {bool done = true}) {
    if (!_together && !_alone) {
      // If it has not begun yet, or is over, there is nothing to hold on to.
      if (inside) {
        setStart(ticks - (heard - from), done: done);
      } else if (done) {
        unawaited(_show());
      }
    }
    c.seek(ticks);
  }

  /// Plays both from where the sound begins.
  void playSound() {
    c.seek(_begins);
    if (!c.playing) c.togglePlay();
  }

  void _onMoved() {
    if (_again && c.playing && c.position.value >= _lastMoment) {
      c.seek(_begins);
      // At the very end the engine has stopped by itself.
      if (!c.playing) c.togglePlay();
    }
  }

  int get _lastMoment => _begins + to - from - _rate.toTicks(1);

  Future<void> _show() {
    final media = _media;
    final clip = media == null
        ? null
        : Clip(
            id: _id,
            mediaId: _id,
            start: _begins,
            duration: max(_rate.toTicks(1), _whole(to - from)),
            sourceIn: from,
            props: {if (_volume != 1) ClipProp.volume: Animated(_volume)},
          );
    final open = c.timeline;
    final Timeline shown;
    if (_alone) {
      final width = media?.width ?? 0;
      final height = media?.height ?? 0;
      shown = Timeline(
        id: _id,
        name: _id,
        width: width > 0 ? width : open.width,
        height: height > 0 ? height : open.height,
        frameRate: _rate,
        tracks: [
          Track(id: _id, kind: TrackKind.video, clips: [?clip]),
        ],
      );
    } else {
      shown = open.copyWith(
        tracks: [
          for (final t in open.tracks)
            muted.contains(t.id) ? t.copyWith(muted: true) : t,
          if (clip != null)
            Track(
              id: _id,
              kind: video ? TrackKind.video : TrackKind.audio,
              clips: [clip],
            ),
        ],
      );
    }
    return c.tryOut(
      c.project.copyWith(
        media: [...c.project.media, ?media],
        timelines: [
          for (final t in c.project.timelines)
            if (t.id != shown.id) t,
          shown,
        ],
      ),
      shown,
    );
  }

  @override
  void dispose() {
    c.position.removeListener(_onMoved);
    c.endTryOut();
    super.dispose();
  }
}
