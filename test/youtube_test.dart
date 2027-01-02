import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_bridge/client.dart' show Pairing;
import 'package:scene_bridge/server.dart' as computer;
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/audio/audio_source.dart';
import 'package:single_scene/audio/search_filter.dart';
import 'package:single_scene/audio/youtube.dart';

class _BrokenPhone implements AudioSourceProvider {
  var code = 'failed';
  Never _fail() => throw PlatformException(code: code, message: 'phone');
  @override
  Future<List<FoundSound>> search(
    String words, [
    SearchFilter filter = const SearchFilter(),
  ]) async => _fail();
  @override
  Future<List<VideoQuality>> qualities(FoundSound video) async => _fail();
  @override
  Future<String> download(FoundSound sound, [VideoQuality? quality]) async =>
      _fail();
  @override
  Future<void> cancel(FoundSound sound, [VideoQuality? quality]) async {}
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
  var joined = <String>[];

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
        join: (picture, sound, out) async {
          joined = [picture, ?sound];
          return out;
        },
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

  test('filters are those of YouTube, in its own code', () async {
    // Taken from the addresses of YouTube's own page.
    expect(const SearchFilter().code, isNull);
    expect(const SearchFilter(lines: FoundLines.fourK).code, 'EgQQAXAB');
    expect(const SearchFilter(lines: FoundLines.hd).code, 'EgQQASAB');
    expect(const SearchFilter(reusable: true).code, 'EgQQATAB');
    expect(const SearchFilter(length: FoundLength.long).code, 'EgQQARgC');
    script = 'true';
    await youtube.search(
      'a & b',
      const SearchFilter(lines: FoundLines.fourK, reusable: true),
    );
    final address = Uri.parse(asked.single.last);
    expect(address.path, '/results');
    expect(address.queryParameters, {
      'search_query': 'a & b',
      'sp': 'EgYQATABcAE=',
    });
  });

  Map<String, Object?> format(
    String id,
    String codec, {
    int? lines,
    int fps = 30,
    String range = 'SDR',
    int language = -1,
    String protocol = 'https',
    String? sound,
  }) => {
    'format_id': id,
    'protocol': protocol,
    'vcodec': lines == null ? 'none' : codec,
    'acodec': lines == null ? codec : sound ?? 'none',
    'filesize': 100,
    'language_preference': language,
    if (lines == null)
      'abr': 128
    else ...{
      'format_note': '${lines}p',
      'fps': fps,
      'dynamic_range': range,
    },
  };

  test('the sizes of a video that fit into one file', () {
    List<(String, String, String?)> read(List<Object> formats) => [
      for (final q in VideoQuality.read(jsonEncode(formats)))
        (q.label, q.picture, q.sound),
    ];
    final aac = format('140', 'mp4a.40.2');
    final opus = format('251', 'opus');
    expect(
      read([
        aac,
        format('140-dub', 'mp4a.40.2', language: -5),
        format('140-drc', 'mp4a.40.2', language: 9),
        opus,
        format('18', 'avc1.42', lines: 360, sound: 'mp4a.40.2'),
        format('134', 'avc1.4D', lines: 360),
        format('243', 'vp9', lines: 360),
        format('136', 'avc1.4D', lines: 720),
        format('302', 'vp9', lines: 720, fps: 60),
        format('315', 'vp9', lines: 2160, fps: 60),
        format('337', 'vp9.2', lines: 2160, fps: 60, range: 'HDR10'),
        format('401', 'av01.0', lines: 1440),
        format('600', 'vp9', lines: 4320, protocol: 'm3u8_native'),
      ]),
      [
        ('2160p60', '315', '251'),
        ('720p60', '302', '251'),
        ('360p', '134', '140'),
      ],
    );
    // Without a sound for its kind of file it would be silent by mistake.
    expect(read([aac, format('315', 'vp9', lines: 2160)]), isEmpty);
    expect(read([format('137', 'avc1.64', lines: 1080)]), [
      ('1080p', '137', null),
    ]);
    final all = VideoQuality.read(
      jsonEncode([
        aac,
        for (final n in [144, 360, 720, 1080])
          format('$n', 'avc1.64', lines: n),
      ]),
    );
    expect(VideoQuality.quick(all)!.lines, 360);
    expect(VideoQuality.fitting(all, 720)!.lines, 720);
    expect(VideoQuality.fitting(all, 2000)!.lines, 1080);
    expect(VideoQuality.quick(const []), isNull);
  });

  test('the computer sends picture and sound of a video', () async {
    script =
        "echo '${jsonEncode([format('140', 'mp4a.40.2'), format('137', 'avc1.64', lines: 1080)])}'";
    final quality = (await youtube.qualities(sound)).single;
    expect(quality.bytes, 200);
    script = r'head -c 100 /dev/zero > "$1"';
    final parts = <(String, double)>[];
    final listening = youtube.progress.listen(parts.add);
    final path = await youtube.download(sound, quality);
    await pumpEventQueue();
    await listening.cancel();
    expect(path, endsWith('/phone/abcdefghijk-v1080.webm'));
    expect(joined, [
      endsWith('/abcdefghijk-v1080.137.webm'),
      endsWith('/abcdefghijk-v1080.140.webm'),
    ]);
    expect(parts.map((p) => p.$1).toSet(), {'abcdefghijk-v1080'});
    expect(parts.last.$2, 1);
    expect(asked.map((a) => a[1]).skip(1), ['137', '140']);
    expect(Directory('${folder.path}/phone').listSync(), isEmpty);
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
