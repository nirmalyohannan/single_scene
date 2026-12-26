import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:scene_bridge/client.dart';
import 'package:scene_core/scene_core.dart';

import 'audio_source.dart';

/// YouTube, read by the paired computer. It must be running the bridge.
class YouTubeOnComputer implements AudioSourceProvider {
  YouTubeOnComputer(this._pairing, {Directory? folder})
    : _folder = folder ?? defaultFolder;

  static Directory get defaultFolder =>
      Directory('${Directory.systemTemp.path}/youtube');

  final Pairing _pairing;
  final Directory _folder;
  final _progress = StreamController<(String, double)>.broadcast();
  final _coming = <String, HttpClient>{};

  @override
  Stream<(String, double)> get progress => _progress.stream;

  @override
  Future<List<FoundSound>> search(String words) async {
    final client = _pairing.newClient();
    try {
      final answer = await _ask(client, 'search', {'q': words});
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
  Future<String> download(FoundSound sound) async {
    final client = _coming[sound.id] = _pairing.newClient();
    try {
      final answer = await _ask(client, 'sound', {'id': sound.id});
      // Only the kind of file is taken from the answer.
      final kind = RegExp(r'\.(\w{1,5})$')
          .firstMatch(answer.headers.value('x-file-name') ?? '')?[1];
      _folder.createSync(recursive: true);
      final file = File('${_folder.path}/${sound.id}.${kind ?? 'webm'}');
      final part = File('${file.path}.part');
      final out = part.openWrite();
      var done = 0;
      try {
        await for (final data in answer) {
          out.add(data);
          done += data.length;
          _progress.add((sound.id, done / answer.contentLength));
        }
      } finally {
        await out.close();
      }
      return part.renameSync(file.path).path;
    } on IOException {
      if (_coming[sound.id] == client) rethrow;
      throw PlatformException(code: 'cancelled');
    } finally {
      if (_coming[sound.id] == client) _coming.remove(sound.id);
      client.close(force: true);
    }
  }

  @override
  Future<void> cancel(FoundSound sound) async =>
      _coming.remove(sound.id)?.close(force: true);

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
  Future<List<FoundSound>> search(String words) =>
      _try((source) => source.search(words));

  @override
  Future<String> download(FoundSound sound) {
    _cancelled.remove(sound.id);
    return _try((source) => source.download(sound), id: sound.id);
  }

  @override
  Future<void> cancel(FoundSound sound) async {
    _cancelled.add(sound.id);
    await phone.cancel(sound);
    await computer?.cancel(sound);
  }

  @override
  Future<void> clear() async {
    await phone.clear();
    // Also when the computer was disconnected since.
    await (computer?.clear() ??
        YouTubeOnComputer._clear(YouTubeOnComputer.defaultFolder));
  }
}
