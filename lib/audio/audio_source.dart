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

  /// An address that can be played at once.
  Future<String> stream(FoundSound sound);

  /// Returns a temporary file with the sound as the source has it.
  Future<String> download(FoundSound sound);
  Future<void> cancel();

  /// How much of the download is done, 0 to 1.
  Stream<double> get progress;
}

/// YouTube, read by the phone itself.
class YouTubeOnPhone implements AudioSourceProvider {
  YouTubeOnPhone() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'progress') _progress.add(call.arguments as double);
    });
  }

  static const _channel = MethodChannel('single_scene/youtube');
  static final _progress = StreamController<double>.broadcast();

  /// Finding an address takes seconds, and it stays valid for hours.
  final _streams = <String, String>{};

  @override
  Stream<double> get progress => _progress.stream;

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
  Future<String> stream(FoundSound sound) async => _streams[sound.id] ??=
      (await _channel.invokeMethod<String>('stream', sound.id))!;

  @override
  Future<String> download(FoundSound sound) async =>
      (await _channel.invokeMethod<String>('download', sound.id))!;

  @override
  Future<void> cancel() => _channel.invokeMethod('cancel');
}
