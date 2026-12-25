import 'time.dart';

enum MediaKind { video, image, audio }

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
    this.volume = 1.0,
  });

  final String id;
  final String mediaId;
  final int start;
  final int duration;
  final int sourceIn;
  final int speedPercent;
  final double volume;

  int get end => start + duration;

  /// How much source material the clip uses at its current speed.
  int get sourceDuration => duration * speedPercent ~/ 100;
  int get sourceOut => sourceIn + sourceDuration;

  Clip copyWith({
    String? id,
    int? start,
    int? duration,
    int? sourceIn,
    int? speedPercent,
    double? volume,
  }) => Clip(
    id: id ?? this.id,
    mediaId: mediaId,
    start: start ?? this.start,
    duration: duration ?? this.duration,
    sourceIn: sourceIn ?? this.sourceIn,
    speedPercent: speedPercent ?? this.speedPercent,
    volume: volume ?? this.volume,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'mediaId': mediaId,
    'start': start,
    'duration': duration,
    'sourceIn': sourceIn,
    'speedPercent': speedPercent,
    'volume': volume,
  };

  factory Clip.fromJson(Map<String, Object?> j) => Clip(
    id: j['id'] as String,
    mediaId: j['mediaId'] as String,
    start: j['start'] as int,
    duration: j['duration'] as int,
    sourceIn: j['sourceIn'] as int,
    speedPercent: j['speedPercent'] as int,
    volume: (j['volume'] as num).toDouble(),
  );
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

/// One edit of the project's media. Tracks are ordered bottom to top.
class Timeline {
  Timeline({
    required this.id,
    required this.name,
    required this.width,
    required this.height,
    required this.frameRate,
    List<Track> tracks = const [],
  }) : tracks = List.unmodifiable(tracks);

  final String id;
  final String name;
  final int width;
  final int height;
  final FrameRate frameRate;
  final List<Track> tracks;

  int get duration =>
      tracks.fold(0, (end, track) => track.end > end ? track.end : end);

  Timeline copyWith({
    String? id,
    String? name,
    int? width,
    int? height,
    FrameRate? frameRate,
    List<Track>? tracks,
  }) => Timeline(
    id: id ?? this.id,
    name: name ?? this.name,
    width: width ?? this.width,
    height: height ?? this.height,
    frameRate: frameRate ?? this.frameRate,
    tracks: tracks ?? this.tracks,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'width': width,
    'height': height,
    'frameRate': frameRate.toJson(),
    'tracks': [for (final t in tracks) t.toJson()],
  };

  factory Timeline.fromJson(Map<String, Object?> j) => Timeline(
    id: j['id'] as String,
    name: j['name'] as String,
    width: j['width'] as int,
    height: j['height'] as int,
    frameRate: FrameRate.parse(j['frameRate'] as String),
    tracks: _list(j['tracks'], Track.fromJson),
  );
}

class Project {
  Project({
    required this.id,
    required this.name,
    List<MediaItem> media = const [],
    required List<Timeline> timelines,
  }) : media = List.unmodifiable(media),
       timelines = List.unmodifiable(timelines);

  static const schemaVersion = 1;

  final String id;
  final String name;
  final List<MediaItem> media;
  final List<Timeline> timelines;

  MediaItem mediaById(String id) => media.firstWhere(
    (m) => m.id == id,
    orElse: () => throw EditException('No media with id "$id"'),
  );

  Timeline timelineById(String id) => timelines.firstWhere(
    (t) => t.id == id,
    orElse: () => throw EditException('No timeline with id "$id"'),
  );

  Project copyWith({
    String? name,
    List<MediaItem>? media,
    List<Timeline>? timelines,
  }) => Project(
    id: id,
    name: name ?? this.name,
    media: media ?? this.media,
    timelines: timelines ?? this.timelines,
  );

  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'id': id,
    'name': name,
    'media': [for (final m in media) m.toJson()],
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

    final pool = <String, MediaItem>{};
    for (final m in media) {
      unique(m.id);
      pool[m.id] = m;
    }
    for (final timeline in timelines) {
      unique(timeline.id);
      if (timeline.width < 16 || timeline.height < 16) {
        throw const EditException('Timeline size is too small');
      }
      if (timeline.width.isOdd || timeline.height.isOdd) {
        throw const EditException('Timeline width and height must be even');
      }
      for (final track in timeline.tracks) {
        unique(track.id);
        var previousEnd = 0;
        for (final clip in track.clips) {
          unique(clip.id);
          _validateClip(clip, track, pool[clip.mediaId]);
          if (clip.start < previousEnd) {
            throw EditException('Clip "${clip.id}" overlaps another clip');
          }
          previousEnd = clip.end;
        }
      }
    }
  }

  static void _validateClip(Clip clip, Track track, MediaItem? media) {
    Never fail(String why) => throw EditException('Clip "${clip.id}" $why');
    if (media == null) fail('uses media that is not in the project');
    if (clip.start < 0) fail('starts before the timeline');
    if (clip.duration <= 0) fail('has no length');
    if (clip.sourceIn < 0) fail('starts before its media');
    if (clip.speedPercent < 10 || clip.speedPercent > 10000) {
      fail('speed must be between 10 and 10000 percent');
    }
    if (!(clip.volume >= 0 && clip.volume <= 4)) {
      fail('volume must be between 0 and 4');
    }
    if (media.kind != MediaKind.image && clip.sourceOut > media.duration) {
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
