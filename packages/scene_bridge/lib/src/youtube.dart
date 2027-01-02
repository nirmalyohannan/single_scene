import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// Reads YouTube for the phone when the phone cannot do it itself.
///
/// It keeps its own copy of yt-dlp in [folder], so a copy that the user has is
/// neither changed nor relied on: YouTube works only with a recent one.
class YouTubeOnComputer {
  YouTubeOnComputer(this.folder, {this.run = Process.start, this.fetchTool});

  static const _release =
      'https://github.com/yt-dlp/yt-dlp/releases/latest/download';
  static const _keepToolFor = Duration(days: 3);

  final Directory folder;

  /// Replaced in tests.
  final Future<Process> Function(String program, List<String> args) run;
  final Future<void> Function(File tool)? fetchTool;

  Future<File>? _tool;

  static final _id = RegExp(r'^[\w-]{11}$');
  static final _link = RegExp(
    r'(?:youtube\.com/(?:watch\?\S*?v=|shorts/|live/|embed/)|youtu\.be/)([\w-]{11})',
  );

  /// What yt-dlp says about each result, one JSON object per line.
  /// [words] can also be a link to one video. [filter] is the `sp` of
  /// YouTube's own search page.
  Future<String> search(String words, [String? filter]) async {
    final linked = _link.firstMatch(words)?[1];
    final process = await _start([
      '--dump-json',
      '--flat-playlist',
      '--no-playlist',
      '--playlist-items',
      '1:20',
      '--',
      if (linked != null)
        'https://www.youtube.com/watch?v=$linked'
      else if (filter == null)
        'ytsearch20:$words'
      else
        '${Uri.https('www.youtube.com', '/results', {'search_query': words, 'sp': filter})}',
    ]);
    final errors = process.stderr.transform(utf8.decoder).join();
    final found = await process.stdout.transform(utf8.decoder).join();
    if (await process.exitCode != 0 && found.isEmpty) {
      throw YouTubeProblem(_reason(await errors));
    }
    return found;
  }

  /// The formats of a video as JSON, with what is needed to choose one.
  Future<String> formats(String id) async {
    if (!_id.hasMatch(id)) throw YouTubeProblem('This is not a YouTube video');
    final process = await _start([
      '--no-playlist',
      '--print',
      formatFields,
      '--',
      'https://www.youtube.com/watch?v=$id',
    ]);
    final errors = process.stderr.transform(utf8.decoder).join();
    final found = await process.stdout.transform(utf8.decoder).join();
    if (await process.exitCode != 0) {
      throw YouTubeProblem(_reason(await errors));
    }
    return found;
  }

  /// Also in YouTubeAudio.kt.
  static const formatFields =
      '%(formats.:.{format_id,width,height,fps,vcodec,acodec,protocol,'
      'dynamic_range,filesize,filesize_approx,format_note,abr,audio_channels,'
      'language_preference})j';
  static const _bestSound =
      'bestaudio[audio_channels<=?2][protocol^=http]/bestaudio';

  /// Puts the best sound, or the given [format], as YouTube has it, into a new
  /// folder in [folder]. The caller deletes that folder.
  Future<File> download(String id, [String format = _bestSound]) async {
    if (format != _bestSound && !RegExp(r'^[\w-]{1,20}$').hasMatch(format)) {
      throw YouTubeProblem('This is not a format');
    }
    if (!_id.hasMatch(id)) throw YouTubeProblem('This is not a YouTube video');
    folder.createSync(recursive: true);
    final target = await folder.createTemp('sound');
    try {
      final process = await _start([
        '-f',
        format,
        '--no-playlist',
        '--fixup',
        'never',
        '--no-mtime',
        '-o',
        '${target.path}/$id.%(ext)s',
        '--',
        'https://www.youtube.com/watch?v=$id',
      ]);
      final errors = process.stderr.transform(utf8.decoder).join();
      await process.stdout.drain<void>();
      if (await process.exitCode != 0) {
        throw YouTubeProblem(_reason(await errors));
      }
      return target.listSync().whereType<File>().single;
    } catch (_) {
      target.deleteSync(recursive: true);
      rethrow;
    }
  }

  /// Deletes sounds left when the bridge was ended while sending them. Only
  /// for the start, when none is on its way.
  void tidy() {
    if (!folder.existsSync()) return;
    for (final item in folder.listSync().whereType<Directory>()) {
      if (item.uri.pathSegments.reversed.skip(1).first.startsWith('sound')) {
        item.deleteSync(recursive: true);
      }
    }
  }

  Future<Process> _start(List<String> args) async {
    final File tool;
    try {
      tool = await (_tool ??= _prepare());
    } catch (_) {
      _tool = null;
      throw YouTubeProblem('The computer could not download yt-dlp');
    }
    return run(tool.path, args);
  }

  Future<File> _prepare() async {
    folder.createSync(recursive: true);
    final tool = File('${folder.path}/yt-dlp');
    final age = tool.existsSync()
        ? DateTime.now().difference(tool.lastModifiedSync())
        : null;
    if (age != null && age < _keepToolFor) return tool;
    try {
      await (fetchTool ?? _fetch)(tool);
    } catch (_) {
      // An older one is better than none.
      if (age == null) rethrow;
    }
    return tool;
  }

  static Future<void> _fetch(File tool) async {
    const name = 'yt-dlp_macos';
    final http = HttpClient();
    try {
      Future<HttpClientResponse> get(String file) async {
        final response = await (await http.getUrl(Uri.parse('$_release/$file')))
            .close();
        if (response.statusCode != 200) {
          throw HttpException('Status ${response.statusCode}');
        }
        return response;
      }

      final sums = await (await get('SHA2-256SUMS'))
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .toList();
      final wanted = sums
          .firstWhere((line) => line.endsWith(' $name'))
          .split(' ')
          .first;
      final part = File('${tool.path}.part');
      await (await get(name)).pipe(part.openWrite());
      if ('${await sha256.bind(part.openRead()).first}' != wanted) {
        part.deleteSync();
        throw const FormatException('The download of yt-dlp is damaged');
      }
      await Process.run('chmod', ['755', part.path]);
      part.renameSync(tool.path);
    } finally {
      http.close(force: true);
    }
  }

  static String _reason(String errors) => errors
      .split('\n')
      .firstWhere((l) => l.startsWith('ERROR:'), orElse: () => 'YouTube failed')
      .replaceFirst('ERROR:', '')
      .trim();
}

/// Its text is meant for the user.
class YouTubeProblem implements Exception {
  YouTubeProblem(this.message);
  final String message;
  @override
  String toString() => message;
}
