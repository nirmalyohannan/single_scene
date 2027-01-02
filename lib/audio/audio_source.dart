import 'dart:async';

import 'package:flutter/services.dart';

import '../engine/media_engine.dart';
import 'search_filter.dart';

/// A sound or video that was found on the internet. Its length is in ticks.
class FoundSound {
  const FoundSound({
    required this.id,
    required this.title,
    required this.duration,
    required this.address,
    this.author,
    this.picture,
  });

  final String id;
  final String title;
  final int duration;

  /// The page it comes from.
  final String address;
  final String? author;
  final String? picture;

  /// For playlists.
  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'duration': duration,
    'address': address,
    'author': ?author,
    'picture': ?picture,
  };

  factory FoundSound.fromJson(Map<String, Object?> j) => FoundSound(
    id: j['id'] as String,
    title: j['title'] as String,
    duration: j['duration'] as int,
    address: j['address'] as String,
    author: j['author'] as String?,
    picture: j['picture'] as String?,
  );

  /// What it is called while it is fetched: a video has several sizes.
  String keyOf(VideoQuality? quality) =>
      quality == null ? id : '$id-v${quality.lines}';
}

/// Finds sounds and videos and copies them to the phone. Failures are
/// [PlatformException]s with a message for the user, and the code "cancelled"
/// after [cancel].
abstract interface class AudioSourceProvider {
  /// [words] can also be a link to one item.
  Future<List<FoundSound>> search(
    String words, [
    SearchFilter filter = const SearchFilter(),
  ]);

  /// The sizes in which a video can be had, the best first.
  Future<List<VideoQuality>> qualities(FoundSound video);

  /// Returns a temporary file with the sound as the source has it. Asking again
  /// gives the same file, so it can be heard first and then imported.
  /// With a [quality] it is the video in that size, with its sound.
  Future<String> download(FoundSound sound, [VideoQuality? quality]);
  Future<void> cancel(FoundSound sound, [VideoQuality? quality]);

  /// Deletes the fetched files that were not imported.
  Future<void> clear();

  /// The [FoundSound.keyOf] of a file and how much of it has arrived, 0 to 1.
  Stream<(String, double)> get progress;
}

/// YouTube, read by the phone itself.
class YouTubeOnPhone implements AudioSourceProvider {
  YouTubeOnPhone() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'progress') return;
      final [id as String, part as double] = call.arguments as List;
      _progress.add((id, part));
    });
  }

  static const _channel = MethodChannel('single_scene/youtube');
  static final _progress = StreamController<(String, double)>.broadcast();

  final _coming = <String, Future<String>>{};

  @override
  Stream<(String, double)> get progress => _progress.stream;

  @override
  Future<List<FoundSound>> search(
    String words, [
    SearchFilter filter = const SearchFilter(),
  ]) async => [
    for (final map
        in await _channel.invokeListMethod<Map>('search', {
              'words': words,
              'filter': filter.code,
            }) ??
            [])
      FoundSound(
        id: map['id'] as String,
        title: map['title'] as String,
        author: map['author'] as String?,
        duration: microsToTicks(map['durationUs'] as int),
        address: map['address'] as String,
        picture: map['picture'] as String?,
      ),
  ];

  @override
  Future<List<VideoQuality>> qualities(FoundSound video) async =>
      VideoQuality.read(
        (await _channel.invokeMethod<String>('formats', video.id))!,
      );

  @override
  Future<String> download(FoundSound sound, [VideoQuality? quality]) {
    final key = sound.keyOf(quality);
    return _coming[key] ??= _channel
        .invokeMethod<String>(
          'download',
          quality == null
              ? {'id': sound.id}
              : {
                  'id': sound.id,
                  'key': key,
                  'picture': quality.picture,
                  'sound': quality.sound,
                },
        )
        .then((path) => path!)
        .whenComplete(() {
          // Not returned: it would wait for itself.
          unawaited(_coming.remove(key));
        });
  }

  /// Puts a picture and a sound, as YouTube has them, into one file.
  static Future<String> join(String picture, String? sound, String out) async =>
      (await _channel.invokeMethod<String>('join', [picture, sound, out]))!;

  @override
  Future<void> cancel(FoundSound sound, [VideoQuality? quality]) =>
      _channel.invokeMethod('cancel', sound.keyOf(quality));

  @override
  Future<void> clear() => _channel.invokeMethod('clear');
}
