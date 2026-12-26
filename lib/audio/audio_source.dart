import 'dart:async';

import 'package:flutter/services.dart';

import '../engine/media_engine.dart';

/// A sound that was found on the internet. Its length is in ticks.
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
}

/// Finds sounds and copies them to the phone. Failures are
/// [PlatformException]s with a message for the user, and the code "cancelled"
/// after [cancel].
abstract interface class AudioSourceProvider {
  /// [words] can also be a link to one item.
  Future<List<FoundSound>> search(String words);

  /// Returns a temporary file with the sound as the source has it. Asking again
  /// gives the same file, so it can be heard first and then imported.
  Future<String> download(FoundSound sound);
  Future<void> cancel(FoundSound sound);

  /// Deletes the fetched files that were not imported.
  Future<void> clear();

  /// The id of a sound and how much of it has arrived, 0 to 1.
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
  Future<List<FoundSound>> search(String words) async => [
    for (final map
        in await _channel.invokeListMethod<Map>('search', words) ?? [])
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
  Future<String> download(FoundSound sound) => _coming[sound.id] ??= _channel
      .invokeMethod<String>('download', sound.id)
      .then((path) => path!)
      .whenComplete(() {
        // Not returned: it would wait for itself.
        unawaited(_coming.remove(sound.id));
      });

  @override
  Future<void> cancel(FoundSound sound) =>
      _channel.invokeMethod('cancel', sound.id);

  @override
  Future<void> clear() => _channel.invokeMethod('clear');
}
