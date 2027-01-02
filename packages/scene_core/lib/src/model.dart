import 'dart:math';

import 'animation.dart';
import 'area.dart';
import 'drawing.dart';
import 'fonts.dart';
import 'grade.dart';
import 'mask.dart';
import 'retime.dart';
import 'text.dart';
import 'time.dart';

enum MediaKind {
  video,
  image,
  audio,

  /// No picture of its own: its grade changes everything below it.
  adjustment,
  text,
  drawing,

  /// Another timeline of the project.
  timeline;

  /// Whether it comes from a file in the media pool.
  bool get isFile => this == video || this == image || this == audio;

  /// Whether it goes on for a time of its own.
  bool get plays => this == video || this == audio || this == timeline;
}

/// Media that every project has and that needs no file.
const builtInMedia = {
  'adjustment': MediaItem(
    id: 'adjustment',
    kind: MediaKind.adjustment,
    path: '',
    name: 'Colour layer',
  ),
  'text': MediaItem(id: 'text', kind: MediaKind.text, path: '', name: 'Text'),
  'drawing': MediaItem(
    id: 'drawing',
    kind: MediaKind.drawing,
    path: '',
    name: 'Drawing',
  ),
};

enum TrackKind { video, audio }

/// Thrown when a change would leave the project in an invalid state.
class EditException implements Exception {
  const EditException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A file in the project's media pool. Shared by all timelines.
class MediaItem {
  const MediaItem({
    required this.id,
    required this.kind,
    required this.path,
    required this.name,
    this.duration = 0,
    this.width = 0,
    this.height = 0,
    this.hasAudio = false,
    this.sourceUrl,
    this.sourceAuthor,
    this.beats = const [],
    this.isHdr = false,
    this.log,
  });

  final String id;
  final MediaKind kind;

  /// The original file. Export always reads this one.
  final String path;
  final String name;

  /// Length in ticks. Zero for images.
  final int duration;
  final int width;
  final int height;
  final bool hasAudio;
  final String? sourceUrl;
  final String? sourceAuthor;

  /// Moments of the music's beat, in order. Empty until they are looked for.
  final List<int> beats;

  /// Whether the file says that it is HDR video.
  final bool isHdr;

  /// Set by the user if a camera recorded this flat, because files do not say.
  final CameraLog? log;

  MediaItem withBeats(List<int> beats) =>
      MediaItem.fromJson({...toJson(), 'beats': beats});
  MediaItem withLog(CameraLog? log) =>
      MediaItem.fromJson({...toJson(), 'log': log?.name});

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'path': path,
    'name': name,
    'duration': duration,
    'width': width,
    'height': height,
    'hasAudio': hasAudio,
    if (sourceUrl != null) 'sourceUrl': sourceUrl,
    if (sourceAuthor != null) 'sourceAuthor': sourceAuthor,
    if (beats.isNotEmpty) 'beats': beats,
    if (isHdr) 'isHdr': true,
    if (log != null) 'log': log!.name,
  };

  factory MediaItem.fromJson(Map<String, Object?> j) => MediaItem(
    id: j['id'] as String,
    kind: MediaKind.values.byName(j['kind'] as String),
    path: j['path'] as String,
    name: j['name'] as String,
    duration: j['duration'] as int,
    width: j['width'] as int,
    height: j['height'] as int,
    hasAudio: j['hasAudio'] as bool,
    sourceUrl: j['sourceUrl'] as String?,
    sourceAuthor: j['sourceAuthor'] as String?,
    beats: List.unmodifiable((j['beats'] as List? ?? const []).cast<int>()),
    isHdr: j['isHdr'] as bool? ?? false,
    log: switch (j['log']) {
      final String name => CameraLog.values.byName(name),
      _ => null,
    },
  );
}

/// A piece of media placed on a track. All times are in ticks.
class Clip {
  const Clip({
    required this.id,
    required this.mediaId,
    required this.start,
    required this.duration,
    this.sourceIn = 0,
    this.speedPercent = 100,
    this.speedCurve = const [],
    this.pitchFollowsSpeed = false,
    this.reversed = false,
    this.freezeAt,
    this.props = const {},
    this.crop = Crop.none,
    this.flipX = false,
    this.flipY = false,
    this.blend = Blend.normal,
    this.fadeIn = 0,
    this.fadeOut = 0,
    this.transition,
    this.intro,
    this.outro,
    this.grade = Grade.none,
    this.text,
    this.drawing,
    this.mask,
    this.key,
    this.onlyPeople = false,
    this.peopleId,
    this.smooth = false,
    this.depthId,
    this.steady,
    this.areas = const [],
    this.markers = const [],
  });

  final String id;
  final String mediaId;
  final int start;
  final int duration;

  /// Where the clip starts on its footage clock: the media's own time, or the
  /// time from its end if [reversed]. For stills the clock only places
  /// keyframes, and can be negative.
  final int sourceIn;
  final int speedPercent;

  /// Replaces [speedPercent] if not empty.
  final List<SpeedPoint> speedCurve;
  final bool reversed;

  /// Whether fast sounds high and slow sounds low, as on a tape.
  final bool pitchFollowsSpeed;

  /// Shows only this moment of the media, without sound.
  final int? freezeAt;

  /// Only values that differ from their initial one.
  final Map<ClipProp, Animated> props;
  final Crop crop;
  final bool flipX;
  final bool flipY;
  final Blend blend;

  /// Length of the sound's fades.
  final int fadeIn;
  final int fadeOut;

  /// From the clip before. Has no effect if that clip does not touch this one.
  final Transition? transition;

  /// How the picture appears and leaves, within the clip's own time. A
  /// [transition] at the same place replaces it.
  final Transition? intro;
  final Transition? outro;
  final Grade grade;

  /// Text, a drawing or a colour layer, which need no file.
  bool get isBuiltIn => builtInMedia.containsKey(mediaId);

  /// Set exactly if the media is [MediaKind.text].
  final TextContent? text;

  /// Set exactly if the media is [MediaKind.drawing].
  final Drawing? drawing;
  final Mask? mask;
  final ChromaKey? key;

  /// Whether everything but the people in the picture is see-through.
  final bool onlyPeople;

  /// The Finding that tells exactly where the people are. Without it they are
  /// found while playing, less exactly.
  final String? peopleId;

  /// Whether slow motion makes pictures between those of the footage.
  final bool smooth;

  /// The Finding that tells how near everything is, for a blurred background.
  final String? depthId;

  /// How calm a shaky camera becomes, or null for the picture as filmed.
  final Steady? steady;

  /// Parts with colours and effects of their own. Later ones are on top.
  final List<Area> areas;

  /// Marked moments of the footage, on its clock like keyframes. Their ids are
  /// unique in this clip only, because the parts of a split clip share them.
  final List<Marker> markers;

  /// This clip with the mask, effects and grade of [area] in place of its own,
  /// so that whatever changes a clip can change an area. See [withArea].
  Clip lookingLike(Area area) => copyWith(
    mask: () => area.mask,
    grade: area.grade,
    props: {
      for (final e in props.entries)
        if (!Area.has(e.key)) e.key: e.value,
      ...area.props,
    },
  );

  /// Puts what [changed] looks like into the area [id], or into a new one.
  Clip withArea(String id, Clip changed) {
    final area = Area(
      id: id,
      mask: changed.mask!,
      grade: changed.grade,
      props: {
        for (final e in changed.props.entries)
          if (Area.has(e.key)) e.key: e.value,
      },
    );
    return copyWith(
      areas: [
        for (final old in areas) old.id == id ? area : old,
        if (!areas.any((a) => a.id == id)) area,
      ],
    );
  }

  int get end => start + duration;

  /// How much source material the clip uses at its current speed.
  int get sourceDuration => sourceOut - sourceIn;
  int get sourceOut => sourceAt(end);

  Animated prop(ClipProp p) => props[p] ?? Animated(p.initial);

  /// The footage clock at a timeline position, also outside the clip.
  int sourceAt(int ticks) => speedCurve.isEmpty
      ? sourceIn + (ticks - start) * speedPercent ~/ 100
      : advance(speedCurve, sourceIn, ticks - start).floor();

  /// The timeline position of a moment on the footage clock.
  int ticksAt(int source) => speedCurve.isEmpty
      ? start + (source - sourceIn) * 100 ~/ speedPercent
      : start + playTime(speedCurve, sourceIn, source).round();

  /// The moment of the media shown at a timeline position.
  int mediaAt(int ticks, MediaItem media) =>
      freezeAt ??
      (reversed ? media.duration - sourceAt(ticks) : sourceAt(ticks));

  /// Where the media's beats fall on the timeline, in order.
  List<int> beats(MediaItem media) {
    if (freezeAt != null) return const [];
    return [
      for (final beat in reversed ? media.beats.reversed : media.beats)
        if (ticksAt(reversed ? media.duration - beat : beat) case final at
            when at >= start && at < end)
          at,
    ];
  }

  /// The [markers] that are not trimmed off, with their timeline positions.
  List<(Marker, int)> get shownMarkers => [
    for (final m in markers)
      if (ticksAt(m.at) case final at when at >= start && at < end) (m, at),
  ];

  /// Whether the clip can be any length.
  bool isStill(MediaItem media) => freezeAt != null || !media.kind.plays;

  /// The value at a timeline position.
  double valueAt(ClipProp p, int ticks) => prop(p).valueAt(sourceAt(ticks));

  Clip withProp(ClipProp p, Animated value) => copyWith(
    props: {
      for (final e in props.entries)
        if (e.key != p) e.key: e.value,
      if (value.moves || value.fixed != p.initial) p: value,
    },
  );

  Clip copyWith({
    String? id,
    String? mediaId,
    int? start,
    int? duration,
    int? sourceIn,
    int? speedPercent,
    List<SpeedPoint>? speedCurve,
    bool? reversed,
    bool? pitchFollowsSpeed,
    int? freezeAt,
    Map<ClipProp, Animated>? props,
    Crop? crop,
    bool? flipX,
    bool? flipY,
    Blend? blend,
    int? fadeIn,
    int? fadeOut,
    Transition? Function()? transition,
    Transition? Function()? intro,
    Transition? Function()? outro,
    Grade? grade,
    TextContent? text,
    Drawing? drawing,
    Mask? Function()? mask,
    ChromaKey? Function()? key,
    bool? onlyPeople,
    String? Function()? peopleId,
    bool? smooth,
    String? Function()? depthId,
    Steady? Function()? steady,
    List<Area>? areas,
    List<Marker>? markers,
  }) => Clip(
    id: id ?? this.id,
    mediaId: mediaId ?? this.mediaId,
    start: start ?? this.start,
    duration: duration ?? this.duration,
    sourceIn: sourceIn ?? this.sourceIn,
    speedPercent: speedPercent ?? this.speedPercent,
    speedCurve: speedCurve ?? this.speedCurve,
    reversed: reversed ?? this.reversed,
    pitchFollowsSpeed: pitchFollowsSpeed ?? this.pitchFollowsSpeed,
    freezeAt: freezeAt ?? this.freezeAt,
    props: props ?? this.props,
    crop: crop ?? this.crop,
    flipX: flipX ?? this.flipX,
    flipY: flipY ?? this.flipY,
    blend: blend ?? this.blend,
    fadeIn: fadeIn ?? this.fadeIn,
    fadeOut: fadeOut ?? this.fadeOut,
    transition: transition == null ? this.transition : transition(),
    intro: intro == null ? this.intro : intro(),
    outro: outro == null ? this.outro : outro(),
    grade: grade ?? this.grade,
    text: text ?? this.text,
    drawing: drawing ?? this.drawing,
    mask: mask == null ? this.mask : mask(),
    key: key == null ? this.key : key(),
    onlyPeople: onlyPeople ?? this.onlyPeople,
    peopleId: peopleId == null ? this.peopleId : peopleId(),
    smooth: smooth ?? this.smooth,
    depthId: depthId == null ? this.depthId : depthId(),
    steady: steady == null ? this.steady : steady(),
    areas: areas ?? this.areas,
    markers: markers ?? this.markers,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'mediaId': mediaId,
    'start': start,
    'duration': duration,
    'sourceIn': sourceIn,
    'speedPercent': speedPercent,
    if (speedCurve.isNotEmpty)
      'speedCurve': [
        for (final p in speedCurve) [p.at, p.speed],
      ],
    if (reversed) 'reversed': true,
    if (pitchFollowsSpeed) 'pitchFollowsSpeed': true,
    if (freezeAt != null) 'freezeAt': freezeAt,
    if (props.isNotEmpty)
      'props': {
        for (final p in ClipProp.values)
          if (props[p] case final value?) p.name: value.toJson(),
      },
    if (!crop.isNone) 'crop': crop.toJson(),
    if (flipX) 'flipX': true,
    if (flipY) 'flipY': true,
    if (blend != Blend.normal) 'blend': blend.name,
    if (fadeIn != 0) 'fadeIn': fadeIn,
    if (fadeOut != 0) 'fadeOut': fadeOut,
    if (transition != null) 'transition': transition!.toJson(),
    if (intro != null) 'intro': intro!.toJson(),
    if (outro != null) 'outro': outro!.toJson(),
    if (!grade.isNone || grade.range != null || grade.strength != 1)
      'grade': grade.toJson(),
    if (text != null) 'text': text!.toJson(),
    if (drawing != null) 'drawing': drawing!.toJson(),
    if (mask != null) 'mask': mask!.toJson(),
    if (key != null) 'key': key!.toJson(),
    if (onlyPeople) 'onlyPeople': true,
    'peopleId': ?peopleId,
    if (smooth) 'smooth': true,
    'depthId': ?depthId,
    if (steady != null) 'steady': steady!.toJson(),
    if (areas.isNotEmpty) 'areas': [for (final a in areas) a.toJson()],
    if (markers.isNotEmpty) 'markers': [for (final m in markers) m.toJson()],
  };

  factory Clip.fromJson(Map<String, Object?> j) {
    final props = {
      for (final e in ((j['props'] ?? const {}) as Map).entries)
        ClipProp.values.byName(e.key as String): Animated.fromJson(e.value),
    };
    // Projects made before keyframes keep the volume in its own field.
    final volume = (j['volume'] as num?)?.toDouble() ?? 1;
    if (volume != 1) props[ClipProp.volume] = Animated(volume);
    return Clip(
      id: j['id'] as String,
      mediaId: j['mediaId'] as String,
      start: j['start'] as int,
      duration: j['duration'] as int,
      sourceIn: j['sourceIn'] as int,
      speedPercent: j['speedPercent'] as int,
      speedCurve: [
        for (final p in ((j['speedCurve'] ?? const []) as List).cast<List>())
          SpeedPoint(p[0] as int, (p[1] as num).toDouble()),
      ],
      reversed: j['reversed'] as bool? ?? false,
      pitchFollowsSpeed: j['pitchFollowsSpeed'] as bool? ?? false,
      freezeAt: j['freezeAt'] as int?,
      props: props,
      crop: j['crop'] == null ? Crop.none : Crop.fromJson(j['crop'] as List),
      flipX: j['flipX'] as bool? ?? false,
      flipY: j['flipY'] as bool? ?? false,
      blend: Blend.values.byName(j['blend'] as String? ?? 'normal'),
      fadeIn: j['fadeIn'] as int? ?? 0,
      fadeOut: j['fadeOut'] as int? ?? 0,
      transition: j['transition'] == null
          ? null
          : Transition.fromJson(j['transition'] as List),
      intro: j['intro'] == null
          ? null
          : Transition.fromJson(j['intro'] as List),
      outro: j['outro'] == null
          ? null
          : Transition.fromJson(j['outro'] as List),
      grade: j['grade'] == null
          ? Grade.none
          : Grade.fromJson((j['grade'] as Map).cast<String, Object?>()),
      text: j['text'] == null
          ? null
          : TextContent.fromJson((j['text'] as Map).cast<String, Object?>()),
      drawing: j['drawing'] == null
          ? null
          : Drawing.fromJson(j['drawing'] as List),
      mask: j['mask'] == null ? null : Mask.fromJson(j['mask'] as List),
      onlyPeople: j['onlyPeople'] as bool? ?? false,
      peopleId: j['peopleId'] as String?,
      smooth: j['smooth'] as bool? ?? false,
      depthId: j['depthId'] as String?,
      steady: j['steady'] == null
          ? null
          : Steady.fromJson((j['steady'] as Map).cast<String, Object?>()),
      areas: _list(j['areas'] ?? const [], Area.fromJson),
      markers: _list(j['markers'] ?? const [], Marker.fromJson),
      key: j['key'] == null
          ? null
          : ChromaKey.fromJson((j['key'] as Map).cast<String, Object?>()),
    );
  }
}

class Track {
  Track({
    required this.id,
    required this.kind,
    this.muted = false,
    this.locked = false,
    this.hidden = false,
    List<Clip> clips = const [],
  }) : clips = List.unmodifiable(
         [...clips]..sort((a, b) => a.start.compareTo(b.start)),
       );

  final String id;
  final TrackKind kind;
  final bool muted;
  final bool locked;
  final bool hidden;

  /// Ordered by start time.
  final List<Clip> clips;

  int get end => clips.isEmpty ? 0 : clips.last.end;

  bool isFree(int from, int to) =>
      clips.every((c) => c.end <= from || c.start >= to);

  /// Half the length that the transition into clip [index] really has: 0 if
  /// the clips do not touch, and at most half of either clip.
  int transitionHalf(int index) {
    final wanted = clips[index].transition;
    if (wanted == null || index == 0) return 0;
    final before = clips[index - 1];
    if (before.end != clips[index].start) return 0;
    return [
          wanted.duration,
          before.duration,
          clips[index].duration,
        ].reduce((a, b) => a < b ? a : b) ~/
        2;
  }

  /// How long the intro and the outro of clip [index] really are. They fit
  /// into the clip together, and a transition to a neighbour replaces them.
  ({int intro, int outro}) edgesOf(int index) {
    final clip = clips[index];
    final intro = transitionHalf(index) > 0 ? 0 : clip.intro?.duration ?? 0;
    final outro = index + 1 < clips.length && transitionHalf(index + 1) > 0
        ? 0
        : clip.outro?.duration ?? 0;
    final both = intro + outro;
    if (both <= clip.duration) return (intro: intro, outro: outro);
    return (
      intro: intro * clip.duration ~/ both,
      outro: outro * clip.duration ~/ both,
    );
  }

  Track copyWith({
    String? id,
    bool? muted,
    bool? locked,
    bool? hidden,
    List<Clip>? clips,
  }) => Track(
    id: id ?? this.id,
    kind: kind,
    muted: muted ?? this.muted,
    locked: locked ?? this.locked,
    hidden: hidden ?? this.hidden,
    clips: clips ?? this.clips,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'muted': muted,
    'locked': locked,
    'hidden': hidden,
    'clips': [for (final c in clips) c.toJson()],
  };

  factory Track.fromJson(Map<String, Object?> j) => Track(
    id: j['id'] as String,
    kind: TrackKind.values.byName(j['kind'] as String),
    muted: j['muted'] as bool,
    locked: j['locked'] as bool,
    hidden: j['hidden'] as bool,
    clips: _list(j['clips'], Clip.fromJson),
  );
}

enum MarkerColor { red, orange, yellow, green, blue, purple }

/// A named moment on a timeline, or of a clip's footage.
class Marker {
  const Marker({
    required this.id,
    required this.at,
    this.name = '',
    this.color = MarkerColor.yellow,
  });

  final String id;
  final int at;
  final String name;
  final MarkerColor color;

  Marker copyWith({String? id, int? at, String? name, MarkerColor? color}) =>
      Marker(
        id: id ?? this.id,
        at: at ?? this.at,
        name: name ?? this.name,
        color: color ?? this.color,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'at': at,
    'name': name,
    'color': color.name,
  };

  factory Marker.fromJson(Map<String, Object?> j) => Marker(
    id: j['id'] as String,
    at: j['at'] as int,
    name: j['name'] as String,
    color: MarkerColor.values.byName(j['color'] as String),
  );
}

/// One edit of the project's media. Tracks are ordered bottom to top.
class Timeline {
  Timeline({
    required this.id,
    required this.name,
    required this.width,
    required this.height,
    required this.frameRate,
    this.hdr = false,
    List<Track> tracks = const [],
    List<Marker> markers = const [],
  }) : tracks = List.unmodifiable(tracks),
       markers = List.unmodifiable(
         [...markers]..sort((a, b) => a.at.compareTo(b.at)),
       );

  final String id;
  final String name;
  final int width;
  final int height;
  final FrameRate frameRate;

  /// Whether it is made for bright HDR screens (HLG) instead of normal ones.
  final bool hdr;
  final List<Track> tracks;

  /// In order of time.
  final List<Marker> markers;

  /// What clips of other timelines show.
  MediaItem get asMedia => MediaItem(
    id: id,
    kind: MediaKind.timeline,
    path: '',
    name: name,
    duration: duration,
    width: width,
    height: height,
    hasAudio: true,
    isHdr: hdr,
  );

  int get duration =>
      tracks.fold(0, (end, track) => track.end > end ? track.end : end);

  Timeline copyWith({
    String? id,
    String? name,
    int? width,
    int? height,
    FrameRate? frameRate,
    bool? hdr,
    List<Track>? tracks,
    List<Marker>? markers,
  }) => Timeline(
    id: id ?? this.id,
    name: name ?? this.name,
    width: width ?? this.width,
    height: height ?? this.height,
    frameRate: frameRate ?? this.frameRate,
    hdr: hdr ?? this.hdr,
    tracks: tracks ?? this.tracks,
    markers: markers ?? this.markers,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'width': width,
    'height': height,
    'frameRate': frameRate.toJson(),
    if (hdr) 'hdr': true,
    'tracks': [for (final t in tracks) t.toJson()],
    if (markers.isNotEmpty) 'markers': [for (final m in markers) m.toJson()],
  };

  factory Timeline.fromJson(Map<String, Object?> j) => Timeline(
    id: j['id'] as String,
    name: j['name'] as String,
    width: j['width'] as int,
    height: j['height'] as int,
    frameRate: FrameRate.parse(j['frameRate'] as String),
    hdr: j['hdr'] as bool? ?? false,
    tracks: _list(j['tracks'], Track.fromJson),
    markers: _list(j['markers'] ?? const [], Marker.fromJson),
  );
}

/// A file that belongs to the project but is not media: a colour table (.cube)
/// or a font.
class ResourceItem {
  const ResourceItem({
    required this.id,
    required this.name,
    required this.path,
  });
  final String id;
  final String name;
  final String path;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'path': path};

  factory ResourceItem.fromJson(Map<String, Object?> j) => ResourceItem(
    id: j['id'] as String,
    name: j['name'] as String,
    path: j['path'] as String,
  );
}

enum FindingKind {
  /// Where a thing is in each frame.
  object,

  /// How near everything is in each frame.
  depth,

  /// How much of each place is people, with soft edges.
  people,

  /// Where the hair, skin or clothes of people are. Like [object], but it can
  /// not be taken out of the picture.
  body,

  /// How the camera moved.
  camera,
}

/// A calm picture from a shaky camera. The edges that would show are cut off.
class Steady {
  const Steady(this.cameraId, {this.strength = 0.5, this.still = false});

  /// The [Finding] that tells how the camera moved.
  final String cameraId;

  /// From 0, only the fastest shaking, to 1, slow and even movement.
  final double strength;

  /// Whether the picture stands still, as from a tripod, if that is possible.
  final bool still;

  Map<String, Object?> toJson() => {
    'cameraId': cameraId,
    'strength': strength,
    if (still) 'still': true,
  };

  factory Steady.fromJson(Map<String, Object?> j) => Steady(
    j['cameraId'] as String,
    strength: (j['strength'] as num).toDouble(),
    still: j['still'] as bool? ?? false,
  );
}

/// What a model on the phone found in the pictures of a file. Only the part of
/// the file from [from] to [to] was looked at.
class Finding {
  const Finding({
    required this.id,
    required this.kind,
    required this.mediaId,
    required this.name,
    required this.path,
    required this.from,
    required this.to,
    this.offset = 0,
  });
  final String id;
  final FindingKind kind;
  final String mediaId;
  final String name;
  final String path;

  /// Times of the media, in ticks.
  final int from;
  final int to;

  /// Added to a time of the media to get the time in the file at [path], which
  /// may have been made for another version of the footage.
  final int offset;

  /// Whether it covers all that [clip] shows of [media], but for a frame.
  bool covers(Clip clip, MediaItem media) {
    if (media.kind == MediaKind.image) return true;
    const near = ticksPerSecond ~/ 10;
    final (a, b) = (
      clip.mediaAt(clip.start, media),
      clip.mediaAt(clip.end, media),
    );
    return min(a, b) >= from - near && max(a, b) <= to + near;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'mediaId': mediaId,
    'name': name,
    'path': path,
    'from': from,
    'to': to,
    if (offset != 0) 'offset': offset,
  };

  factory Finding.fromJson(Map<String, Object?> j) => Finding(
    id: j['id'] as String,
    kind: FindingKind.values.byName(j['kind'] as String),
    mediaId: j['mediaId'] as String,
    name: j['name'] as String,
    path: j['path'] as String,
    from: j['from'] as int,
    to: j['to'] as int,
    offset: j['offset'] as int? ?? 0,
  );
}

class Project {
  Project({
    required this.id,
    required this.name,
    List<MediaItem> media = const [],
    List<ResourceItem> luts = const [],
    List<ResourceItem> fonts = const [],
    List<Finding> findings = const [],
    required List<Timeline> timelines,
  }) : media = List.unmodifiable(media),
       luts = List.unmodifiable(luts),
       fonts = List.unmodifiable(fonts),
       findings = List.unmodifiable(findings),
       timelines = List.unmodifiable(timelines);

  static const schemaVersion = 1;

  final String id;
  final String name;
  final List<MediaItem> media;
  final List<ResourceItem> luts;
  final List<ResourceItem> fonts;
  final List<Finding> findings;
  final List<Timeline> timelines;

  MediaItem mediaById(String id) =>
      builtInMedia[id] ??
      media.where((m) => m.id == id).firstOrNull ??
      timelines.where((t) => t.id == id).firstOrNull?.asMedia ??
      (throw EditException('No media with id "$id"'));

  /// Whether [timelineId] shows [otherId], also inside other timelines, or is
  /// the same.
  bool contains(String timelineId, String otherId) {
    if (timelineId == otherId) return true;
    final timeline = timelines.where((t) => t.id == timelineId).firstOrNull;
    if (timeline == null) return false;
    final inside = {
      for (final track in timeline.tracks)
        for (final c in track.clips)
          if (timelines.any((t) => t.id == c.mediaId)) c.mediaId,
    };
    return inside.any((id) => contains(id, otherId));
  }

  Timeline timelineById(String id) => timelines.firstWhere(
    (t) => t.id == id,
    orElse: () => throw EditException('No timeline with id "$id"'),
  );

  Project copyWith({
    String? name,
    List<MediaItem>? media,
    List<ResourceItem>? luts,
    List<ResourceItem>? fonts,
    List<Finding>? findings,
    List<Timeline>? timelines,
  }) => Project(
    id: id,
    name: name ?? this.name,
    media: media ?? this.media,
    luts: luts ?? this.luts,
    fonts: fonts ?? this.fonts,
    findings: findings ?? this.findings,
    timelines: timelines ?? this.timelines,
  );

  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'id': id,
    'name': name,
    'media': [for (final m in media) m.toJson()],
    if (luts.isNotEmpty) 'luts': [for (final l in luts) l.toJson()],
    if (fonts.isNotEmpty) 'fonts': [for (final f in fonts) f.toJson()],
    if (findings.isNotEmpty) 'findings': [for (final f in findings) f.toJson()],
    'timelines': [for (final t in timelines) t.toJson()],
  };

  factory Project.fromJson(Map<String, Object?> j) {
    if (j['schemaVersion'] != schemaVersion) {
      throw FormatException(
        'Unsupported project version ${j['schemaVersion']}',
      );
    }
    return Project(
      id: j['id'] as String,
      name: j['name'] as String,
      media: _list(j['media'], MediaItem.fromJson),
      luts: _list(j['luts'] ?? const [], ResourceItem.fromJson),
      fonts: _list(j['fonts'] ?? const [], ResourceItem.fromJson),
      findings: _list(j['findings'] ?? const [], Finding.fromJson),
      timelines: _list(j['timelines'], Timeline.fromJson),
    )..validate();
  }

  /// Throws [EditException] if any project rule is broken.
  void validate() {
    if (timelines.isEmpty) {
      throw const EditException('A project needs at least one timeline');
    }
    final ids = <String>{};
    void unique(String id) {
      if (!ids.add(id)) throw EditException('Duplicate id "$id"');
    }

    final pool = {...builtInMedia};
    for (final m in media) {
      unique(m.id);
      pool[m.id] = m;
    }
    for (final l in [...luts, ...fonts]) {
      unique(l.id);
    }
    for (final f in findings) {
      unique(f.id);
      if (!media.any((m) => m.id == f.mediaId)) {
        throw EditException('No media with id "${f.mediaId}"');
      }
    }
    for (final timeline in timelines) {
      unique(timeline.id);
      pool[timeline.id] = timeline.asMedia;
    }
    _forbidCircles();
    for (final timeline in timelines) {
      if (timeline.width < 16 || timeline.height < 16) {
        throw const EditException('Timeline size is too small');
      }
      if (timeline.width.isOdd || timeline.height.isOdd) {
        throw const EditException('Timeline width and height must be even');
      }
      for (final marker in timeline.markers) {
        unique(marker.id);
        if (marker.at < 0) throw const EditException('Marker before the start');
      }
      for (final track in timeline.tracks) {
        unique(track.id);
        var previousEnd = 0;
        for (final clip in track.clips) {
          unique(clip.id);
          _validateClip(clip, track, pool[clip.mediaId]);
          for (final grade in [
            clip.grade,
            for (final a in clip.areas) a.grade,
          ]) {
            final lut = grade.lut?.lutId;
            if (lut != null && !luts.any((l) => l.id == lut)) {
              throw EditException('No LUT with id "$lut"');
            }
          }
          for (final (kind, id) in [
            (FindingKind.depth, clip.depthId),
            (FindingKind.people, clip.peopleId),
            (FindingKind.camera, clip.steady?.cameraId),
            (FindingKind.object, clip.mask?.objectId),
            for (final a in clip.areas) (FindingKind.object, a.mask.objectId),
          ]) {
            if (id == null) continue;
            final found = findings.where((f) => f.id == id).firstOrNull;
            // An area can be a part of people too.
            if (found == null ||
                found.kind != kind &&
                    !(kind == FindingKind.object &&
                        found.kind == FindingKind.body)) {
              throw EditException('No ${kind.name} with id "$id"');
            }
            if (found.mediaId != clip.mediaId) {
              throw EditException(
                'The ${kind.name} "${found.name}" is in other footage',
              );
            }
          }
          final font = clip.text?.fontId;
          if (font != null &&
              packFont(font) == null &&
              !fonts.any((f) => f.id == font)) {
            throw EditException('No font with id "$font"');
          }
          if (clip.start < previousEnd) {
            throw EditException('Clip "${clip.id}" overlaps another clip');
          }
          previousEnd = clip.end;
        }
      }
    }
  }

  /// A timeline that shows itself could never be drawn.
  void _forbidCircles() {
    final nested = {
      for (final t in timelines)
        t.id: {
          for (final track in t.tracks)
            for (final c in track.clips) c.mediaId,
        },
    };
    final done = <String>{};
    void visit(String id, Set<String> above) {
      if (above.contains(id)) {
        throw EditException(
          'Timeline "${timelineById(id).name}" would contain itself',
        );
      }
      if (done.contains(id)) return;
      for (final next in nested[id]!) {
        if (nested.containsKey(next)) visit(next, {...above, id});
      }
      done.add(id);
    }

    for (final t in timelines) {
      visit(t.id, const {});
    }
  }

  static void _validateClip(Clip clip, Track track, MediaItem? media) {
    Never fail(String why) => throw EditException('Clip "${clip.id}" $why');
    if (media == null) fail('uses media that is not in the project');
    if (clip.start < 0) fail('starts before the timeline');
    if (clip.duration <= 0) fail('has no length');
    if (clip.sourceIn < 0 && !clip.isStill(media)) {
      fail('starts before its media');
    }
    if (clip.speedPercent < 10 || clip.speedPercent > 10000) {
      fail('speed must be between 10 and 10000 percent');
    }
    for (final MapEntry(key: p, :value) in <MapEntry<ClipProp, Animated>>[
      ...clip.props.entries,
      for (final area in clip.areas) ...area.props.entries,
    ]) {
      for (final v in [
        if (!value.moves) value.fixed,
        for (final k in value.keys) k.value,
      ]) {
        if (!(v >= p.min && v <= p.max)) {
          fail('${p.name} must be between ${p.min} and ${p.max}');
        }
      }
      for (var i = 1; i < value.keys.length; i++) {
        if (value.keys[i].at == value.keys[i - 1].at) {
          fail('has two ${p.name} keyframes at the same time');
        }
      }
    }
    final c = clip.crop;
    if ([c.left, c.top, c.right, c.bottom].any((v) => !(v >= 0 && v < 1)) ||
        c.width < 0.01 ||
        c.height < 0.01) {
      fail('is cropped too far');
    }
    if (clip.grade.problem case final problem?) fail('grade: $problem');
    if ((clip.text != null) != (media.kind == MediaKind.text)) {
      fail('mixes text with other media');
    }
    if (clip.text?.problem case final problem?) fail(problem);
    if ((clip.drawing != null) != (media.kind == MediaKind.drawing)) {
      fail('mixes a drawing with other media');
    }
    if (clip.drawing?.problem case final problem?) fail(problem);
    if (clip.onlyPeople && (clip.isBuiltIn || track.kind != TrackKind.video)) {
      fail('has no picture to find people in');
    }
    if (clip.smooth &&
        (media.kind != MediaKind.video || track.kind != TrackKind.video)) {
      fail('has no moving picture to make smooth');
    }
    if (clip.steady case final steady?) {
      if (media.kind != MediaKind.video) fail('has no camera to hold still');
      if (!(steady.strength >= 0 && steady.strength <= 1)) {
        fail('can be 0 to 1 steady');
      }
    }
    if (clip.mask?.problem case final problem?) fail(problem);
    if (clip.mask?.shape == MaskShape.people) {
      fail('shows only its people in another way');
    }
    if (clip.onlyPeople && clip.mask?.shape == MaskShape.object) {
      fail('can show only its people or only an object, not both');
    }
    if (track.kind != TrackKind.video &&
        (clip.depthId != null ||
            clip.peopleId != null ||
            clip.steady != null ||
            clip.mask?.shape == MaskShape.object)) {
      fail('has no picture');
    }
    if (clip.areas.isNotEmpty) {
      if (media.kind == MediaKind.adjustment) {
        fail('is a colour layer. Give it a mask instead of an area');
      }
      if (clip.isBuiltIn || track.kind != TrackKind.video) {
        fail('has no picture to choose an area of');
      }
      if (clip.areas.length > Area.most) {
        fail('has more than ${Area.most} areas');
      }
      if ({for (final a in clip.areas) a.id}.length != clip.areas.length) {
        fail('has two areas with the same id');
      }
    }
    for (final area in clip.areas) {
      if (area.mask.problem case final problem?) fail(problem);
      if (area.grade.problem case final problem?) fail('area grade: $problem');
      if (!area.props.keys.every(Area.has)) {
        fail('has a value that an area cannot have');
      }
    }
    if (clip.key case final key?) {
      if (!media.kind.isFile || track.kind != TrackKind.video) {
        fail('needs a picture for a green screen');
      }
      if (key.problem case final problem?) fail(problem);
    }
    for (final t in [clip.transition, clip.intro, clip.outro]) {
      if (t != null && t.duration <= 0) fail('has an empty transition');
    }
    if ((clip.intro != null || clip.outro != null) &&
        (track.kind != TrackKind.video || media.kind == MediaKind.adjustment)) {
      fail('has no picture that could appear or leave');
    }
    if (clip.fadeIn < 0 || clip.fadeOut < 0) fail('has a negative fade');
    for (final (i, p) in clip.speedCurve.indexed) {
      if (!(p.speed >= 0.1 && p.speed <= 100)) {
        fail('speed must be between 10 and 10000 percent');
      }
      if (i > 0 && p.at <= clip.speedCurve[i - 1].at) {
        fail('has speed points in the wrong order');
      }
    }
    if (media.kind == MediaKind.timeline) {
      if (clip.reversed) fail('shows a timeline, which cannot go backwards');
      if (clip.props.containsKey(ClipProp.sndClean)) {
        fail('plays a timeline. Remove noise inside of it instead');
      }
    }
    // A timeline can get shorter later; the rest is then black.
    if (!clip.isStill(media) &&
        media.kind != MediaKind.timeline &&
        clip.sourceOut > media.duration) {
      fail('runs past the end of its media');
    }
    final fits = switch (track.kind) {
      TrackKind.video => media.kind != MediaKind.audio,
      TrackKind.audio => media.kind == MediaKind.audio || media.hasAudio,
    };
    if (!fits) fail('cannot go on a ${track.kind.name} track');
  }
}

List<T> _list<T>(Object? json, T Function(Map<String, Object?>) read) => [
  for (final item in json as List) read((item as Map).cast<String, Object?>()),
];
