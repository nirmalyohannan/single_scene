import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import '../editor/editor_controller.dart';
import '../widgets/choice_row.dart';
import '../widgets/scene_icons.dart';
import 'audio_source.dart';
import 'playlist_pages.dart';
import 'review_page.dart';
import 'search_filter.dart';

/// "3:07" or "1:02:03".
String clockTime(int ticks) {
  final seconds = ticks ~/ ticksPerSecond;
  String two(int n) => '$n'.padLeft(2, '0');
  final minutes = seconds ~/ 60;
  return minutes < 60
      ? '$minutes:${two(seconds % 60)}'
      : '${minutes ~/ 60}:${two(minutes % 60)}:${two(seconds % 60)}';
}

/// Searches YouTube for sounds or videos. What is chosen opens in a
/// [ReviewPage].
class FindSoundPage extends StatefulWidget {
  const FindSoundPage({
    super.key,
    required this.controller,
    required this.source,
    this.video = false,
  });
  final EditorController controller;
  final AudioSourceProvider source;

  /// Whether the picture is wanted too.
  final bool video;

  @override
  State<FindSoundPage> createState() => _FindSoundPageState();
}

class _FindSoundPageState extends State<FindSoundPage> {
  final _words = TextEditingController();
  List<FoundSound>? _found;
  String? _problem;
  var _searching = false;
  var _filter = const SearchFilter();

  /// Counts searches, so that a slow old one cannot replace a newer one.
  var _search = 0;

  @override
  void initState() {
    super.initState();
    // So that the bookmarks are right. Opening one tells about problems.
    widget.controller.playlists.load().ignore();
  }

  @override
  void dispose() {
    unawaited(widget.source.clear());
    _words.dispose();
    super.dispose();
  }

  Future<void> _find() async {
    final words = _words.text.trim();
    if (words.isEmpty) return;
    FocusScope.of(context).unfocus();
    final search = ++_search;
    setState(() {
      _searching = true;
      _problem = null;
    });
    List<FoundSound>? found;
    String? problem;
    try {
      found = await widget.source.search(words, _filter);
      if (found.isEmpty) problem = 'Nothing found';
    } on PlatformException catch (e) {
      problem = e.message ?? 'The search failed';
    }
    if (!mounted || search != _search) return;
    setState(() {
      _searching = false;
      _found = found;
      _problem = problem;
    });
  }

  /// Whether it was added to the timeline.
  Future<bool> _review(BuildContext context, FoundSound sound) async =>
      await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => ReviewPage(
            controller: widget.controller,
            source: widget.source,
            found: sound,
            video: widget.video,
          ),
        ),
      ) ??
      false;

  Future<void> _open(FoundSound sound) async {
    FocusScope.of(context).unfocus();
    if (await _review(context, sound) && mounted) Navigator.pop(context);
  }

  Future<void> _openPlaylists() async {
    FocusScope.of(context).unfocus();
    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PlaylistsPage(
          playlists: widget.controller.playlists,
          onOpen: _review,
        ),
      ),
    );
    if (added == true && mounted) Navigator.pop(context);
  }

  void _setFilter(SearchFilter filter) {
    setState(() => _filter = filter);
    if (_found != null || _problem != null) unawaited(_find());
  }

  Widget _filters() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: ChoiceRow([
      // Tapping a chosen one again takes it back.
      if (widget.video)
        for (final lines in FoundLines.values.skip(1))
          ChoiceChip(
            showCheckmark: false,
            label: Text(lines.label),
            selected: _filter.lines == lines,
            onSelected: (on) => _setFilter(
              _filter.copyWith(lines: on ? lines : FoundLines.any),
            ),
          ),
      FilterChip(
        showCheckmark: false,
        label: const Text('Free to reuse'),
        tooltip: 'Only Creative Commons. Most ask you to name the maker',
        selected: _filter.reusable,
        onSelected: (on) => _setFilter(_filter.copyWith(reusable: on)),
      ),
      for (final length in FoundLength.values.skip(1))
        ChoiceChip(
          showCheckmark: false,
          label: Text(length.label),
          selected: _filter.length == length,
          onSelected: (on) => _setFilter(
            _filter.copyWith(length: on ? length : FoundLength.any),
          ),
        ),
    ]),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: TextField(
        controller: _words,
        autofocus: true,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: widget.video
              ? 'Search YouTube videos, or paste a link'
              : 'Search YouTube for sound, or paste a link',
          border: InputBorder.none,
        ),
        onSubmitted: (_) => unawaited(_find()),
      ),
      actions: [
        IconButton(
          tooltip: 'Search',
          icon: const Icon(SceneIcons.search),
          onPressed: () => unawaited(_find()),
        ),
        if (!widget.video)
          IconButton(
            tooltip: 'Playlists',
            icon: const Icon(SceneIcons.playlist),
            onPressed: () => unawaited(_openPlaylists()),
          ),
      ],
    ),
    body: Column(
      children: [
        _filters(),
        Expanded(child: _results()),
      ],
    ),
  );

  Widget _results() => _searching
      ? const Center(child: CircularProgressIndicator())
      : _problem != null || _found == null
      ? Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              _problem ??
                  (widget.video
                      ? 'Find clips, backgrounds and green screen effects. '
                            'Only publish what you have the rights to use.'
                      : 'Only publish music that you have the rights to '
                            'use.'),
              textAlign: TextAlign.center,
            ),
          ),
        )
      : ListView(children: [for (final sound in _found!) _row(sound)]);

  Widget _row(FoundSound sound) => FoundSoundTile(
    sound: sound,
    onTap: () => unawaited(_open(sound)),
    trailing: widget.video
        ? null
        : KeepButton(playlists: widget.controller.playlists, sound: sound),
  );
}
