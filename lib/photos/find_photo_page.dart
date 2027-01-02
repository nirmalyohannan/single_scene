import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../editor/editor_controller.dart';
import '../theme.dart';
import '../widgets/choice_row.dart';
import '../widgets/notice.dart';
import '../widgets/scene_icons.dart';
import 'web_photos.dart';

/// Searches the web for photos. What is chosen opens in a [PhotoPage].
class FindPhotoPage extends StatefulWidget {
  const FindPhotoPage({
    super.key,
    required this.controller,
    required this.source,
  });
  final EditorController controller;

  /// Closed together with this page.
  final PhotoSource source;

  @override
  State<FindPhotoPage> createState() => _FindPhotoPageState();
}

class _FindPhotoPageState extends State<FindPhotoPage> {
  final _words = TextEditingController();
  var _filter = const PhotoFilter();

  /// The newest search. Answers to older ones are ignored.
  PhotoSearch? _search;
  var _busy = false;
  String? _problem;

  @override
  void dispose() {
    unawaited(widget.source.close());
    _words.dispose();
    super.dispose();
  }

  void _find() {
    final words = _words.text.trim();
    if (words.isEmpty) return;
    FocusScope.of(context).unfocus();
    _search = PhotoSearch(widget.source, words, _filter);
    _busy = false;
    unawaited(_more());
  }

  Future<void> _more() async {
    final search = _search!;
    if (_busy || !search.hasMore) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    String? problem;
    try {
      await search.more();
      if (search.photos.isEmpty) problem = 'Nothing found';
    } on PhotoException catch (e) {
      problem = e.message;
    }
    if (!mounted || search != _search) return;
    setState(() {
      _busy = false;
      _problem = problem;
    });
  }

  void _setFilter(PhotoFilter filter) {
    setState(() => _filter = filter);
    if (_search != null) _find();
  }

  Future<void> _open(FoundPhoto photo) async {
    FocusScope.of(context).unfocus();
    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PhotoPage(
          controller: widget.controller,
          source: widget.source,
          photo: photo,
        ),
      ),
    );
    if (added == true && mounted) Navigator.pop(context);
  }

  Widget _filters() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: ChoiceRow([
      for (final (label, tip, on, set) in [
        (
          'Free to reuse',
          'May be changed and published. Most ask you to name the maker',
          _filter.reusable,
          (bool on) => _filter.copyWith(reusable: on),
        ),
        (
          'No background',
          'Pictures to lay over your video',
          _filter.cutOut,
          (bool on) => _filter.copyWith(cutOut: on),
        ),
        (
          'Large',
          'At least ${PhotoFilter.largeSide} pixels on the long side',
          _filter.large,
          (bool on) => _filter.copyWith(large: on),
        ),
      ])
        FilterChip(
          showCheckmark: false,
          label: Text(label),
          tooltip: tip,
          selected: on,
          onSelected: (on) => _setFilter(set(on)),
        ),
      // Tapping a chosen one again takes it back.
      for (final shape in PhotoShape.values.skip(1))
        ChoiceChip(
          showCheckmark: false,
          label: Text(shape.label),
          selected: _filter.shape == shape,
          onSelected: (on) =>
              _setFilter(_filter.copyWith(shape: on ? shape : PhotoShape.any)),
        ),
    ]),
  );

  Widget _results() {
    final photos = _search?.photos ?? const <FoundPhoto>[];
    if (photos.isEmpty) {
      return Center(
        child: _busy
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  _problem ??
                      'Find photos, backgrounds and cut-out pictures. Only '
                          'publish what you have the rights to use.',
                  textAlign: TextAlign.center,
                ),
              ),
      );
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (scroll) {
        if (scroll.metrics.extentAfter < 600 && _problem == null) {
          unawaited(_more());
        }
        return false;
      },
      child: CustomScrollView(
        key: ObjectKey(_search),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 140,
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
              ),
              itemCount: photos.length,
              itemBuilder: (_, i) => _Tile(
                photo: photos[i],
                onTap: () => unawaited(_open(photos[i])),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 96,
              child: Center(
                child: _busy
                    ? const CircularProgressIndicator()
                    : _problem != null
                    ? TextButton(
                        onPressed: () => unawaited(_more()),
                        child: Text('$_problem. Try again'),
                      )
                    : _search!.hasMore
                    ? TextButton(
                        onPressed: () => unawaited(_more()),
                        child: const Text('Show more'),
                      )
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: TextField(
        controller: _words,
        autofocus: true,
        textInputAction: TextInputAction.search,
        decoration: const InputDecoration(
          hintText: 'Search the web for photos',
          border: InputBorder.none,
        ),
        onSubmitted: (_) => _find(),
      ),
      actions: [
        IconButton(
          tooltip: 'Search',
          icon: const Icon(SceneIcons.search),
          onPressed: _find,
        ),
      ],
    ),
    body: Column(
      children: [
        _filters(),
        const SizedBox(height: 4),
        Expanded(child: _results()),
      ],
    ),
  );
}

class _Tile extends StatelessWidget {
  const _Tile({required this.photo, required this.onTap});
  final FoundPhoto photo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    label: photo.title,
    button: true,
    child: GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ColoredBox(
          color: SceneColors.track,
          child: _small(photo, BoxFit.cover),
        ),
      ),
    ),
  );
}

Widget _small(FoundPhoto photo, BoxFit fit) => Image.network(
  '${photo.small}',
  headers: WebPhotos.headersFor(photo.small),
  fit: fit,
  excludeFromSemantics: true,
  errorBuilder: (_, _, _) =>
      const Center(child: Icon(SceneIcons.gallery, color: SceneColors.muted)),
);

/// Shows a found photo in full before it is added. Returns true once it is.
class PhotoPage extends StatefulWidget {
  const PhotoPage({
    super.key,
    required this.controller,
    required this.source,
    required this.photo,
  });
  final EditorController controller;
  final PhotoSource source;
  final FoundPhoto photo;

  @override
  State<PhotoPage> createState() => _PhotoPageState();
}

class _PhotoPageState extends State<PhotoPage> {
  String? _path;
  String? _problem;
  double? _part;
  var _adding = false;

  /// The size of the file, which can differ from what the search says.
  (int, int)? _size;

  FoundPhoto get _photo => widget.photo;

  @override
  void initState() {
    super.initState();
    if (_photo.width > 0) _size = (_photo.width, _photo.height);
    unawaited(_fetch());
  }

  Future<void> _fetch() async {
    try {
      final path = await widget.source.fetch(_photo, (part) {
        if (mounted) setState(() => _part = part);
      });
      final facts = await widget.controller.factsOf(path);
      if (!mounted) return;
      if (facts == null || facts.width <= 0) {
        throw const PhotoException('The phone cannot open this photo');
      }
      setState(() {
        _path = path;
        _size = (facts.width, facts.height);
      });
    } on PhotoException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } on FileSystemException catch (e) {
      if (!mounted) return;
      setState(
        () => _problem = 'Could not save: ${e.osError?.message ?? e.message}',
      );
    }
  }

  void _retry() {
    setState(() {
      _problem = null;
      _part = null;
    });
    unawaited(_fetch());
  }

  Future<void> _add({required bool onTop}) async {
    setState(() => _adding = true);
    final added = await widget.controller.addFoundPhoto(
      _path!,
      title: _photo.title,
      address: '${_photo.page}',
      author: _photo.credit.isEmpty ? null : _photo.credit,
      onTop: onTop,
    );
    if (!mounted) return;
    if (added) return Navigator.pop(context, true);
    setState(() => _adding = false);
  }

  Future<void> _copyCredit() async {
    await Clipboard.setData(
      ClipboardData(
        text: [
          _photo.title,
          if (_photo.credit.isNotEmpty) _photo.credit,
          '${_photo.page}',
        ].join(', '),
      ),
    );
    if (mounted) showNotice(context, 'Credit copied');
  }

  Widget _picture() => switch (_path) {
    null => _small(_photo, BoxFit.contain),
    final path => LayoutBuilder(
      builder: (context, room) => InteractiveViewer(
        maxScale: 5,
        child: Image.file(
          File(path),
          fit: BoxFit.contain,
          width: room.maxWidth,
          height: room.maxHeight,
          // Sharp when enlarged a little, without filling the memory.
          cacheWidth:
              (room.maxWidth * MediaQuery.devicePixelRatioOf(context) * 2)
                  .round()
                  .clamp(1, _size!.$1),
          // Stays on the small copy until the large one is ready.
          frameBuilder: (_, child, frame, _) =>
              frame == null ? _small(_photo, BoxFit.contain) : child,
          errorBuilder: (_, _, _) => _small(_photo, BoxFit.contain),
        ),
      ),
    ),
  };

  @override
  Widget build(BuildContext context) {
    final ready = _path != null && !_adding;
    const muted = TextStyle(color: SceneColors.muted, fontSize: 12);
    return Scaffold(
      appBar: AppBar(
        title: Text(_photo.title, style: const TextStyle(fontSize: 16)),
        actions: [
          if (_photo.reusable)
            IconButton(
              tooltip: 'Copy the credit',
              icon: const Icon(SceneIcons.copy),
              onPressed: () => unawaited(_copyCredit()),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _picture()),
            SizedBox(
              height: 4,
              child: _path == null && _problem == null
                  ? LinearProgressIndicator(value: _part)
                  : null,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  Text(
                    [
                      if (_size case (final w, final h)) '$w × $h',
                      _photo.site,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    _photo.credit.isNotEmpty
                        ? _photo.credit
                        : _photo.reusable
                        ? 'Said to be free to reuse. Its page has the licence.'
                        : 'It belongs to somebody. Only publish it if you '
                              'have the rights.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
                  if (_problem case final problem?)
                    Row(
                      children: [
                        Expanded(child: Text(problem)),
                        TextButton(
                          onPressed: _retry,
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  const SizedBox(height: 4),
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: ready ? () => _add(onTop: true) : null,
                          child: const Text('Put on top'),
                        ),
                      ),
                      Expanded(
                        child: FilledButton(
                          onPressed: ready ? () => _add(onTop: false) : null,
                          child: const Text('Add at the end'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
