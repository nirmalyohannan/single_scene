import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_bridge/client.dart' show Pairing;
import 'package:scene_bridge/server.dart' as computer;
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/audio/audio_source.dart';
import 'package:single_scene/audio/youtube.dart';

class _BrokenPhone implements AudioSourceProvider {
  var code = 'failed';
  Never _fail() => throw PlatformException(code: code, message: 'phone');
  @override
  Future<List<FoundSound>> search(String words) async => _fail();
  @override
  Future<String> download(FoundSound sound) async => _fail();
  @override
  Future<void> cancel(FoundSound sound) async {}
  @override
  Future<void> clear() async {}
  @override
  Stream<(String, double)> get progress => const Stream.empty();
}

void main() {
  late Directory folder;
  late computer.Bridge bridge;
  late YouTube youtube;
  final phone = _BrokenPhone();
  final asked = <List<String>>[];
  var script = '';

  setUp(() async {
    phone.code = 'failed';
    asked.clear();
    folder = Directory.systemTemp.createTempSync('youtube_test');
    final identity = await computer.Identity.load(folder);
    bridge = await computer.Bridge.start(
      identity: identity,
      providers: [],
      address: '127.0.0.1',
      port: 0,
      youtube: computer.YouTubeOnComputer(
        Directory('${folder.path}/tool'),
        fetchTool: (tool) async => tool.writeAsStringSync('new'),
        run: (program, args) {
          asked.add(args);
          final target = args.contains('-o')
              ? args[args.indexOf('-o') + 1]
              : '';
          return Process.start('sh', [
            '-c',
            script,
            'sh',
            target.replaceAll('%(ext)s', 'webm'),
          ]);
        },
      ),
    );
    youtube = YouTube(
      phone,
      YouTubeOnComputer(
        Pairing(
          hosts: ['127.0.0.1'],
          port: bridge.port,
          token: identity.token,
          fingerprint: identity.certificateFingerprint,
        ),
        folder: Directory('${folder.path}/phone'),
      ),
    );
  });
  tearDown(() async {
    await bridge.close();
    folder.deleteSync(recursive: true);
  });

  const sound = FoundSound(
    id: 'abcdefghijk',
    title: 'Song',
    duration: ticksPerSecond,
    address: '',
  );

  test('the computer finds what the phone cannot', () async {
    final lines = [
      {'id': 'abcdefghijk', 'title': 'Sóng', 'duration': 2.5, 'channel': 'Me'},
      {'id': 'bbbbbbbbbbb', 'title': 'Live', 'duration': null},
    ].map(jsonEncode).join('\n');
    script = "cat <<'X'\n$lines\nX";
    final found = (await youtube.search('programming & more')).single;
    expect(found.title, 'Sóng');
    expect(found.author, 'Me');
    expect(found.duration, 2.5 * ticksPerSecond);
    expect(asked.single.last, 'ytsearch20:programming & more');
    await youtube.search('https://youtu.be/abcdefghijk?t=3');
    expect(asked.last.last, 'https://www.youtube.com/watch?v=abcdefghijk');
  });

  test('a sound arrives whole, and nothing stays on the computer', () async {
    script = r'head -c 300000 /dev/zero > "$1"';
    final parts = <double>[];
    final listening = youtube.progress.listen((p) => parts.add(p.$2));
    final path = await youtube.download(sound);
    expect(path, endsWith('/phone/abcdefghijk.webm'));
    expect(File(path).lengthSync(), 300000);
    await pumpEventQueue();
    expect(parts.last, 1);
    await listening.cancel();
    expect(Directory('${folder.path}/tool').listSync().map((f) => f.path), [
      endsWith('/yt-dlp'),
    ]);
  });

  test("where both fail, the phone's reason is given", () async {
    script = 'echo "ERROR: gone" >&2; exit 1';
    final says = throwsA(
      isA<PlatformException>().having((e) => e.message, 'message', 'phone'),
    );
    await expectLater(youtube.search('x'), says);
    await expectLater(youtube.download(sound), says);
    await bridge.close();
    await expectLater(youtube.search('x'), says);
  });

  test('a cancelled download is not asked for again', () async {
    phone.code = 'cancelled';
    await expectLater(
      youtube.download(sound),
      throwsA(isA<PlatformException>()),
    );
    expect(asked, isEmpty);
    phone.code = 'failed';
    script = 'sleep 2';
    final coming = youtube.download(sound);
    final ended = expectLater(
      coming,
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'cancelled'),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await youtube.cancel(sound);
    await ended;
  });
}
