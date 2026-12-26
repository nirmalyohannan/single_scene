import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:scene_core/scene_core.dart';

/// What the AI can do with a file.
enum AttachmentKind {
  photo('photo'),
  video('video'),
  sound('sound'),
  text('text'),
  pdf('PDF'),

  /// Word, Excel, PowerPoint and the like, which are read as text.
  document('document'),

  /// Only its name and size can be told.
  other('a kind that the app cannot read');

  const AttachmentKind(this.label);
  final String label;
}

/// A file that the user added to a chat. It stays on the phone; the AI looks
/// at it through tools.
class Attachment {
  const Attachment({
    required this.id,
    required this.name,
    required this.path,
    required this.kind,
    required this.size,
    this.media,
  });

  final String id;
  final String name;
  final String path;
  final AttachmentKind kind;

  /// In bytes.
  final int size;

  /// Set for photos, videos and sounds.
  final MediaItem? media;

  /// For the AI. The name is quoted, because anyone could have chosen it.
  String get facts => [
    '$id ${jsonEncode(name)} (${kind.label}',
    if (media case MediaItem(:final duration) when duration > 0)
      ', ${(duration / ticksPerSecond).toStringAsFixed(1)} s',
    if (kind == AttachmentKind.other) ', $size bytes',
    ')',
  ].join();

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'path': path,
    'kind': kind.name,
    'size': size,
    if (media != null) 'media': media!.toJson(),
  };

  factory Attachment.fromJson(Map<String, Object?> j) => Attachment(
    id: j['id'] as String,
    name: j['name'] as String,
    path: j['path'] as String,
    kind: AttachmentKind.values.byName(j['kind'] as String),
    size: j['size'] as int,
    media: switch (j['media']) {
      final Map m => MediaItem.fromJson(m.cast()),
      _ => null,
    },
  );

  /// From before other files than photos and videos could be added.
  factory Attachment.ofMedia(MediaItem media) => Attachment(
    id: media.id,
    name: media.name,
    path: media.path,
    kind: kindOf(media.kind),
    size: 0,
    media: media,
  );

  static AttachmentKind kindOf(MediaKind kind) => switch (kind) {
    MediaKind.image => AttachmentKind.photo,
    MediaKind.video => AttachmentKind.video,
    MediaKind.audio => AttachmentKind.sound,
    _ => AttachmentKind.other, // Never a file.
  };

  /// What a file is that is no photo, video or sound, by its first bytes.
  static Future<AttachmentKind> kindOfFile(File file) async {
    final start = await _read(file, 64 * 1024);
    bool begins(String s) =>
        start.length >= s.length &&
        latin1.decode(start.sublist(0, s.length)) == s;
    if (begins('%PDF')) return AttachmentKind.pdf;
    if (begins('PK\x03\x04')) return AttachmentKind.document;
    return textOf(start) == null ? AttachmentKind.other : AttachmentKind.text;
  }

  /// The words of a text file. Very long ones are cut.
  Future<String> readText() async =>
      textOf(await _read(File(path), 8 * 1024 * 1024)) ?? '';

  static Future<Uint8List> _read(File file, int most) async {
    final bytes = BytesBuilder(copy: false);
    await file.openRead(0, most).forEach(bytes.add);
    return bytes.takeBytes();
  }

  /// Null if [bytes] are no text. The last character may be cut.
  static String? textOf(Uint8List bytes) {
    if (bytes.length >= 2) {
      final big = bytes[0] == 0xfe && bytes[1] == 0xff;
      if (big || (bytes[0] == 0xff && bytes[1] == 0xfe)) {
        final data = ByteData.sublistView(bytes);
        return String.fromCharCodes([
          for (var i = 2; i + 1 < bytes.length; i += 2)
            data.getUint16(i, big ? Endian.big : Endian.little),
        ]);
      }
    }
    if (bytes.any((b) => b < 9 || (b > 13 && b < 32 && b != 27))) return null;
    for (var cut = 0; cut < 4 && cut <= bytes.length; cut++) {
      try {
        return utf8.decode(Uint8List.sublistView(bytes, 0, bytes.length - cut));
      } on FormatException {
        continue;
      }
    }
    return latin1.decode(bytes); // Common in older files.
  }
}
