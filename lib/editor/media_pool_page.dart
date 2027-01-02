import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../data/space.dart';
import '../engine/media_engine.dart';
import '../theme.dart';
import '../widgets/choice_row.dart';
import '../widgets/notice.dart';
import '../widgets/scene_icons.dart';
import 'editor_controller.dart';
import 'film_player.dart';
import 'media_pool.dart';

/// All files of the project: where they are used and how large they are. They
/// can be put on the open timeline again.
class MediaPoolPage extends StatefulWidget {
  const MediaPoolPage({super.key, required this.controller});
  final EditorController controller;

  @override
  State<MediaPoolPage> createState() => _MediaPoolPageState();
}

class _MediaPoolPageState extends State<MediaPoolPage> {
  var _filter = PoolFilter.all;
  var _order = PoolOrder.newest;
  var _words = '';

  /// The ids of the chosen files, in the order of choosing.
  final _chosen = <String>{};

  EditorController get _c => widget.controller;
  List<MediaItem>? _measured;
  List<Timeline>? _timelines;
  List<PoolItem> _items = const [];

  List<PoolItem> get _all {
    final project = _c.project;
    // Reads every file's size, so only after a change.
    if (_measured != project.media || _timelines != project.timelines) {
      _measured = project.media;
      _timelines = project.timelines;
      _items = poolOf(project);
      _chosen.retainAll([for (final i in _items) i.media.id]);
    }
    return _items;
  }

  void _toggle(PoolItem item) => setState(() {
    if (!_chosen.remove(item.media.id)) _chosen.add(item.media.id);
  });

  List<MediaItem> get _chosenMedia => [
    for (final id in _chosen) _c.project.mediaById(id),
  ];

  void _add({required bool onTop}) {
    if (addFromPool(context, _c, _chosenMedia, onTop: onTop)) {
      Navigator.pop(context);
    }
  }

  Future<void> _open(PoolItem item) async {
    final leave = await Navigator.push(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => PoolItemPage(controller: _c, id: item.media.id),
      ),
    );
    if (leave == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _c,
    builder: (context, _) {
      final all = _all;
      final shown = chosenFrom(
        all,
        filter: _filter,
        order: _order,
        words: _words,
      );
      final choosing = _chosen.isNotEmpty;
      return PopScope(
        // Back first ends the choice.
        canPop: !choosing,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) setState(_chosen.clear);
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(choosing ? '${_chosen.length} selected' : 'Media pool'),
            actions: [
              if (!choosing)
                PopupMenuButton<PoolOrder>(
                  tooltip: 'Sort',
                  icon: const Icon(SceneIcons.sort),
                  initialValue: _order,
                  onSelected: (o) => setState(() => _order = o),
                  itemBuilder: (_) => [
                    for (final o in PoolOrder.values)
                      PopupMenuItem(value: o, child: Text(o.label)),
                  ],
                ),
            ],
          ),
          body: all.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'Every file that you add to this project appears here, '
                      'and stays here when you take it off a timeline.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _summary(context, all),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: TextField(
                        decoration: const InputDecoration(
                          hintText: 'Search by name',
                          prefixIcon: Icon(SceneIcons.search),
                          isDense: true,
                        ),
                        onChanged: (v) => setState(() => _words = v),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: ChoiceRow([
                        for (final f in PoolFilter.values)
                          ChoiceChip(
                            showCheckmark: false,
                            label: Text(
                              '${f.label} ${all.where(f.accepts).length}',
                            ),
                            selected: _filter == f,
                            onSelected: (_) => setState(() => _filter = f),
                          ),
                      ]),
                    ),
                    const SizedBox(height: 4),
                    Expanded(child: _grid(shown, choosing)),
                  ],
                ),
          bottomNavigationBar: choosing ? _bar(context) : null,
        ),
      );
    },
  );

  Widget _summary(BuildContext context, List<PoolItem> all) {
    int size(Iterable<PoolItem> of) => of.fold(0, (n, i) => n + (i.bytes ?? 0));
    final unused = all.where((i) => i.isUnused);
    final missing = all.where((i) => i.isMissing).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Text(
        [
          '${all.length} ${all.length == 1 ? 'file' : 'files'}, '
              '${sizeInWords(size(all))}',
          if (unused.isNotEmpty)
            '${unused.length} unused, ${sizeInWords(size(unused))}',
          if (missing > 0) '$missing missing',
        ].join('  ·  '),
        style: const TextStyle(color: SceneColors.muted),
      ),
    );
  }

  Widget _grid(List<PoolItem> shown, bool choosing) => shown.isEmpty
      ? const Center(child: Text('Nothing found'))
      : GridView.builder(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 140,
            mainAxisExtent:
                116 + MediaQuery.textScalerOf(context).scale(12) * 3,
            mainAxisSpacing: 10,
            crossAxisSpacing: 8,
          ),
          itemCount: shown.length,
          itemBuilder: (_, i) {
            final item = shown[i];
            return _Card(
              key: ValueKey(item.media.id),
              controller: _c,
              item: item,
              chosen: _chosen.contains(item.media.id),
              onTap: () => choosing ? _toggle(item) : unawaited(_open(item)),
              onLongPress: () => _toggle(item),
            );
          },
        );

  Widget _bar(BuildContext context) {
    final media = _chosenMedia;
    final pictures = media.any((m) => m.kind != MediaKind.audio);
    final items = _all.where((i) => _chosen.contains(i.media.id)).toList();
    final usable = !items.any((i) => i.isMissing);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Row(
          spacing: 8,
          children: [
            if (items.every((i) => i.isUnused))
              IconButton(
                tooltip: 'Remove from the pool',
                onPressed: () => unawaited(removeFromPool(context, _c, items)),
                icon: const Icon(SceneIcons.delete),
              ),
            if (pictures)
              Expanded(
                child: OutlinedButton(
                  onPressed: usable ? () => _add(onTop: true) : null,
                  child: const Text('Add on top'),
                ),
              ),
            Expanded(
              child: FilledButton(
                onPressed: usable ? () => _add(onTop: false) : null,
                child: Text(
                  pictures ? 'Add at the end' : 'Add at the playhead',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Puts files on the open timeline and says so.
bool addFromPool(
  BuildContext context,
  EditorController c,
  List<MediaItem> media, {
  required bool onTop,
}) {
  if (!c.addFromPool(media, onTop: onTop)) return false;
  showNotice(
    context,
    '${media.length == 1 ? 'Added' : 'Added ${media.length} files'} to '
    '${c.timeline.name}',
    NoticeKind.success,
  );
  return true;
}

/// Asks, then takes unused files out of the project.
Future<bool> removeFromPool(
  BuildContext context,
  EditorController c,
  List<PoolItem> items,
) async {
  final size = sizeInWords(items.fold(0, (n, i) => n + (i.bytes ?? 0)));
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        items.length == 1
            ? 'Remove "${items.single.media.name}"?'
            : 'Remove ${items.length} files?',
      ),
      content: Text(
        items.length == 1
            ? 'No timeline uses it. Undo can bring it back. Its $size are freed '
                  'later, once Undo does not need it any more. Your gallery is '
                  'not changed.'
            : 'No timeline uses them. Undo can bring them back. Their $size are '
                  'freed later, once Undo does not need them any more. Your '
                  'gallery is not changed.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  return sure == true &&
      await c.removeFromPool([for (final i in items) i.media]);
}

class _Card extends StatelessWidget {
  const _Card({
    super.key,
    required this.controller,
    required this.item,
    required this.chosen,
    required this.onTap,
    required this.onLongPress,
  });
  final EditorController controller;
  final PoolItem item;
  final bool chosen;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final m = item.media;
    final use = item.isMissing
        ? 'Missing'
        : item.isUnused
        ? 'Unused'
        : 'Used ${item.clips}×';
    return Semantics(
      button: true,
      selected: chosen,
      label: '${m.name}, $use',
      excludeSemantics: true,
      onTap: onTap,
      onLongPress: onLongPress,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 108,
              width: double.infinity,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    PoolPicture(controller: controller, item: item),
                    if (chosen)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black38,
                          border: Border.all(color: Colors.white, width: 3),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(SceneIcons.checkCircle),
                      ),
                    if (m.duration > 0)
                      Positioned(
                        right: 4,
                        bottom: 4,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            child: Text(
                              timeInWords(m.duration),
                              style: const TextStyle(fontSize: 10),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              m.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, height: 1.3),
            ),
            Text(
              use,
              style: TextStyle(
                fontSize: 11,
                height: 1.3,
                color: item.isMissing
                    ? NoticeKind.warning.color
                    : SceneColors.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A frame of a video, a photo, or how loud a sound is.
class PoolPicture extends StatelessWidget {
  const PoolPicture({
    super.key,
    required this.controller,
    required this.item,
    this.fit = BoxFit.cover,
  });
  final EditorController controller;
  final PoolItem item;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final sound = item.media.kind == MediaKind.audio;
    final icon = Center(
      child: Icon(
        item.isMissing
            ? SceneIcons.warning
            : sound
            ? SceneIcons.sounds
            : SceneIcons.gallery,
        color: SceneColors.muted,
      ),
    );
    return ColoredBox(
      color: sound ? SceneColors.sound : SceneColors.box,
      child: item.isMissing
          ? icon
          : item.media.kind == MediaKind.image
          ? Image.file(
              File(item.media.path),
              fit: fit,
              cacheHeight: fit == BoxFit.cover ? 420 : 900,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => icon,
            )
          : FutureBuilder(
              future: sound
                  ? controller.peaksOf(item.media.path)
                  : controller.poolPicture(item.media),
              builder: (_, found) => switch (found.data) {
                null => icon,
                final data when sound => CustomPaint(painter: _Sound(data)),
                final data => Image.memory(
                  data,
                  fit: fit,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => icon,
                ),
              },
            ),
    );
  }
}

class _Sound extends CustomPainter {
  _Sound(this.peaks);
  final Uint8List peaks;

  @override
  void paint(Canvas canvas, Size size) {
    const step = 4.0;
    final paint = Paint()
      ..color = Colors.white70
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final bars = max(1, size.width ~/ step);
    for (var i = 0; i < bars; i++) {
      final from = peaks.length * i ~/ bars;
      final to = max(from + 1, peaks.length * (i + 1) ~/ bars);
      var loud = 0;
      for (var k = from; k < to && k < peaks.length; k++) {
        loud = max(loud, peaks[k]);
      }
      final half = max(1.0, loud / 255 * size.height * 0.4);
      final x = (i + 0.5) * step;
      canvas.drawLine(
        Offset(x, size.height / 2 - half),
        Offset(x, size.height / 2 + half),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Sound old) => old.peaks != peaks;
}

/// What is known about one file. Closes with true if the timeline should be
/// shown.
class PoolItemPage extends StatefulWidget {
  const PoolItemPage({super.key, required this.controller, required this.id});
  final EditorController controller;
  final String id;

  @override
  State<PoolItemPage> createState() => _PoolItemPageState();
}

class _PoolItemPageState extends State<PoolItemPage> {
  EditorController get _c => widget.controller;
  late final Future<FileFacts?> _facts = _c.fileFactsOf(
    _c.project.mediaById(widget.id),
  );

  void _play(MediaItem m) {
    unawaited(_c.pausePreview());
    unawaited(
      Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => FilmPlayer(
            title: m.name,
            address: Uri.file(m.path),
            hdr: m.isHdr,
            sound: m.kind == MediaKind.audio,
          ),
        ),
      ),
    );
  }

  void _add(MediaItem m, {required bool onTop}) {
    if (addFromPool(context, _c, [m], onTop: onTop)) {
      Navigator.pop(context, true);
    }
  }

  void _goTo(MediaUse use) {
    _c.openTimeline(use.timeline.id);
    _c.seek(use.first.start);
    _c.select(use.first.id);
    Navigator.pop(context, true);
  }

  Future<void> _remove(PoolItem item) async {
    if (await removeFromPool(context, _c, [item]) && mounted) {
      Navigator.pop(context);
    }
  }

  List<(String, String)> _lines(PoolItem item, FileFacts? facts) {
    final m = item.media;
    String rate(double v) =>
        v.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '');
    return [
      (
        'Kind',
        switch (m.kind) {
          MediaKind.video => m.isHdr ? 'HDR video' : 'Video',
          MediaKind.image => 'Photo',
          _ => 'Sound',
        },
      ),
      if (m.width > 0) ('Resolution', '${m.width} × ${m.height}'),
      if (m.duration > 0) ('Length', timeInWords(m.duration)),
      if (facts?.framesPerSecond case final v?)
        ('Frame rate', '${rate(v)} frames per second'),
      if (facts?.picture case final v?) ('Picture format', v),
      if (m.log case final log?) ('Recorded in', log.name),
      if (facts?.sound case final v?)
        (
          'Sound',
          [
            v,
            if (facts?.sampleRate case final r?) '${rate(r / 1000)} kHz',
            switch (facts?.channels) {
              null => null,
              1 => 'mono',
              2 => 'stereo',
              final n => '$n channels',
            },
          ].nonNulls.join(', '),
        )
      else if (m.kind == MediaKind.video && !m.hasAudio)
        ('Sound', 'None'),
      (
        'File size',
        item.bytes == null ? 'The file is missing' : sizeInWords(item.bytes!),
      ),
      if (item.added case final at?)
        ('Added', MaterialLocalizations.of(context).formatMediumDate(at)),
      if (m.sourceAuthor case final v?) ('Made by', v),
      if (m.sourceUrl case final v?) ('Source', v),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _c,
    builder: (context, _) {
      final item = poolOf(_c.project)
          .where((i) => i.media.id == widget.id)
          .firstOrNull;
      if (item == null) return const Scaffold(); // Just removed.
      final m = item.media;
      final sound = m.kind == MediaKind.audio;
      final titles = Theme.of(context).textTheme.titleSmall;
      return Scaffold(
        appBar: AppBar(title: Text(m.name, overflow: TextOverflow.ellipsis)),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            SizedBox(
              height: sound ? 120 : 260,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  PoolPicture(controller: _c, item: item, fit: BoxFit.contain),
                  if (m.kind != MediaKind.image && !item.isMissing)
                    Center(
                      child: IconButton.filled(
                        tooltip: 'Play',
                        style: onWhiteButton,
                        iconSize: 32,
                        onPressed: () => _play(m),
                        icon: const Icon(SceneIcons.play),
                      ),
                    ),
                ],
              ),
            ),
            FutureBuilder(
              future: _facts,
              builder: (_, found) => Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    for (final (name, value) in _lines(item, found.data))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 120,
                              child: Text(
                                name,
                                style: const TextStyle(
                                  color: SceneColors.muted,
                                ),
                              ),
                            ),
                            Expanded(child: SelectableText(value)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                item.isUnused ? 'Not used in any timeline' : 'Used in',
                style: titles,
              ),
            ),
            for (final use in item.uses)
              ListTile(
                leading: const Icon(SceneIcons.timeline),
                title: Text(use.timeline.name),
                subtitle: Text(
                  '${use.clips} ${use.clips == 1 ? 'clip' : 'clips'}, '
                  'first at ${timeInWords(use.first.start)}',
                ),
                onTap: () => _goTo(use),
              ),
            if (item.isUnused)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => unawaited(_remove(item)),
                  icon: const Icon(SceneIcons.delete),
                  label: const Text('Remove from the pool'),
                ),
              ),
          ],
        ),
        bottomNavigationBar: item.isMissing
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Row(
                    spacing: 8,
                    children: [
                      if (!sound)
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => _add(m, onTop: true),
                            child: const Text('Add on top'),
                          ),
                        ),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => _add(m, onTop: false),
                          child: Text(
                            sound ? 'Add at the playhead' : 'Add at the end',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      );
    },
  );
}
