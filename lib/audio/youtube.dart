import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:scene_bridge/client.dart';
import 'package:scene_core/scene_core.dart';

import 'audio_source.dart';
import 'search_filter.dart';

/// YouTube, read by the paired computer. It must be running the bridge.
class YouTubeOnComputer implements AudioSourceProvider {
  YouTubeOnComputer(
    this._pairing, {
    Directory? folder,
    this.join = YouTubeOnPhone.join,
  }) : _folder = folder ?? defaultFolder;

  static Directory get defaultFolder =>
      Directory('${Directory.systemTemp.path}/youtube');

  final Pairing _pairing;
  final Directory _folder;

  /// Puts the two files of a video into one. Replaced in tests.
  final Future<String> Function(String picture, String? sound, String out) join;
  final _progress = StreamController<(String, double)>.broadcast();
  final _coming = <String, HttpClient>{};

  @override
  Stream<(String, double)> get progress => _progress.stream;

  @override
  Future<List<FoundSound>> search(
    String words, [
    SearchFilter filter = const SearchFilter(),
  ]) async {
    final client = _pairing.newClient();
    try {
      final answer = await _ask(client, 'search', {
        'q': words,
        'filter': ?filter.code,
      });
      final text = await answer.transform(utf8.decoder).join();
      return [
        for (final line in const LineSplitter().convert(text))
          if (jsonDecode(line)
              case {
                    'id': final String id,
                    'title': final String title,
                    // Live streams have no end that could be copied.
                    'duration': final num seconds,
                  } &&
                  final Map map
              when seconds > 0)
            FoundSound(
              id: id,
              title: title,
              author: (map['channel'] ?? map['uploader']) as String?,
              duration: (seconds * ticksPerSecond).round(),
              address: 'https://www.youtube.com/watch?v=$id',
              picture: 'https://i.ytimg.com/vi/$id/mqdefault.jpg',
            ),
      ];
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<List<VideoQuality>> qualities(FoundSound video) async {
    final client = _pairing.newClient();
    try {
      final answer = await _ask(client, 'formats', {'id': video.id});
      return VideoQuality.read(await answer.transform(utf8.decoder).join());
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<String> download(FoundSound sound, [VideoQuality? quality]) async {
    final key = sound.keyOf(quality);
    final client = _coming[key] = _pairing.newClient();
    try {
      if (quality == null) {
        return await _fetch(client, 'sound', {'id': sound.id}, sound.id, key);
      }
      var done = 0;
      Future<String> part(String format) => _fetch(
        client,
        'format',
        {'id': sound.id, 'format': format},
        '$key.$format',
        key,
        all: quality.bytes,
        before: done,
        onDone: (bytes) => done += bytes,
      );
      final picture = await part(quality.picture);
      final tone = quality.sound == null ? null : await part(quality.sound!);
      final file = File('${_folder.path}/$key.${picture.split('.').last}');
      await join(picture, tone, file.path);
      for (final p in [picture, ?tone]) {
        File(p).deleteSync();
      }
      return file.path;
    } on IOException {
      if (_coming[key] == client) rethrow;
      throw PlatformException(code: 'cancelled');
    } finally {
      if (_coming[key] == client) _coming.remove(key);
      client.close(force: true);
    }
  }

  /// Copies one file into the folder as [name], with the ending it has on the
  /// computer. It is one part of [all] bytes, after the first [before].
  Future<String> _fetch(
    HttpClient client,
    String what,
    Map<String, String> query,
    String name,
    String key, {
    int all = 0,
    int before = 0,
    void Function(int bytes)? onDone,
  }) async {
    final answer = await _ask(client, what, query);
    // Only the kind of file is taken from the answer.
    final kind = RegExp(r'\.(\w{1,5})$')
        .firstMatch(answer.headers.value('x-file-name') ?? '')?[1];
    _folder.createSync(recursive: true);
    final file = File('${_folder.path}/$name.${kind ?? 'webm'}');
    final part = File('${file.path}.part');
    final out = part.openWrite();
    final whole = all > 0 ? all : answer.contentLength;
    var done = 0;
    try {
      await for (final data in answer) {
        out.add(data);
        done += data.length;
        _progress.add((key, min(1, (before + done) / whole)));
      }
    } finally {
      await out.close();
    }
    onDone?.call(done);
    return part.renameSync(file.path).path;
  }

  @override
  Future<void> cancel(FoundSound sound, [VideoQuality? quality]) async =>
      _coming.remove(sound.keyOf(quality))?.close(force: true);

  @override
  Future<void> clear() => _clear(_folder);

  static Future<void> _clear(Directory folder) async {
    if (folder.existsSync()) await folder.delete(recursive: true);
  }

  Future<HttpClientResponse> _ask(
    HttpClient client,
    String what,
    Map<String, String> query,
  ) async {
    final answer = await _pairing.get(
      client,
      Uri(path: '/youtube/$what', queryParameters: query),
    );
    if (answer.statusCode == HttpStatus.ok) return answer;
    throw PlatformException(
      code: 'failed',
      message: await answer.transform(utf8.decoder).join(),
    );
  }
}

/// YouTube as it can be reached now. [pairing] is the computer, if any.
YouTube youTubeWith(Pairing? pairing) => YouTube(
  YouTubeOnPhone(),
  pairing == null ? null : YouTubeOnComputer(pairing),
);

/// Asks [phone] first and, where that fails, [computer].
class YouTube implements AudioSourceProvider {
  YouTube(this.phone, this.computer);
  final AudioSourceProvider phone;

  /// Null without a paired computer.
  final AudioSourceProvider? computer;

  final _cancelled = <String>{};

  @override
  late final Stream<(String, double)> progress = switch (computer) {
    null => phone.progress,
    final computer => _both(phone.progress, computer.progress),
  };

  static Stream<T> _both<T>(Stream<T> a, Stream<T> b) => Stream.multi((out) {
    final parts = [a.listen(out.add), b.listen(out.add)];
    out.onCancel = () => Future.wait([for (final p in parts) p.cancel()]);
  }, isBroadcast: true);

  Future<T> _try<T>(
    Future<T> Function(AudioSourceProvider) ask, {
    String? id,
  }) async {
    try {
      return await ask(phone);
    } on PlatformException catch (onPhone) {
      final computer = this.computer;
      if (computer == null ||
          onPhone.code == 'cancelled' ||
          _cancelled.contains(id)) {
        rethrow;
      }
      try {
        return await ask(computer);
      } on PlatformException catch (e) {
        if (e.code == 'cancelled') rethrow;
        throw onPhone;
      } catch (_) {
        // The computer is off or away, which is not what the user asked about.
        throw onPhone;
      }
    }
  }

  @override
  Future<List<FoundSound>> search(
    String words, [
    SearchFilter filter = const SearchFilter(),
  ]) => _try((source) => source.search(words, filter));

  @override
  Future<List<VideoQuality>> qualities(FoundSound video) =>
      _try((source) => source.qualities(video));

  @override
  Future<String> download(FoundSound sound, [VideoQuality? quality]) {
    final key = sound.keyOf(quality);
    _cancelled.remove(key);
    return _try((source) => source.download(sound, quality), id: key);
  }

  @override
  Future<void> cancel(FoundSound sound, [VideoQuality? quality]) async {
    _cancelled.add(sound.keyOf(quality));
    await phone.cancel(sound, quality);
    await computer?.cancel(sound, quality);
  }

  @override
  Future<void> clear() async {
    await phone.clear();
    // Also when the computer was disconnected since.
    await (computer?.clear() ??
        YouTubeOnComputer._clear(YouTubeOnComputer.defaultFolder));
  }
}
