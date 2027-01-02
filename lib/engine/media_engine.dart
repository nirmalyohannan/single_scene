import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import '../grading/scopes.dart';
import 'samples.dart';
import 'work.dart';

/// What only the file itself says. All can be unknown.
class FileFacts {
  const FileFacts({
    this.picture,
    this.sound,
    this.framesPerSecond,
    this.sampleRate,
    this.channels,
  });

  /// The formats, such as HEVC and AAC.
  final String? picture;
  final String? sound;
  final double? framesPerSecond;
  final int? sampleRate;
  final int? channels;
}

class MediaFacts {
  const MediaFacts({
    required this.kind,
    required this.duration,
    required this.width,
    required this.height,
    required this.hasAudio,
    this.isHdr = false,
  });

  final MediaKind kind;
  final int duration;
  final int width;
  final int height;
  final bool hasAudio;
  final bool isHdr;
}

/// A file from the phone's file browser: a copy at [path], or the [problem].
class PickedFile {
  const PickedFile(this.name, {this.path, this.problem});
  final String name;
  final String? path;
  final String? problem;
}

/// How much room an export takes. The bit rates are in EncoderChoice.kt.
enum ExportQuality {
  small('Smaller'),
  high('High'),
  best('Best');

  const ExportQuality(this.label);
  final String label;
}

/// A video in the gallery.
typedef SavedVideo = ({int bytes, String? name});

class ExportSettings {
  const ExportSettings({this.h264 = false, this.quality = ExportQuality.high});

  /// Older devices play H.264, but it needs more room for the same quality.
  final bool h264;
  final ExportQuality quality;

  Map<String, Object?> toMap() => {
    'mime': h264 ? 'video/avc' : null,
    'quality': quality.name,
  };
}

class EncoderFacts {
  const EncoderFacts(this.format, this.bitRate);
  final String format;
  final int bitRate;
}

/// The native engine that decodes, previews and exports.
class MediaEngine {
  MediaEngine() {
    _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('single_scene/engine');

  final _positions = StreamController<(int, bool)>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _progress = StreamController<double>.broadcast();
  final _speech = StreamController<double>.broadcast();
  final _proxy = StreamController<double>.broadcast();

  /// What it is doing for the user now.
  late final work = Work(exportProgress, cancelExport);

  /// Pictures of what filters and effects do.
  late final samples = Samples(this);

  /// Position in ticks, and whether it is playing.
  Stream<(int, bool)> get positions => _positions.stream;
  Stream<String> get previewErrors => _errors.stream;
  Stream<double> get exportProgress => _progress.stream;
  Stream<double> get speechProgress => _speech.stream;
  Stream<double> get proxyProgress => _proxy.stream;

  Future<void> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'position':
        final map = call.arguments as Map;
        _positions.add((
          microsToTicks(map['timeUs'] as int),
          map['playing'] as bool,
        ));
      case 'previewError':
        _errors.add(call.arguments as String);
      case 'exportProgress':
        _progress.add(call.arguments as double);
      case 'proxyProgress':
        _proxy.add(call.arguments as double);
      case 'speechProgress':
        _speech.add(call.arguments as double);
    }
  }

  /// Returns null if the file is not usable media.
  Future<MediaFacts?> probe(String path) async {
    final map = await _channel.invokeMapMethod<String, Object?>('probe', {
      'path': path,
    });
    if (map == null) return null;
    return MediaFacts(
      kind: MediaKind.values.byName(map['kind'] as String),
      duration: microsToTicks(map['durationUs'] as int),
      width: map['width'] as int,
      height: map['height'] as int,
      hasAudio: map['hasAudio'] as bool,
      isHdr: map['isHdr'] as bool? ?? false,
    );
  }

  Future<FileFacts> fileFacts(String path) async {
    final map = await _channel.invokeMapMethod<String, Object?>('fileFacts', {
      'path': path,
    });
    return FileFacts(
      picture: map?['picture'] as String?,
      sound: map?['sound'] as String?,
      framesPerSecond: map?['framesPerSecond'] as double?,
      sampleRate: map?['sampleRate'] as int?,
      channels: map?['channels'] as int?,
    );
  }

  /// Lets the user pick files and copies them to temporary places. [types] are
  /// MIME types; none allows all.
  Future<List<PickedFile>> pickFiles({List<String> types = const []}) async => [
    for (final f
        in await _channel.invokeListMethod<Map>('pickFiles', {
              'types': types,
            }) ??
            const <Map>[])
      PickedFile(
        f['name'] as String,
        path: f['path'] as String?,
        problem: f['error'] as String?,
      ),
  ];

  /// Pages of a PDF as JPEG pictures, from [first], which counts from 0. Throws
  /// a [PlatformException] if it cannot be opened.
  Future<({int count, List<Uint8List> pictures})> pdfPages(
    String path, {
    int first = 0,
    required int count,
  }) async {
    final map = (await _channel.invokeMapMethod<String, Object?>('pdfPages', {
      'path': path,
      'first': first,
      'count': count,
    }))!;
    return (
      count: map['count']! as int,
      pictures: (map['pictures']! as List).cast<Uint8List>(),
    );
  }

  /// The words in an office document, or null if it cannot be read.
  Future<String?> documentText(String path) =>
      _channel.invokeMethod('documentText', {'path': path});

  Future<Uint8List?> thumbnail(String path, int ticks, int height) =>
      _channel.invokeMethod('thumbnail', {
        'path': path,
        'timeUs': ticksToMicros(ticks),
        'height': height,
      });

  /// The loudest sample, 0 to 255, in each hundredth of a second.
  Future<Uint8List?> waveform(String path) =>
      _channel.invokeMethod('waveform', {'path': path});

  /// How strongly new sounds start in each hundredth of a second.
  Future<List<double>> onsets(String path) async =>
      await _channel.invokeMethod<Float32List>('onsets', {'path': path}) ??
      Float32List(0);

  /// How loud a part of a file seems, in LUFS. Null if it is silent.
  Future<double?> loudness(String path, int from, int until) =>
      _channel.invokeMethod('loudness', {
        'path': path,
        'fromUs': ticksToMicros(from),
        'untilUs': ticksToMicros(until),
      });

  /// Listens for steady noise, so that the preview need not wait for it.
  Future<void> findNoise(String path) =>
      _channel.invokeMethod('findNoise', {'path': path});

  /// Plays a file on its own, instead of the one played before.
  Future<void> listen(String path, {int from = 0}) => _channel.invokeMethod(
    'listen',
    {'path': path, 'fromMs': ticksToMicros(from) ~/ 1000},
  );
  Future<void> stopListening() => _channel.invokeMethod('stopListening');

  /// Returns false if the user does not allow the microphone.
  Future<bool> startVoice() async =>
      await _channel.invokeMethod<bool>('startVoice') ?? false;

  /// Returns a temporary file, or null if nothing was recorded.
  Future<String?> stopVoice() => _channel.invokeMethod('stopVoice');

  /// Returns the texture that shows the preview.
  Future<int> openPreview(int width, int height) async => (await _channel
      .invokeMethod<int>('openPreview', {'width': width, 'height': height}))!;

  /// Changes the size of the open preview. It goes on playing.
  Future<void> resizePreview(int width, int height) => _channel.invokeMethod(
    'resizePreview',
    {'width': width, 'height': height},
  );

  Future<void> closePreview() => _channel.invokeMethod('closePreview');

  /// Shows [scene] at [ticks], or goes on playing it. Playing stays in [range]
  /// if that is given.
  Future<void> setScene(
    Map<String, Object?> scene,
    int ticks, {
    (int, int)? range,
  }) => _channel.invokeMethod('setScene', {
    'scene': scene,
    'timeUs': ticksToMicros(ticks),
    if (range case (final from, final to))
      'range': [ticksToMicros(from), ticksToMicros(to)],
  });
  Future<void> seek(int ticks) =>
      _channel.invokeMethod('seek', {'timeUs': ticksToMicros(ticks)});

  /// The width and height of drawn text, as parts of the frame.
  Future<(double, double)> measureText(
    TextContent text,
    Project project,
    double aspect,
  ) async {
    final size = (await _channel.invokeListMethod<double>('measureText', {
      'text': textOf(text, project),
      'aspect': aspect,
    }))!;
    return (size[0], size[1]);
  }

  /// A small copy of one frame of a file, in normal colours but ungraded.
  Future<ScopePixels?> framePixels(MediaItem media, int ticks) async => _pixels(
    await _channel.invokeMapMethod<String, Object?>('framePixels', {
      'path': media.path,
      'timeUs': ticksToMicros(ticks),
      'footage': media.log?.name,
    }),
  );

  /// Finished frames of a timeline as JPEG pictures, [longest] pixels long.
  Future<List<Uint8List>> stills(
    Project project,
    Timeline timeline,
    List<int> frames, {
    required int longest,
    String? ungradedId,
  }) async {
    final shrink = min(1, longest / max(timeline.width, timeline.height));
    final pictures = await _channel.invokeListMethod<Uint8List>('stills', {
      'scene': sceneOf(
        project,
        timeline,
        ungradedId: ungradedId,
        width: max(1, (timeline.width * shrink).round()),
        height: max(1, (timeline.height * shrink).round()),
      ),
      'timesUs': [
        for (final f in frames) ticksToMicros(timeline.frameRate.toTicks(f)),
      ],
    });
    return pictures!;
  }

  /// One JPEG picture with a frame for each of [ticks], in rows with labels.
  Future<Uint8List> contactSheet(
    Project project,
    Timeline timeline,
    List<int> ticks,
    List<String> labels,
  ) async {
    final longest = ticks.length > 20 ? 320 : 384;
    final shrink = min(1, longest / max(timeline.width, timeline.height));
    final width = max(1, (timeline.width * shrink).round());
    final height = max(1, (timeline.height * shrink).round());
    return (await _channel.invokeMethod<Uint8List>('contactSheet', {
      'scene': sceneOf(project, timeline, width: width, height: height),
      'timesUs': [for (final t in ticks) ticksToMicros(t)],
      'labels': labels,
      // About as wide as high.
      'columns': min(ticks.length, sqrt(ticks.length * height / width).ceil()),
    }))!;
  }

  static ScopePixels? _pixels(Map<String, Object?>? map) => map == null
      ? null
      : ScopePixels(
          map['width']! as int,
          map['height']! as int,
          map['bytes']! as Uint8List,
        );

  /// Throws a [PlatformException] that explains why a .cube file is unusable.
  Future<void> checkLut(String path) =>
      _channel.invokeMethod('checkLut', {'path': path});

  /// Throws a [PlatformException] if the file is not a font.
  Future<void> checkFont(String path) =>
      _channel.invokeMethod('checkFont', {'path': path});

  /// A small copy of the frame in the preview, or null if there is none.
  Future<ScopePixels?> scopePixels() async =>
      _pixels(await _channel.invokeMapMethod<String, Object?>('scopePixels'));

  Future<void> play() => _channel.invokeMethod('play');
  Future<void> pause() => _channel.invokeMethod('pause');

  /// The format this device would export in, or null if it cannot.
  Future<EncoderFacts?> encoderFor(
    int width,
    int height,
    FrameRate rate, {
    bool hdr = false,
    ExportSettings settings = const ExportSettings(),
  }) async {
    final map = await _channel.invokeMapMethod<String, Object?>('encoderFor', {
      'width': width,
      'height': height,
      'framesPerSecond': rate.num / rate.den,
      'hdr': hdr,
      'settings': settings.toMap(),
    });
    if (map == null) return null;
    return EncoderFacts(
      map['mime'] == 'video/hevc' ? 'HEVC' : 'H.264',
      map['bitRate'] as int,
    );
  }

  /// Saves a video to the gallery and returns its address there. Throws
  /// [PlatformException] with the code "cancelled" after [cancelExport].
  /// With [more] the next export must follow, unless this one fails.
  Future<String> export(
    Map<String, Object?> scene,
    String name,
    ExportSettings settings, {
    bool more = false,
  }) async => (await _channel.invokeMethod<String>('export', {
    'scene': scene,
    'name': name,
    'settings': settings.toMap(),
    'more': more,
  }))!;

  /// Whether [part] of a file can be copied without encoding it again.
  Future<bool> canCopy(OriginalPart part) async =>
      await _channel.invokeMethod<bool>('canCopy', part.toMap()) ?? false;

  /// Like [export], but the picture and sound stay exactly as recorded.
  Future<String> copyOriginal(
    OriginalPart part,
    String name, {
    bool more = false,
  }) async => (await _channel.invokeMethod<String>('copyOriginal', {
    ...part.toMap(),
    'name': name,
    'more': more,
  }))!;

  /// The videos at these places of the gallery, null where there is none now.
  Future<List<SavedVideo?>> savedVideos(List<String> addresses) async => [
    for (final found
        in await _channel.invokeListMethod<Map<Object?, Object?>?>(
              'savedVideos',
              {'addresses': addresses},
            ) ??
            const <Map<Object?, Object?>?>[])
      found == null
          ? null
          : (bytes: found['bytes']! as int, name: found['name'] as String?),
  ];

  /// A small JPEG picture of a video in the gallery.
  Future<Uint8List?> savedPicture(String address) =>
      _channel.invokeMethod('savedPicture', {'address': address});

  /// Opens the phone's camera app.
  Future<void> openCamera({required bool video}) =>
      _channel.invokeMethod('openCamera', {'video': video});

  /// Offers a saved video to other apps.
  Future<void> share(String address) =>
      _channel.invokeMethod('share', {'address': address});

  /// Languages of the phone's own speech model. Empty if it has none.
  Future<List<String>> speechLanguages() async =>
      await _channel.invokeListMethod<String>('speechLanguages') ?? const [];

  /// Whether the speech model can be used without asking the user. Android
  /// wants the microphone allowed for it, even though it stays off.
  Future<bool> mayReadSpeech() async =>
      await _channel.invokeMethod<bool>('mayReadSpeech') ?? true;
  Future<void> askToReadSpeech() => _channel.invokeMethod('askToReadSpeech');

  /// The words in the scene's sound, each with its start in ticks. Throws
  /// [PlatformException] with the code "cancelled" after [cancelSpeech].
  /// Without [ask] it fails if the user has not allowed it before.
  Future<List<(int, String)>> speech(
    Map<String, Object?> scene,
    String language, {
    bool ask = true,
  }) async => [
    for (final word in (await _channel.invokeListMethod<Map<Object?, Object?>>(
      'startSpeech',
      {'scene': scene, 'language': language, 'ask': ask},
    ))!)
      (microsToTicks(word['timeUs']! as int), word['text']! as String),
  ];
  Future<void> cancelSpeech() => _channel.invokeMethod('cancelSpeech');

  /// Saves a text file in Downloads.
  Future<void> saveText(String text, String fileName) =>
      _channel.invokeMethod('saveText', {'text': text, 'name': fileName});

  /// Saves projects as one file where the user wants. [folders] become 0, 1 and
  /// so on in it. Returns false if the user chose no place. Reports to
  /// [exportProgress], and [cancelExport] ends it.
  Future<bool> writeBackup(
    String name, {
    required String info,
    required List<String> folders,
    required List<String> extra,
  }) async => (await _channel.invokeMethod<bool>('writeBackup', {
    'name': name,
    'info': info,
    'folders': folders,
    'extra': extra,
  }))!;

  /// Lets the user pick a backup and unpacks it into the new folder [target].
  Future<bool> readBackup(String target) async =>
      (await _channel.invokeMethod<bool>('readBackup', {'target': target}))!;

  /// Makes a small copy of a video for the preview. It waits while the preview
  /// plays. Throws a [PlatformException] with the code "cancelled" after
  /// [cancelProxy].
  Future<void> makeProxy(String path, String target) =>
      _channel.invokeMethod('makeProxy', {'path': path, 'target': target});

  /// Whether this phone runs models quickly and correctly.
  Future<ModelSupport> modelSupport() async =>
      switch (await _channel.invokeMethod<String>('modelSupport')) {
        'yes' => ModelSupport.yes,
        'memory' => ModelSupport.memory,
        _ => ModelSupport.graphics,
      };

  /// What touches at a moment of a file select: how likely each place of a
  /// small square is part of the object, from 0 to 255.
  Future<Uint8List> touchObject(
    String model,
    FootagePart part,
    int at,
    List<(Offset, bool)> touches,
  ) async {
    // It would have to wait for that, maybe for minutes.
    if (work.problem case final problem?) {
      throw PlatformException(code: 'busy', message: problem);
    }
    return (await _channel.invokeMethod<Uint8List>('touchObject', {
      'model': model,
      ...part.toMap(),
      'atUs': ticksToMicros(at),
      'touches': _flat(touches),
    }))!;
  }

  /// Writes to [target] where the object is in every frame of [part]. This and
  /// the next one report to [exportProgress], and [cancelExport] ends them.
  Future<void> followObject(
    String model,
    FootagePart part,
    int at,
    List<(Offset, bool)> touches,
    String target,
  ) => _channel.invokeMethod('followObject', {
    'model': model,
    ...part.toMap(),
    'atUs': ticksToMicros(at),
    'touches': _flat(touches),
    'target': target,
  });

  Future<void> findDepth(String model, FootagePart part, String target) =>
      _channel.invokeMethod('findDepth', {
        'model': model,
        ...part.toMap(),
        'target': target,
      });

  /// Writes an improved copy of [part] to [target]. Returns the moment of the
  /// original, in ticks, at which it starts. [fps] is how many pictures a second
  /// slow motion needs.
  Future<int> remake(
    Improvement kind,
    FootagePart part,
    String target, {
    String? model,
    Finding? object,
    int scale = 1,
    double strength = 1,
    double? fps,
  }) async => microsToTicks(
    (await _channel.invokeMethod<int>('remake', {
      'kind': kind.name,
      ...part.toMap(),
      'target': target,
      'isLog': part.media.log != null,
      'model': ?model,
      if (object != null) ...{
        'finding': object.path,
        'findingOffsetUs': ticksToMicros(object.offset),
      },
      'scale': scale,
      'strength': strength,
      'fps': ?fps,
    }))!,
  );

  /// Writes to [target] exactly where the people are in every frame of [part].
  Future<void> findEdges(String model, FootagePart part, String target) =>
      _channel.invokeMethod('findEdges', {
        'model': model,
        ...part.toMap(),
        'target': target,
      });

  /// Writes where the hair, the skin and the clothes are, to one of [targets]
  /// each, in this order.
  Future<void> findBody(String model, FootagePart part, List<String> targets) =>
      _channel.invokeMethod('findBody', {
        'model': model,
        ...part.toMap(),
        'targets': targets,
      });

  /// Writes the speech, the music and all other sounds of [part] to one of
  /// [targets] each, in this order.
  Future<void> splitSound(
    String model,
    FootagePart part,
    List<String> targets,
  ) => _channel.invokeMethod('splitSound', {
    'model': model,
    ...part.toMap(),
    'targets': targets,
  });

  /// How near a place is, from 0 to 1, in a file of [findDepth].
  Future<double> depthAt(String path, int ticks, Offset at) async =>
      (await _channel.invokeMethod<double>('depthAt', {
        'path': path,
        'timeUs': ticksToMicros(ticks),
        'x': at.dx,
        'y': at.dy,
      }))!;

  /// Finds how the camera moved in [part]. Needs no model.
  Future<void> findCamera(FootagePart part, String target) =>
      _channel.invokeMethod('findCamera', {...part.toMap(), 'target': target});

  /// How much larger a picture is shown so that holding it [steady], as in
  /// [steadyOf], shows no edges.
  Future<double> steadyZoom(Map<String, Object?> steady) async =>
      (await _channel.invokeMethod<double>('steadyZoom', {'steady': steady}))!;

  /// The place on the picture as filmed that is shown at [at] when it is held
  /// [steady].
  Future<Offset> filmedPlace(
    Map<String, Object?> steady,
    int ticks,
    Offset at,
  ) async {
    final place = (await _channel.invokeMethod<Float64List>('filmedPlace', {
      'steady': steady,
      'timeUs': ticksToMicros(ticks),
      'x': at.dx,
      'y': at.dy,
    }))!;
    return Offset(place[0], place[1]);
  }

  /// Where [object] is at each of [ticks] of its file, or null where it is not
  /// seen. Places are from 0 to 1 of the whole picture, held [steady].
  Future<List<ObjectPlace?>> objectPlaces(
    Finding object,
    List<int> ticks, {
    Map<String, Object?>? steady,
  }) async {
    final v = (await _channel.invokeMethod<Float64List>('objectPlaces', {
      'object': foundOf(object),
      'timesUs': Int64List.fromList([for (final t in ticks) ticksToMicros(t)]),
      'steady': ?steady,
    }))!;
    return [
      for (var i = 0; i < v.length; i += 7)
        v[i + 6] == 0
            ? null
            : (
                middle: Offset(v[i], v[i + 1]),
                box: Rect.fromLTRB(v[i + 2], v[i + 3], v[i + 4], v[i + 5]),
              ),
    ];
  }

  /// Where the place of the scene that is at [at] at the moment [from] is at
  /// each of [ticks], or null in another scene.
  Future<List<ScenePlace?>> scenePlaces(
    Finding camera,
    int from,
    Offset at,
    List<int> ticks, {
    Map<String, Object?>? steady,
  }) async {
    final v = (await _channel.invokeMethod<Float64List>('scenePlaces', {
      'camera': foundOf(camera),
      'atUs': ticksToMicros(from),
      'x': at.dx,
      'y': at.dy,
      'timesUs': Int64List.fromList([for (final t in ticks) ticksToMicros(t)]),
      'steady': ?steady,
    }))!;
    return [
      for (var i = 0; i < v.length; i += 5)
        v[i + 4] == 0
            ? null
            : (at: Offset(v[i], v[i + 1]), size: v[i + 2], degrees: v[i + 3]),
    ];
  }

  /// Frees what [touchObject] and [followObject] keep for the next time.
  Future<void> closeFinder() => _channel.invokeMethod('closeFinder');

  static List<double> _flat(List<(Offset, bool)> touches) => [
    for (final (at, isObject) in touches) ...[at.dx, at.dy, isObject ? 1 : 0],
  ];

  Future<void> cancelProxy() => _channel.invokeMethod('cancelProxy');

  /// What the app takes on this phone, in bytes, and its version.
  Future<Map<String, Object?>> appSpace() async =>
      await _channel.invokeMapMethod<String, Object?>('appSpace') ?? const {};

  /// Deletes files that are only needed for a moment.
  Future<void> clearTemporary() => _channel.invokeMethod('clearTemporary');

  Future<void> cancelExport() => _channel.invokeMethod('cancelExport');
}

/// Whether a phone can run models, or what it lacks for them.
enum ModelSupport { yes, memory, graphics }

/// What can be made better in a new copy of a clip's footage.
enum Improvement { erase, denoise, enlarge, brighten, clear, smooth, speech }

/// A part of a file that a model looks at, in ticks.
class FootagePart {
  const FootagePart(this.media, this.from, this.to);
  final MediaItem media;
  final int from;
  final int to;

  Map<String, Object?> toMap() => {
    'path': media.path,
    'isImage': media.kind == MediaKind.image,
    'fromUs': ticksToMicros(from),
    'untilUs': ticksToMicros(to),
    'footage': ?media.log?.name,
  };
}

/// A part of an original file, in ticks.
class OriginalPart {
  const OriginalPart(this.path, this.from, this.length);
  final String path;
  final int from;
  final int length;

  Map<String, Object?> toMap() => {
    'path': path,
    'fromUs': ticksToMicros(from),
    'lengthUs': ticksToMicros(length),
  };
}

/// The part of a file that a timeline shows, if it is one clip that nothing
/// was done to except shortening it. Otherwise null.
OriginalPart? untouchedPart(Project project, Timeline timeline) {
  final used = [
    for (final t in timeline.tracks)
      if (t.clips.isNotEmpty) t,
  ];
  if (used.length != 1 || used.single.clips.length != 1) return null;
  final track = used.single;
  final clip = track.clips.single;
  final media = project.mediaById(clip.mediaId);
  // A clip that was only placed, compared without its place.
  final plain = Clip(
    id: clip.id,
    mediaId: clip.mediaId,
    start: 0,
    duration: clip.duration,
    sourceIn: clip.sourceIn,
  );
  final same =
      media.kind == MediaKind.video &&
      media.log == null &&
      !track.hidden &&
      !track.muted &&
      jsonEncode(clip.toJson()) == jsonEncode(plain.toJson()) &&
      // Another shape would show bars at the sides.
      (media.width * timeline.height - media.height * timeline.width).abs() <=
          media.width * timeline.height ~/ 100;
  return same ? OriginalPart(media.path, clip.sourceIn, clip.duration) : null;
}

List<MediaItem> _shownVideos(Project project, Timeline timeline) => [
  for (final t in timeline.tracks)
    if (t.kind == TrackKind.video && !t.hidden)
      for (final c in t.clips)
        if (project.mediaById(c.mediaId) case final m)
          if (m.kind == MediaKind.video)
            m
          else if (m.kind == MediaKind.timeline)
            ..._shownVideos(project, project.timelineById(m.id)),
];

/// The lines of the most detailed video on a timeline, or 0.
int sharpestLines(Project project, Timeline timeline) => _shownVideos(
  project,
  timeline,
).fold(0, (side, m) => max(side, min(m.width, m.height)));

/// The smallest of the [possible] sizes that keeps all detail of the footage,
/// or else the largest.
int keepingSize(Iterable<int> possible, int lines) {
  final sizes = possible.toList()..sort();
  return sizes.firstWhere((s) => s * 1.02 >= lines, orElse: () => sizes.last);
}

/// What an export would lose compared with the footage, in plain words.
List<String> exportLosses(
  Project project,
  Timeline timeline,
  int width,
  int height,
  ExportSettings settings,
) {
  final shown = _shownVideos(project, timeline);
  final sharpest = sharpestLines(project, timeline);
  return [
    if (sharpest > min(width, height) * 1.02)
      'Your footage has more detail than this size keeps '
          '($sharpest instead of ${min(width, height)} lines).',
    if (!timeline.hdr && shown.any((m) => m.isHdr))
      'HDR footage is turned into normal colours. To keep it, turn on HDR '
          'in the menu of the timeline.',
    if (settings.quality == ExportQuality.small)
      'Fine moving detail can suffer in a smaller file.',
  ];
}

int ticksToMicros(int ticks) => ticks * 10 ~/ 7056;

/// Rounds up, so converting back gives the same microsecond.
int microsToTicks(int micros) => (micros * 7056 + 9) ~/ 10;

/// The middle of an object, and the box around it.
typedef ObjectPlace = ({Offset middle, Rect box});

/// A place in a scene, and how much larger and turned it became.
typedef ScenePlace = ({Offset at, double size, double degrees});

Map<String, Object?> foundOf(Finding f) => {
  'path': f.path,
  'offsetUs': ticksToMicros(f.offset),
};

/// How the engine holds [clip] still, if it should.
Map<String, Object?>? steadyOf(Project project, Clip clip) =>
    switch (clip.steady) {
      null => null,
      final s => {
        'camera': foundOf(
          project.findings.firstWhere((f) => f.id == s.cameraId),
        ),
        'strength': s.strength,
        'still': s.still,
      },
    };

/// Describes a timeline for the engine, optionally in another size. The clip
/// or area [ungradedId] is left without its grade. The picture of [showRangeOf]
/// is grey where its grade changes nothing, and [tintedArea] is only red. [proxies] are pictures to show instead of
/// the original files, by the id of their media: only for the preview. With
/// [onlyClip] no other picture is there. Without [steady] all is as filmed.
Map<String, Object?> sceneOf(
  Project project,
  Timeline timeline, {
  int? width,
  int? height,
  bool graded = true,
  String? ungradedId,
  String? showRangeOf,
  String? tintedArea,
  Map<String, String> proxies = const {},
  String? onlyClip,
  bool steady = true,
}) {
  final size = (height ?? timeline.height) / timeline.height;

  /// Another timeline, as detailed as this one. Only its picture or its sound.
  Map<String, Object?> nested(MediaItem media, {required bool picture}) {
    int even(int side) => max(16, (side * size / 2).round() * 2);
    final scene = sceneOf(
      project,
      project.timelineById(media.id),
      width: even(media.width),
      height: even(media.height),
      graded: graded,
      proxies: proxies,
      steady: steady,
    );
    return {
      ...scene,
      picture ? 'audioClips' : 'videoTracks': const <Object?>[],
    };
  }

  Map<String, Object?> props(Map<ClipProp, Animated> all) => {
    for (final MapEntry(:key, :value) in all.entries)
      key.name: value.moves
          ? [
              for (final k in value.keys)
                [ticksToMicros(k.at), k.value, k.easing.name],
            ]
          : value.fixed,
  };

  /// The grade of a clip, or of an area, if it changes anything.
  Map<String, Object?>? shownGrade(String id, Grade grade) =>
      id == showRangeOf && grade.range != null
      ? {...gradeOf(grade, project), 'showRange': true}
      : graded && id != ungradedId && !grade.isNone && grade.strength > 0
      ? gradeOf(grade, project)
      : null;

  Map<String, Object?> found(String id) =>
      foundOf(project.findings.firstWhere((f) => f.id == id));

  List<Object> mask(Mask m) => switch (m.objectId) {
    null => m.toJson(),
    final id => [m.shape.name, m.inverted, found(id)],
  };

  Map<String, Object?> clip(Clip c, MediaItem media, {bool picture = true}) {
    final start = ticksToMicros(c.start);
    return {
      'id': c.id,
      if (media.kind == MediaKind.timeline) ...{
        'path': 'timeline:${media.id}',
        'nested': nested(media, picture: picture),
      } else
        'path': (picture ? proxies[media.id] : null) ?? media.path,
      'startUs': start,
      'durationUs': ticksToMicros(c.end) - start,
      'sourceInUs': ticksToMicros(c.sourceIn),
      'speed': c.speedPercent / 100,
      'speedCurve': [
        for (final p in c.speedCurve) [ticksToMicros(p.at), p.speed],
      ],
      'reversed': c.reversed,
      'keepPitch': !c.pitchFollowsSpeed,
      'mediaDurationUs': ticksToMicros(media.duration),
      if (media.log case final log?) 'footage': log.name,
      if (c.freezeAt case final at?) 'freezeUs': ticksToMicros(at),
      'props': props(c.props),
      'crop': c.crop.toJson(),
      'flipX': c.flipX,
      'flipY': c.flipY,
      'blend': c.blend.name,
      'fadeInUs': ticksToMicros(c.fadeIn),
      'fadeOutUs': ticksToMicros(c.fadeOut),
      'isImage': media.kind == MediaKind.image,
      if (media.kind == MediaKind.adjustment) 'isAdjustment': true,
      if (c.text case final text?) 'text': textOf(text, project),
      if (c.drawing case final drawing?) 'drawing': drawingOf(drawing),
      if (c.onlyPeople) 'onlyPeople': true,
      if (picture && c.peopleId != null) 'people': found(c.peopleId!),
      if (c.smooth) 'smooth': true,
      if (c.mask != null) 'mask': mask(c.mask!),
      if (picture && c.depthId != null) 'depth': found(c.depthId!),
      if (picture && steady) 'steady': ?steadyOf(project, c),
      if (c.key case final key?)
        'key': [...key.rgb, key.strength, key.edge, key.spill],
      'grade': ?shownGrade(c.id, c.grade),
      if (graded && picture && c.areas.isNotEmpty)
        'areas': [
          for (final area in c.areas)
            {
              'mask': mask(area.mask),
              'props': props({
                for (final e in area.props.entries)
                  if (area.id != tintedArea || e.key.isMask) e.key: e.value,
              }),
              'grade': ?area.id == tintedArea
                  ? gradeOf(_tint, project)
                  : shownGrade(area.id, area.grade),
            },
        ],
    };
  }

  /// Sound overlaps for as long as the picture of a transition does.
  Map<String, Object?> sound(Track track, int i, MediaItem media) {
    final c = track.clips[i];
    final before = track.transitionHalf(i);
    final after = i + 1 < track.clips.length ? track.transitionHalf(i + 1) : 0;
    return clip(
      c.copyWith(
        start: c.start - before,
        duration: c.duration + before + after,
        sourceIn: c.sourceAt(c.start - before),
        fadeIn: before > 0 ? before * 2 : null,
        fadeOut: after > 0 ? after * 2 : null,
      ),
      media,
      picture: false,
    );
  }

  return {
    'width': width ?? timeline.width,
    'height': height ?? timeline.height,
    'frameRateNum': timeline.frameRate.num,
    'frameRateDen': timeline.frameRate.den,
    'hdr': timeline.hdr,
    'videoTracks': [
      for (final track in timeline.tracks)
        if (track.kind == TrackKind.video && !track.hidden)
          [
            for (final (i, c) in track.clips.indexed)
              if (onlyClip == null || c.id == onlyClip)
                {
                  ...clip(c, project.mediaById(c.mediaId)),
                  if (onlyClip == null)
                    if (track.transitionHalf(i) case final half
                        when half > 0) ...{
                      'transition': c.transition!.kind.name,
                      'transitionHalfUs': ticksToMicros(half),
                    },
                  if (track.edgesOf(i) case final edges) ...{
                    if (edges.intro > 0) ...{
                      'intro': c.intro!.kind.name,
                      'introUs': ticksToMicros(edges.intro),
                    },
                    if (edges.outro > 0) ...{
                      'outro': c.outro!.kind.name,
                      'outroUs': ticksToMicros(edges.outro),
                    },
                  },
                },
          ],
    ],
    'audioClips': [
      for (final track in timeline.tracks)
        if (!track.muted)
          for (final (i, c) in track.clips.indexed)
            if (project.mediaById(c.mediaId) case final media
                when media.hasAudio && c.freezeAt == null && !_silent(c))
              sound(track, i, media),
    ],
  };
}

/// Red also where the picture is dark or another grade takes colour away.
const _tint = Grade(
  curves: {
    CurveChannel.red: [(0, 0.45), (1, 1)],
    CurveChannel.green: [(0, 0), (1, 0.4)],
    CurveChannel.blue: [(0, 0), (1, 0.4)],
  },
);

/// Text for the engine, which knows fonts by their Android names.
Map<String, Object?> textOf(TextContent text, Project project) => {
  ...text.toJson(),
  'family': text.font.family,
  if (packFont(text.fontId) case final font?) ...{
    'fontPath': 'asset:flutter_assets/assets/fonts/${font.file}.ttf',
    'fontWeighted': font.weighted,
  } else if (text.fontId case final id?)
    'fontPath': project.fonts.firstWhere((f) => f.id == id).path,
  'wordStartsUs': [for (final at in text.wordStarts) ticksToMicros(at)],
};

/// The lines of a drawing, which the engine only has to connect.
Map<String, Object?> drawingOf(Drawing drawing) => {
  'reachX': drawing.reach.$1,
  'reachY': drawing.reach.$2,
  'strokes': [
    for (final s in drawing.strokes)
      {
        'color': s.color,
        'width': s.width,
        'filled': s.isFilled,
        'lines': [
          for (final line in s.lines)
            Float64List.fromList([
              for (final (x, y) in line) ...[x, y],
            ]),
        ],
      },
  ],
};

/// The numbers that the engine's shader needs.
Map<String, Object?> gradeOf(Grade g, Project project) {
  final warmth = g[GradeProp.temperature];
  final tint = g[GradeProp.tint];
  // Light of each colour, without changing the brightness of grey.
  final balance = [
    pow(2, 0.5 * warmth + 0.15 * tint),
    pow(2, -0.3 * tint),
    pow(2, -0.5 * warmth + 0.15 * tint),
  ];
  final grey = 0.2126 * balance[0] + 0.7152 * balance[1] + 0.0722 * balance[2];
  final light = pow(2, g[GradeProp.exposure]) / grey;

  List<double> wheel(Wheel w, double Function(double) convert) => [
    for (final v in (g.wheels[w] ?? const Rgb()).values) convert(v),
  ];

  double curve(CurveChannel channel, double x) {
    final points = g.curves[channel];
    return points == null ? x : curveAt(points, x);
  }

  return {
    'light': [for (final b in balance) (b * light).toDouble()],
    for (final p in const [
      GradeProp.brightness,
      GradeProp.contrast,
      GradeProp.highlights,
      GradeProp.shadows,
      GradeProp.whites,
      GradeProp.blacks,
      GradeProp.saturation,
      GradeProp.vibrance,
      GradeProp.fade,
      GradeProp.sharpen,
      GradeProp.denoise,
      GradeProp.vignette,
    ])
      p.name: g[p],
    'lift': wheel(Wheel.lift, (v) => v * 0.25),
    'gamma': wheel(Wheel.gamma, (v) => pow(2, -v).toDouble()),
    'gain': wheel(Wheel.gain, (v) => pow(2, v).toDouble()),
    'offset': wheel(Wheel.offset, (v) => v * 0.25),
    if (g.hsl.isNotEmpty)
      'hsl': [
        for (final band in HueBand.values)
          if (g.hsl[band] ?? const Hsl() case final v) ...[
            v.hue,
            v.saturation,
            v.luminance,
          ],
      ],
    // Red, green, blue for each of 256 input levels.
    if (g.curves.isNotEmpty)
      'curves': [
        for (var i = 0; i < 256; i++)
          for (final channel in const [
            CurveChannel.red,
            CurveChannel.green,
            CurveChannel.blue,
          ])
            curve(channel, curve(CurveChannel.master, i / 255)),
      ],
    if (g.lut case final use?) ...{
      'lutPath': project.luts.firstWhere((l) => l.id == use.lutId).path,
      'lutStrength': use.strength,
      'lutFirst': use.first,
    },
    if (g.range case final r?)
      'range': [
        r.hue,
        r.hueWidth,
        r.softness,
        r.saturationFrom,
        r.lightFrom,
        r.lightTo,
        r.invert ? 1.0 : 0.0,
      ],
    'strength': g.strength,
  };
}

bool _silent(Clip c) {
  final volume = c.prop(ClipProp.volume);
  return !volume.moves && volume.fixed == 0;
}

/// Scales so the shorter side is [shortSide], keeping both sides even.
(int, int) scaledSize(Timeline timeline, int shortSide) {
  final scale =
      shortSide /
      (timeline.width < timeline.height ? timeline.width : timeline.height);
  int even(int side) => (side * scale / 2).round() * 2;
  return (even(timeline.width), even(timeline.height));
}
