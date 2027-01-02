import 'dart:io';

import 'package:scene_core/scene_core.dart';

/// Where a file of the project is used: how many clips of [timeline] show it,
/// and the first one.
typedef MediaUse = ({Timeline timeline, int clips, Clip first});

/// A file of the project, with what is worth knowing about it.
class PoolItem {
  const PoolItem(this.media, this.uses, {this.bytes, this.added});
  final MediaItem media;
  final List<MediaUse> uses;

  /// Null if the file is missing.
  final int? bytes;
  final DateTime? added;

  int get clips => uses.fold(0, (sum, u) => sum + u.clips);
  bool get isUnused => uses.isEmpty;
  bool get isMissing => bytes == null;
}

enum PoolFilter {
  all('All'),
  videos('Videos'),
  photos('Photos'),
  sounds('Sounds'),
  unused('Unused');

  const PoolFilter(this.label);
  final String label;

  bool accepts(PoolItem item) => switch (this) {
    all => true,
    videos => item.media.kind == MediaKind.video,
    photos => item.media.kind == MediaKind.image,
    sounds => item.media.kind == MediaKind.audio,
    unused => item.isUnused,
  };
}

enum PoolOrder {
  newest('Newest first'),
  name('Name'),
  size('Largest first'),
  used('Most used first');

  const PoolOrder(this.label);
  final String label;
}

/// All files of [project], the last added first.
List<PoolItem> poolOf(Project project) {
  final uses = <String, List<MediaUse>>{};
  for (final t in project.timelines) {
    final clips = <String, List<Clip>>{};
    for (final track in t.tracks) {
      for (final clip in track.clips) {
        (clips[clip.mediaId] ??= []).add(clip);
      }
    }
    for (final MapEntry(key: id, value: all) in clips.entries) {
      (uses[id] ??= []).add((
        timeline: t,
        clips: all.length,
        first: all.reduce((a, b) => b.start < a.start ? b : a),
      ));
    }
  }
  return [
    for (final m in project.media.reversed)
      if (m.kind.isFile) _item(m, uses[m.id] ?? const []),
  ];
}

PoolItem _item(MediaItem m, List<MediaUse> uses) {
  final file = FileStat.statSync(m.path);
  return file.type == FileSystemEntityType.notFound
      ? PoolItem(m, uses)
      : PoolItem(m, uses, bytes: file.size, added: file.modified);
}

/// The files of [all] to show.
List<PoolItem> chosenFrom(
  List<PoolItem> all, {
  PoolFilter filter = PoolFilter.all,
  PoolOrder order = PoolOrder.newest,
  String words = '',
}) {
  final wanted = words.toLowerCase().split(' ').where((w) => w.isNotEmpty);
  final found = [
    for (final item in all)
      if (filter.accepts(item))
        if (wanted.every(
          '${item.media.name} ${item.media.sourceAuthor ?? ''}'
              .toLowerCase()
              .contains,
        ))
          item,
  ];
  return switch (order) {
    PoolOrder.newest => found,
    PoolOrder.name =>
      found..sort(
        (a, b) =>
            a.media.name.toLowerCase().compareTo(b.media.name.toLowerCase()),
      ),
    PoolOrder.size =>
      found..sort((a, b) => (b.bytes ?? 0).compareTo(a.bytes ?? 0)),
    PoolOrder.used => found..sort((a, b) => b.clips.compareTo(a.clips)),
  };
}
