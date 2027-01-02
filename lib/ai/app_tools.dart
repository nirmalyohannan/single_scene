part of 'ai_session.dart';

/// The app's own tools, for the AI. They use the code behind its buttons.
extension _AppTools on AiSession {
  /// Null if [name] is not one of them.
  Future<Map<String, Object?>>? _appTool(
    _Turn turn,
    String name,
    Map<String, Object?> args,
  ) => switch (name) {
    ToolHost.addWebPhoto => _addWebPhoto(turn, args),
    ToolHost.findBeats => _findBeats(turn, args),
    ToolHost.matchLoudness => _matchLoudness(turn, args),
    ToolHost.findSilences => _findSilences(turn, args),
    ToolHost.addCaptions => _addCaptions(turn, args),
    ToolHost.autoColour => _autoColour(turn, args),
    ToolHost.matchPhoto => _matchPhoto(turn, args),
    ToolHost.measureColours => _measureColours(turn, args),
    ToolHost.pickColour => _pickColour(turn, args),
    ToolHost.listStyles => _listStyles(turn),
    ToolHost.useFilter => _useFilter(turn, args),
    ToolHost.useTextStyle => _useTextStyle(turn, args),
    ToolHost.saveStyle => _saveStyle(turn, args),
    ToolHost.fitClips => _fitClips(turn, args),
    ToolHost.exportVideo => _exportVideo(turn, args),
    ToolHost.saveCaptions => _saveCaptions(turn, args),
    ToolHost.smartModels => _smartModels(turn, args),
    _ => null,
  };

  static Map<String, Object?> _apply(
    _Turn turn,
    List<CommandCall> calls, [
    Map<String, Object?> more = const {},
  ]) {
    final c = turn.controller;
    c.editor.apply(calls, group: turn.group, label: 'AI edit');
    return {'revision': c.editor.revision, ...more};
  }

  static T _choice<T>(
    Map<String, Object?> args,
    String name,
    Map<String, T> all, [
    String? usual,
  ]) =>
      all[args[name] ?? usual] ??
      (throw EditException('"$name" must be one of ${all.keys.join(', ')}'));

  static double _number(
    Map<String, Object?> args,
    String name,
    double least,
    double most, [
    double? usual,
  ]) => switch (args[name] ?? usual) {
    final num n when n >= least && n <= most => n.toDouble(),
    _ => throw EditException('"$name" must be a number from $least to $most'),
  };

  static String _words(Map<String, Object?> args, String name) =>
      switch (args[name]) {
        final String text when text.trim().isNotEmpty => text.trim(),
        _ => throw EditException('"$name" is missing'),
      };

  /// What a phone may say about a file that it cannot read.
  static Future<T> _reading<T>(_Turn turn, Future<T> Function() work) =>
      AiSession._search(turn, null, work);

  // Photos from the web

  Future<List<Map<String, Object?>>> _searchWebPhotos(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    const most = 10;
    final words = _words(args, 'query');
    final skip = _number(args, 'skip', 0, 200, 0).toInt();
    final source = _photos ??= photos?.call() ?? _webPhotos();
    final search = PhotoSearch(
      source,
      words,
      PhotoFilter(
        reusable: args['reusable'] == true,
        cutOut: args['noBackground'] == true,
        large: args['large'] == true,
        shape: _choice(args, 'shape', {
          for (final s in PhotoShape.values) s.name: s,
        }, 'any'),
      ),
    );
    final List<Uint8List?> pictures;
    final List<FoundPhoto> found;
    try {
      while (search.photos.length < skip + most && search.hasMore) {
        final before = search.photos.length;
        await search.more();
        if (search.photos.length == before) break;
      }
      found = search.photos.skip(skip).take(most).toList();
      pictures = await Future.wait([
        for (final p in found)
          source
              .small(p)
              .then<Uint8List?>((b) => b, onError: (Object _) => null),
      ]);
    } on PhotoException catch (e) {
      throw EditException(e.message);
    }
    if (_turn != turn) throw const EditException('The request ended');
    if (found.isEmpty) return [AiSession._text('Nothing more was found')];
    return [
      for (final (i, p) in found.indexed) ...[
        AiSession._text(jsonEncode(_aboutPhoto(p))),
        if (pictures[i] case final picture?)
          if (_kindOfPicture(picture) case final kind?)
            AiSession._picture(picture, kind),
      ],
    ];
  }

  static PhotoSource _webPhotos() => WebPhotos(
    () async => Directory('${(await getTemporaryDirectory()).path}/ai_photos'),
  );

  Map<String, Object?> _aboutPhoto(FoundPhoto p) {
    final id = _photoIds.putIfAbsent(p.file, () => 'photo${_photoIds.length}');
    _foundPhotos[id] = p;
    return {
      'id': id,
      'title': p.title,
      if (p.width > 0) 'size': '${p.width}x${p.height}',
      'site': p.site,
      if (p.credit.isNotEmpty) 'credit': p.credit,
    };
  }

  /// AI services only take these.
  static String? _kindOfPicture(Uint8List file) {
    bool has(int at, String text) =>
        file.length > at + text.length &&
        String.fromCharCodes(file, at, at + text.length) == text;
    return has(0, '\xFF\xD8')
        ? 'image/jpeg'
        : has(1, 'PNG')
        ? 'image/png'
        : has(8, 'WEBP')
        ? 'image/webp'
        : has(0, 'GIF8')
        ? 'image/gif'
        : null;
  }

  Future<Map<String, Object?>> _addWebPhoto(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final found =
        _foundPhotos[args['photoId']] ??
        (throw const EditException(
          '"photoId" is an id from search_web_photos',
        ));
    final c = turn.controller;
    Map<String, Object?> about(String id) => {
      'revision': c.editor.revision,
      'mediaId': id,
      'source': '${found.page}',
      if (found.credit.isNotEmpty) 'credit': found.credit,
    };
    final known = c.project.media
        .where(
          (m) =>
              m.kind == MediaKind.image &&
              m.sourceUrl == '${found.page}' &&
              m.name == found.title,
        )
        .firstOrNull;
    if (known != null) return about(known.id);
    final source = _photos ??= photos?.call() ?? _webPhotos();
    final String file;
    try {
      file = await source.fetch(found, (_) {});
    } on PhotoException catch (e) {
      throw EditException('${e.message}. Another photo may work');
    }
    if (_turn != turn) throw const EditException('The request ended');
    return about(
      await c.keepFound(
        file,
        title: found.title,
        address: '${found.page}',
        author: found.credit.isEmpty ? null : found.credit,
        group: turn.group,
      ),
    );
  }

  // Sound

  static Future<Map<String, Object?>> _findBeats(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final (_, _, clip) = turn.host.clipToSearch(args, sound: true);
    final media = c.project.mediaById(clip.mediaId);
    final beats = args['remove'] == true
        ? const <double>[]
        : await _reading(turn, () => c.beatsIn(media));
    if (beats.isEmpty && args['remove'] != true) {
      throw const EditException('No steady beat was found');
    }
    return _apply(
      turn,
      [
        CommandCall('media_set_beats', {'mediaId': media.id, 'seconds': beats}),
      ],
      {'beats': beats.length},
    );
  }

  static Future<Map<String, Object?>> _matchLoudness(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final (timeline, _, clip) = turn.host.clipToSearch(args, sound: true);
    final volume = await _reading(
      turn,
      () => turn.controller.usualVolume(clip),
    );
    if (volume == null) throw const EditException('This part is silent');
    final used = min(volume, ClipProp.volume.max);
    return _apply(
      turn,
      [
        CommandCall('clip_set', {
          'timelineId': timeline.id,
          'clipId': clip.id,
          'volume': used,
        }),
      ],
      {
        'volume': used,
        if (used < volume) 'note': 'It is very quiet, so this is the most',
      },
    );
  }

  static Future<Map<String, Object?>> _findSilences(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final (timeline, _, clip) = turn.host.clipToSearch(args, sound: true);
    final media = c.project.mediaById(clip.mediaId);
    final shortest = _number(args, 'longerThanSeconds', 0.2, 10, 0.5);
    final margin = _number(args, 'keepSeconds', 0, 0.5, 0.1);
    final peaks = await _reading(turn, () => c.peaksOf(media.path));
    if (peaks == null) throw const EditException('The sound cannot be read');
    final rate = timeline.frameRate;
    final levels = frameLevels(peaks, clip, media, rate);
    final quiet = args['quieterThanDb'] == null
        ? quietLevel(levels) ?? 0.03
        : pow(10, _number(args, 'quieterThanDb', -48, -6) / 20).toDouble();
    int frames(double seconds) =>
        rate.nearestFrame((seconds * ticksPerSecond).round());
    final first = rate.nearestFrame(clip.start);
    final parts = [
      for (final (from, to) in findSilences(
        levels,
        quiet: quiet,
        shortest: frames(shortest),
        margin: frames(margin),
      ))
        [first + from, first + to],
    ];
    return {
      'parts': parts,
      'seconds': _round(
        rate.toTicks(parts.fold(0, (n, p) => n + p[1] - p[0])) / ticksPerSecond,
      ),
      'quieterThanDb': _round(20 * log(quiet) / ln10),
    };
  }

  static double _round(double v) => (v * 1000).round() / 1000;

  // Captions

  Future<Map<String, Object?>> _addCaptions(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final timeline = turn.host.timelineIn(args);
    final List<CommandCall> calls;
    if (args['attachmentId'] != null) {
      final file = AiSession._attachment(turn, args);
      if (file.kind != AttachmentKind.text) {
        throw const EditException('That is not an SRT or WebVTT file');
      }
      final String text;
      try {
        text = await c.textIn(file);
      } on FormatException catch (e) {
        throw EditException(e.message);
      }
      calls = captionCalls(timeline, parseSubtitles(text));
    } else {
      final language =
          args['language'] as String? ??
          (await c.engine.speechLanguages()).firstOrNull;
      void cancel() => unawaited(c.engine.cancelSpeech());
      _fetching.add(cancel);
      final List<(int, String)> words;
      try {
        words = await c.wordsOf(timeline, language: language);
      } on PlatformException catch (e) {
        throw EditException('It failed: ${e.message ?? e.code}');
      } finally {
        _fetching.remove(cancel);
      }
      final said = spokenCaptions(words, timeline, language ?? '');
      calls = captionCalls(
        timeline,
        [for (final s in said) (start: s.start, end: s.end, text: s.text)],
        words: args['highlightWords'] == true
            ? [for (final s in said) s.words]
            : null,
      );
    }
    if (turn.reply.done) throw const EditException('It was stopped');
    if (calls.isEmpty) throw const EditException('There are no captions');
    List<String> apply(List<CommandCall> calls) =>
        c.editor.apply(calls, group: turn.group, label: 'AI edit').createdIds;
    final layer = apply([
      CommandCall('track_add', {'timelineId': timeline.id, 'kind': 'video'}),
    ]).single;
    final ids = apply([for (final call in calls) onTrack(call, layer)]);
    return _apply(turn, captionPlaces(timeline, ids), {
      'trackId': layer,
      'clipIds': ids,
    });
  }

  static Future<Map<String, Object?>> _saveCaptions(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final timeline = turn.host.timelineIn(args, edit: false);
    await _reading(turn, () => turn.controller.saveSubtitles(timeline));
    return {'saved': 'Downloads/Single Scene/${timeline.name}.srt'};
  }

  // Colour

  static Future<Map<String, Object?>> _autoColour(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final (timeline, _, clip) = turn.host.clipToSearch(args);
    final props = await _reading(
      turn,
      () => turn.controller.correctionFor(clip),
    );
    if (props.isEmpty) {
      throw const EditException('There is too little to go by in this clip');
    }
    final set = {
      for (final MapEntry(:key, :value) in props.entries) key.name: value,
    };
    return _apply(turn, [
      CommandCall('grade_set', {
        'timelineId': timeline.id,
        'clipId': clip.id,
        ...set,
      }),
    ], set);
  }

  static Future<Map<String, Object?>> _matchPhoto(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final (timeline, _, clip) = turn.host.clipToSearch(args);
    final path = switch ((args['attachmentId'], args['mediaId'])) {
      (_?, null) => switch (AiSession._attachment(turn, args)) {
        Attachment(kind: AttachmentKind.photo, :final path) => path,
        _ => null,
      },
      (null, final id?) =>
        c.project.media
            .where((m) => m.id == id && m.kind == MediaKind.image)
            .firstOrNull
            ?.path,
      _ => throw const EditException('Give "attachmentId" or "mediaId"'),
    };
    if (path == null) throw const EditException('That is not a photo');
    final StylePhoto photo;
    try {
      photo = await StylePhoto.read(await File(path).readAsBytes());
    } on Object {
      throw const EditException('The photo cannot be read');
    }
    final grade = await _reading(
      turn,
      () => c.gradeLike(photo, clip, timeline.frameRate),
    );
    if (grade == null) {
      throw const EditException('The photo or the clip is too plain to match');
    }
    return _apply(turn, gradeCalls(grade, timeline.id, clip.id), {
      'grade': grade.toJson(),
    });
  }

  static Future<ScopePixels> _pixelsOf(
    _Turn turn,
    Timeline timeline,
    int frame, {
    String? ungradedId,
  }) async {
    final [picture] = await _reading(
      turn,
      () => turn.controller.stills(
        timeline,
        [frame],
        longest: 320,
        ungradedId: ungradedId,
      ),
    );
    return smallPixels(picture, longest: 320);
  }

  static int _frameOf(
    Timeline timeline,
    Map<String, Object?> args,
    String name,
  ) => switch (args[name]) {
    final int n
        when n >= 0 && timeline.frameRate.toTicks(n) < timeline.duration =>
      n,
    _ => throw EditException('"$name" is not a frame of this timeline'),
  };

  static Future<Map<String, Object?>> _measureColours(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final timeline = turn.host.timelineIn(args, edit: false);
    final frame = _frameOf(timeline, args, 'frame');
    return measured(await _pixelsOf(turn, timeline, frame));
  }

  static Future<Map<String, Object?>> _pickColour(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final (timeline, _, clip) = turn.host.clipToSearch(args);
    final frame = _frameOf(timeline, args, 'atFrame');
    final at = timeline.frameRate.toTicks(frame);
    if (at < clip.start || at >= clip.end) {
      throw const EditException('The clip is not seen at that frame');
    }
    final point = Offset(_number(args, 'x', 0, 1), _number(args, 'y', 0, 1));
    final isKey = _choice(args, 'use', const {'key': true, 'range': false});
    if (isKey) {
      final view = Size(timeline.width.toDouble(), timeline.height.toDouble());
      final inside = Placement.of(
        clip,
        c.project.mediaById(clip.mediaId),
        timeline,
        at,
      ).inside(Offset(point.dx * view.width, point.dy * view.height), view);
      if (inside == null) {
        throw const EditException('The clip is not at that point of the frame');
      }
      if (!c.project.mediaById(clip.mediaId).kind.isFile) {
        throw const EditException('Only videos and photos can have a key');
      }
      final color =
          await _reading(turn, () => c.filmedColor(clip, at, inside)) ??
          (throw const EditException('The clip cannot be read'));
      return _apply(
        turn,
        [
          CommandCall('key_set', {
            'timelineId': timeline.id,
            'clipId': clip.id,
            'color': color,
          }),
        ],
        {'color': color},
      );
    }
    final areaId = _area(clip, args);
    // The range is judged before the clip's own grade, so look at that.
    final pixels = await _pixelsOf(
      turn,
      timeline,
      frame,
      ungradedId: areaId ?? clip.id,
    );
    final (r, g, b) = averageAt(pixels, point.dx, point.dy);
    final range = ColorRange.around(r / 255, g / 255, b / 255).toJson();
    return _apply(
      turn,
      [
        CommandCall('grade_set_range', {
          'timelineId': timeline.id,
          'clipId': clip.id,
          'areaId': ?areaId,
          ...range,
        }),
      ],
      {'range': range},
    );
  }

  static String? _area(Clip clip, Map<String, Object?> args) {
    final id = args['areaId'];
    if (id == null) return null;
    return clip.areas.where((a) => a.id == id).firstOrNull?.id ??
        (throw EditException('No area "$id" in this clip'));
  }

  // Filters, text styles and sizes

  static Future<Map<String, Object?>> _listStyles(_Turn turn) async {
    final c = turn.controller;
    return {
      'filters': [for (final l in builtInLooks) l.name],
      'savedFilters': [for (final l in c.savedLooks) l.name],
      'textStyles': [for (final s in builtInTextStyles) s.name],
      'savedTextStyles': [for (final s in c.textStyles) s.name],
    };
  }

  /// What the user saved comes first.
  static T _named<T>(Iterable<T> all, String Function(T) nameOf, String name) =>
      all
          .where((x) => nameOf(x).toLowerCase() == name.toLowerCase())
          .firstOrNull ??
      (throw EditException('There is no "$name". See list_styles'));

  static Future<Map<String, Object?>> _useFilter(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final (timeline, clip) = turn.host.clipToMove(args);
    final look = _named(
      [...c.savedLooks, ...builtInLooks],
      (l) => l.name,
      _words(args, 'name'),
    );
    final areaId = _area(clip, args);
    return _apply(
      turn,
      lookCalls(look.grade, timeline.id, clip, areaId: areaId),
      {'grade': look.grade.toJson()},
    );
  }

  static Future<Map<String, Object?>> _useTextStyle(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final timeline = turn.host.timelineIn(args);
    final style = _named(
      [...turn.controller.textStyles, ...builtInTextStyles],
      (s) => s.name,
      _words(args, 'name'),
    ).look.style;
    final only = args['clipId'];
    final texts = [
      for (final track in timeline.tracks)
        if (only != null || !track.locked)
          for (final clip in track.clips)
            if (clip.text != null && (only == null || clip.id == only)) clip.id,
    ];
    if (texts.isEmpty) {
      throw EditException(
        only == null ? 'This timeline has no text' : 'That clip is no text',
      );
    }
    return _apply(
      turn,
      [
        for (final id in texts)
          CommandCall('text_set', {
            'timelineId': timeline.id,
            'clipId': id,
            ...style,
          }),
      ],
      {'changed': texts.length},
    );
  }

  static Future<Map<String, Object?>> _saveStyle(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final (_, clip) = turn.host.clipToMove(args);
    final name = _words(args, 'name');
    if (name.length > 40) throw const EditException('That name is too long');
    final isFilter = _choice(args, 'kind', const {
      'filter': true,
      'text': false,
    });
    bool used(Iterable<String> names) =>
        names.any((n) => n.toLowerCase() == name.toLowerCase());
    // The user's own styles are never replaced by accident.
    final taken = isFilter
        ? used([...c.savedLooks, ...builtInLooks].map((l) => l.name))
        : used([...c.textStyles, ...builtInTextStyles].map((s) => s.name));
    if (taken) throw EditException('"$name" is in use. Choose another name');
    if (isFilter) {
      if (clip.grade.isNone) throw const EditException('It has no grade');
      await c.saveLook(Look(name, clip.grade));
    } else {
      final text =
          clip.text ?? (throw const EditException('That clip is no text'));
      await c.saveTextStyle(name, text);
    }
    final saved = isFilter
        ? used(c.savedLooks.map((l) => l.name))
        : used(c.textStyles.map((s) => s.name));
    if (!saved) throw const EditException('It could not be saved');
    return {'saved': name};
  }

  static Future<Map<String, Object?>> _fitClips(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final timeline = turn.host.timelineIn(args);
    final calls = fitCalls(
      turn.controller.project,
      timeline,
      args['clipId'] == null
          ? timeline.tracks.firstWhere((t) => t.kind == TrackKind.video).clips
          : [turn.host.clipToMove(args).$2],
      cover: _choice(args, 'how', const {'cover': true, 'inside': false}),
    );
    if (calls.isEmpty) {
      throw const EditException(
        'Nothing to fit: no pictures, or their size or place has keyframes',
      );
    }
    return _apply(turn, calls, {'changed': calls.length});
  }

  // Files and downloads

  /// How long the AI waits for something that can go on without it.
  static const _patience = Duration(minutes: 8);

  /// Waits for [work], or returns null if it goes on for too long. Until then
  /// it ends with the request.
  Future<T?> _patiently<T>(
    _Turn turn,
    Future<T> work,
    void Function() cancel,
  ) async {
    _fetching.add(cancel);
    try {
      return await work
          .then<T?>((v) => v)
          .timeout(_patience, onTimeout: () => null);
    } finally {
      _fetching.remove(cancel);
      _watchIdle();
    }
  }

  Future<Map<String, Object?>> _exportVideo(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final c = turn.controller;
    final engine = c.engine;
    final timeline = turn.host.timelineIn(args, edit: false);
    if (timeline.duration == 0) throw const EditException('It is empty');
    final quality = _choice(args, 'quality', {
      for (final q in ExportQuality.values) q.name: q,
    }, 'high');
    // Phones play 10-bit video only as HEVC.
    final settings = ExportSettings(
      quality: quality,
      h264: args['h264'] == true && !timeline.hdr,
    );
    const sizes = [1080, 1440, 2160];
    final wanted = args['lines'];
    if (wanted != null && !sizes.contains(wanted)) {
      throw EditException('"lines" must be one of ${sizes.join(', ')}');
    }
    await engine.work.idle();
    if (turn.reply.done) throw const EditException('It was stopped');
    final possible = [
      for (final size in sizes)
        if (scaledSize(timeline, size) case (final width, final height))
          if (await engine.encoderFor(
                width,
                height,
                timeline.frameRate,
                hdr: timeline.hdr,
                settings: settings,
              ) !=
              null)
            size,
    ];
    if (possible.isEmpty || wanted != null && !possible.contains(wanted)) {
      throw EditException(
        'This phone can export it in: '
        '${possible.isEmpty ? 'no size' : possible.join(', ')}',
      );
    }
    final size =
        wanted as int? ??
        keepingSize(possible, sharpestLines(c.project, timeline));
    final part = args.length == 1 ? untouchedPart(c.project, timeline) : null;
    final copies = part != null && await engine.canCopy(part);
    final (width, height) = scaledSize(timeline, size);
    final project = c.project;
    final name = exportName(project, timeline);
    await engine.work.idle();
    if (turn.reply.done) throw const EditException('It was stopped');
    engine.work.begin(WorkItem(project.id, project.name, 'Exporting'));
    var left = false;
    final work = () async {
      try {
        final saved = await c.withoutPreview(
          () => copies
              ? engine.copyOriginal(part, name)
              : engine.export(
                  sceneOf(project, timeline, width: width, height: height),
                  name,
                  settings,
                ),
        );
        unawaited(
          c.exports.add(
            saved,
            name: timeline.name,
            duration: timeline.duration,
            hdr: timeline.hdr,
          ),
        );
        if (left) c.report('Saved to Movies/Single Scene', NoticeKind.success);
        return null;
      } on PlatformException catch (e) {
        final problem = e.code == 'cancelled'
            ? 'The export was cancelled'
            : 'The export failed: ${e.message}';
        if (left) c.report(problem, NoticeKind.error);
        return problem;
      } finally {
        engine.work.end();
      }
    }();
    var ended = false;
    final problem = await _patiently(
      turn,
      work.then((p) {
        ended = true;
        return p;
      }),
      () => unawaited(engine.cancelExport()),
    );
    if (problem != null) throw EditException(problem);
    left = !ended;
    return {
      if (ended)
        'saved': 'Movies/Single Scene in the gallery'
      else
        'state': 'Still exporting. It goes on by itself; the app shows it',
      if (copies)
        'note': 'Nothing was changed, so it is an exact copy'
      else
        'size': '${width}x$height',
    };
  }

  Future<Map<String, Object?>> _smartModels(
    _Turn turn,
    Map<String, Object?> args,
  ) async {
    final models = turn.controller.models;
    if (models.problem case final problem?) throw EditException(problem);
    if (args['download'] == null) {
      return {
        'models': [
          for (final m in SmartModel.values)
            {
              'id': m.name,
              'title': m.title,
              'use': m.use,
              'size': m.size,
              'onPhone': models.has(m),
            },
        ],
      };
    }
    final model = _choice(args, 'download', {
      for (final m in SmartModel.values) m.name: m,
    });
    if (models.loading != null) {
      throw const EditException('Another download is still going on');
    }
    final bool? done;
    try {
      done = await _patiently(turn, models.download(model), models.cancel);
    } on FormatException catch (e) {
      throw EditException(e.message);
    }
    if (done == false) throw const EditException('The download was cancelled');
    return {
      'id': model.name,
      'state': done == null ? 'Still downloading' : 'On the phone',
    };
  }
}

/// What scopes show of a picture, in numbers from 0 to 1.
@visibleForTesting
Map<String, Object?> measured(ScopePixels p) {
  double round(double v) => (v * 1000).round() / 1000;
  final pixels = <(double, int)>[
    for (var i = 0; i < p.width * p.height; i++)
      (
        (0.2126 * p.bytes[i * 4] +
                0.7152 * p.bytes[i * 4 + 1] +
                0.0722 * p.bytes[i * 4 + 2]) /
            255,
        i,
      ),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final n = pixels.length;
  double at(double part) => round(pixels[((n - 1) * part).round()].$1);
  double share(bool Function(double) test) =>
      round(pixels.where((x) => test(x.$1)).length / n);
  List<double> colour(int from, int to) {
    final sum = [0.0, 0.0, 0.0];
    for (final (_, i) in pixels.sublist(from, max(from + 1, to))) {
      for (var k = 0; k < 3; k++) {
        sum[k] += p.bytes[i * 4 + k] / 255;
      }
    }
    return [for (final s in sum) round(s / max(1, to - from))];
  }

  var strength = 0.0;
  for (final (_, i) in pixels) {
    final rgb = p.bytes.sublist(i * 4, i * 4 + 3);
    strength += (rgb.reduce(max) - rgb.reduce(min)) / 255;
  }
  return {
    'light': {
      'darkest': at(0.01),
      'dark': at(0.1),
      'middle': at(0.5),
      'bright': at(0.9),
      'brightest': at(0.99),
    },
    'lostInBlack': share((l) => l < 0.01),
    'lostInWhite': share((l) => l > 0.99),
    'shadowsRgb': colour(0, n ~/ 3),
    'middleRgb': colour(n ~/ 3, n * 2 ~/ 3),
    'highlightsRgb': colour(n * 2 ~/ 3, n),
    'colourfulness': round(strength / n),
  };
}
