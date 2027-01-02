import 'dart:convert';
import 'dart:typed_data';

enum FoundLines {
  any('Any'),
  hd('HD, 720p and up'),
  fourK('4K');

  const FoundLines(this.label);
  final String label;
}

enum FoundLength {
  any('Any'),
  short('Under 4 min'),
  medium('4 to 20 min'),
  long('Over 20 min');

  const FoundLength(this.label);
  final String label;
}

/// What a search leaves out. YouTube itself does that, so there are as many
/// results as without it.
class SearchFilter {
  const SearchFilter({
    this.lines = FoundLines.any,
    this.length = FoundLength.any,
    this.reusable = false,
  });

  /// How detailed the picture is at least.
  final FoundLines lines;
  final FoundLength length;

  /// Only what its makers let others use (Creative Commons).
  final bool reusable;

  bool get isNone =>
      lines == FoundLines.any && length == FoundLength.any && !reusable;

  SearchFilter copyWith({
    FoundLines? lines,
    FoundLength? length,
    bool? reusable,
  }) => SearchFilter(
    lines: lines ?? this.lines,
    length: length ?? this.length,
    reusable: reusable ?? this.reusable,
  );

  /// What YouTube's own page has in its address (`sp`) after choosing these
  /// filters, or null for none: a small Protocol Buffers message.
  String? get code {
    if (isNone) return null;
    final chosen = [
      0x10, 1, // Videos, not channels or playlists.
      if (length != FoundLength.any) ...[
        0x18,
        switch (length) {
          FoundLength.short => 1,
          FoundLength.long => 2,
          _ => 3,
        },
      ],
      if (lines == FoundLines.hd) ...[0x20, 1],
      if (reusable) ...[0x30, 1],
      if (lines == FoundLines.fourK) ...[0x70, 1],
    ];
    return base64.encode(Uint8List.fromList([0x12, chosen.length, ...chosen]));
  }
}

/// One size in which a video can be fetched.
class VideoQuality {
  const VideoQuality({
    required this.lines,
    required this.rate,
    required this.bytes,
    required this.picture,
    this.sound,
  });

  /// As in "1080p": the shorter side of the picture.
  final int lines;

  /// Frames per second.
  final int rate;

  /// Of picture and sound together, or 0 if unknown.
  final int bytes;

  /// The source's names for the two files it consists of. Without [sound] the
  /// picture has it, or the video is silent.
  final String picture;
  final String? sound;

  String get label => '${lines}p${rate > 30 ? rate : ''}';

  /// The qualities in what yt-dlp says about the formats of a video, the best
  /// first. Leaves out what the phone could not put into one file without
  /// encoding it again, and HDR, which has the same sizes without it.
  static List<VideoQuality> read(String json) {
    final all = [
      for (final f in jsonDecode(json) as List)
        if (f case {'format_id': String _, 'protocol': 'https' || 'http'})
          f.cast<String, Object?>(),
    ];
    String codec(Map<String, Object?> f, String key) =>
        f[key] as String? ?? 'none';
    num number(Map<String, Object?> f, String key) => f[key] as num? ?? 0;
    int size(Map<String, Object?>? f) => f == null
        ? 0
        : (f['filesize'] as num? ?? f['filesize_approx'] as num? ?? 0).toInt();

    /// The best sound that fits into the same file. The language it was made in
    /// comes before translations.
    Map<String, Object?>? soundFor(String start) {
      final fitting = [
        for (final f in all)
          if (codec(f, 'vcodec') == 'none' &&
              codec(f, 'acodec').startsWith(start) &&
              number(f, 'audio_channels') <= 2 &&
              !(f['format_id'] as String).contains('drc'))
            f,
      ];
      if (fitting.isEmpty) return null;
      return fitting.reduce((a, b) {
        final language =
            number(a, 'language_preference') - number(b, 'language_preference');
        if (language != 0) return language > 0 ? a : b;
        return number(a, 'abr') >= number(b, 'abr') ? a : b;
      });
    }

    final silent = !all.any((f) => codec(f, 'acodec') != 'none');
    final best = <int, (int, VideoQuality)>{};
    for (final f in all) {
      final picture = codec(f, 'vcodec');
      final range = f['dynamic_range'];
      if (picture == 'none' || range != null && range != 'SDR') continue;
      final whole = codec(f, 'acodec') != 'none';
      final h264 = picture.startsWith('avc1');
      if (!h264 && (!picture.startsWith('vp') || whole)) continue;
      final sound = whole ? null : soundFor(h264 ? 'mp4a' : 'opus');
      if (sound == null && !whole && !silent) continue;
      final note = RegExp(r'^(\d+)p').firstMatch('${f['format_note']}')?[1];
      final width = number(f, 'width').toInt();
      final height = number(f, 'height').toInt();
      final lines = note == null
          ? (width < height ? width : height)
          : int.parse(note);
      if (lines <= 0) continue;
      final rate = number(f, 'fps').round();
      // More frames first, then what every phone plays best.
      final rank = rate * 4 + (h264 ? 2 : 0) + (whole ? 0 : 1);
      if ((best[lines]?.$1 ?? -1) >= rank) continue;
      best[lines] = (
        rank,
        VideoQuality(
          lines: lines,
          rate: rate,
          bytes: size(f) + size(sound),
          picture: f['format_id']! as String,
          sound: sound?['format_id'] as String?,
        ),
      );
    }
    return [for (final (_, q) in best.values) q]
      ..sort((a, b) => b.lines.compareTo(a.lines));
  }

  /// The one to look at while choosing a part, which comes quickly.
  static VideoQuality? quick(List<VideoQuality> all) =>
      all.where((q) => q.lines >= 360).lastOrNull ?? all.firstOrNull;

  /// The smallest that has at least [lines], or the best.
  static VideoQuality? fitting(List<VideoQuality> all, int lines) =>
      all.where((q) => q.lines >= lines).lastOrNull ?? all.firstOrNull;
}
