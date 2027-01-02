import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart' hide PickedFile;
import 'package:scene_core/scene_core.dart';

import '../audio/playlists.dart';
import '../data/exports.dart';
import '../data/project_store.dart';
import '../ai/attachment.dart';
import '../engine/media_engine.dart';
import '../engine/samples.dart';
import '../grading/auto_grade.dart';
import '../grading/looks.dart';
import '../grading/scopes.dart';
import '../grading/style_match.dart';
import '../smart/smart_models.dart';
import 'beats.dart';
import 'follow.dart';
import 'object_picker.dart';
import 'placement.dart';
import 'proxies.dart';
import 'shared_edits.dart';
import 'timeline_math.dart';
import 'text_styles.dart';
import '../widgets/notice.dart';

/// What a touch on the preview changes.
enum PreviewTouch {
  clip,
  mask,
  maskDraw,
  keyColor,
  rangeColor,
  draw,

  /// Touches the object to select.
  object,

  /// Touches what should be sharp.
  focus,
}

/// Connects one open project to the engine, the storage and the screen.
class EditorController extends ChangeNotifier {
  EditorController(Project project, this._store, this._engine)
    : editor = Editor(project),
      _timelineId = project.timelines.first.id {
    proxies.addListener(_onProxies);
    touch.addListener(_onTouch);
    models.addListener(notifyListeners);
    _subscriptions = [
      _engine.positions.listen(_onPosition),
      _engine.previewErrors.listen(_fail),
    ];
  }

  final Editor editor;
  final ProjectStore _store;
  final MediaEngine _engine;

  Samples get samples => _engine.samples;

  /// Small copies of the videos, for a smooth preview.
  late final proxies = Proxies(_store, _engine, project.id, _fail);
  var _shownProxies = 0;

  MediaEngine get engine => _engine;
  late final models = SmartModels(_store.modelsFolder, _engine);

  /// What was exported from this project.
  late final exports = Exports(_store, _engine, project.id);
  late final objects = ObjectPicker(this, _engine, _store, models);

  void _onProxies() {
    // Its progress changes often, the picture only with another copy.
    final shown = proxies.shown.length;
    if (shown != _shownProxies) unawaited(_updatePreview());
    _shownProxies = shown;
    notifyListeners();
  }

  /// Small finished frames of a timeline as JPEG pictures.
  Future<List<Uint8List>> stills(
    Timeline timeline,
    List<int> frames, {
    required int longest,
    MediaItem? reference,
    String? ungradedId,
  }) => _engine.stills(
    _shownWith(reference),
    timeline,
    frames,
    longest: longest,
    ungradedId: ungradedId,
  );

  Future<Uint8List> contactSheet(
    Timeline timeline,
    List<int> ticks,
    List<String> labels, {
    MediaItem? reference,
  }) => _engine.contactSheet(_shownWith(reference), timeline, ticks, labels);

  /// The project, or one with only a [reference] that is not part of it.
  Project _shownWith(MediaItem? reference) => reference == null
      ? project
      : Project(id: '', name: '', media: [reference], timelines: const []);

  /// Lets the user pick files for the AI. [keep] moves a file to a lasting
  /// place and returns its path.
  Future<List<Attachment>> pickAttachments(
    Future<String> Function(File file, String name) keep,
  ) async {
    final found = <Attachment>[];
    final failed = <String>[];
    try {
      for (final PickedFile(:name, :path) in await _engine.pickFiles()) {
        if (path == null) {
          failed.add(name);
          continue;
        }
        final facts = await _engine.probe(path);
        final file = File(path);
        final size = await file.length();
        var kind = facts != null
            ? Attachment.kindOf(facts.kind)
            : await Attachment.kindOfFile(file);
        final kept = await keep(file, name);
        if (!await _canRead(kind, kept)) kind = AttachmentKind.other;
        final id = randomId();
        found.add(
          Attachment(
            id: id,
            name: name,
            path: kept,
            kind: kind,
            size: size,
            media: facts == null
                ? null
                : MediaItem(
                    id: id,
                    kind: facts.kind,
                    path: kept,
                    name: name,
                    duration: facts.kind == MediaKind.image
                        ? 0
                        : facts.duration,
                    width: facts.width,
                    height: facts.height,
                    hasAudio: facts.hasAudio,
                    isHdr: facts.isHdr,
                  ),
          ),
        );
      }
    } on PlatformException catch (e) {
      _fail(e.message ?? 'The files could not be opened');
    } on FileSystemException catch (e) {
      _fail('Could not save: ${e.osError?.message ?? e.message}');
    }
    final unknown = [
      for (final a in found)
        if (a.kind == AttachmentKind.other) a.name,
    ];
    if (failed.isNotEmpty) {
      _fail('Could not read ${failed.join(', ')}');
    } else if (unknown.isNotEmpty) {
      _say(
        'The AI cannot look inside ${unknown.join(', ')}. It only gets the '
        'name and size',
        NoticeKind.info,
      );
    }
    return found;
  }

  /// Whether a document opens, which its first bytes do not tell.
  Future<bool> _canRead(AttachmentKind kind, String path) async {
    try {
      return switch (kind) {
        AttachmentKind.pdf =>
          (await _engine.pdfPages(path, count: 0)).count > 0,
        AttachmentKind.document => await _engine.documentText(path) != null,
        _ => true,
      };
    } on PlatformException {
      return false; // Damaged, or it has a password.
    }
  }

  /// Pages of an attached PDF as pictures, and how many it has.
  Future<({int count, List<Uint8List> pictures})> pagesOf(
    Attachment pdf, {
    required int first,
    required int count,
  }) => _engine.pdfPages(pdf.path, first: first, count: count);

  Future<String> textIn(Attachment a) async => a.kind == AttachmentKind.document
      ? await _engine.documentText(a.path) ?? ''
      : await a.readText();

  /// Copies an attached file into the project, for the AI. Returns the name of
  /// its kind of id, and the id.
  Future<(String, String)> useAttachment(
    Attachment a, {
    required String group,
  }) async {
    final title = a.name.replaceAll(RegExp(r'\.\w{1,5}$'), '').trim();
    final ending = a.name.split('.').last.toLowerCase();
    Future<String> add(String command, Map<String, Object?> args) async {
      final path = await _store.importFile(
        project.id,
        File(a.path),
        a.name,
        keepSource: true,
      );
      final call = CommandCall(command, {...args, 'path': path});
      if (command == 'media_add') return editor.addMedia(call);
      return editor
          .apply([call], group: group, label: 'AI edit')
          .createdIds
          .single;
    }

    if (a.media case final media?) {
      final known = project.media
          .where(
            (m) =>
                m.name == a.name &&
                m.kind == media.kind &&
                m.duration == media.duration &&
                m.width == media.width &&
                m.height == media.height,
          )
          .firstOrNull;
      if (known != null) return ('mediaId', known.id);
      return (
        'mediaId',
        await add('media_add', {
          'kind': media.kind.name,
          'name': a.name,
          if (media.kind != MediaKind.image) 'durationTicks': media.duration,
          'width': media.width,
          'height': media.height,
          'hasAudio': media.hasAudio,
          if (media.isHdr) 'isHdr': true,
        }),
      );
    }
    try {
      switch (ending) {
        case 'cube':
          await _engine.checkLut(a.path);
          final name = title.isEmpty ? 'LUT' : title;
          return ('lutId', await add('lut_add', {'name': name}));
        case 'ttf' || 'otf' || 'ttc':
          await _engine.checkFont(a.path);
          final name = title.isEmpty ? 'Font' : title;
          return ('fontId', await add('font_add', {'name': name}));
      }
    } on PlatformException catch (e) {
      throw EditException('It cannot be used: ${e.message}');
    }
    throw const EditException(
      'Only videos, photos, sounds, .cube looks and fonts can be in a project',
    );
  }

  /// The words said on a timeline, each with its start in ticks.
  Future<List<(int, String)>> wordsOf(
    Timeline timeline, {
    String? language,
    MediaItem? reference,
  }) async {
    final known = await _engine.speechLanguages();
    if (known.isEmpty) {
      throw const EditException('This phone has no speech model');
    }
    if (language != null && !known.contains(language)) {
      throw EditException('The phone only knows ${known.join(', ')}');
    }
    final scene = sceneOf(_shownWith(reference), timeline);
    if ((scene['audioClips']! as List).isEmpty) return const [];
    if (!await _engine.mayReadSpeech()) {
      throw const EditException(
        'The user has not allowed this yet. They can press "Allow" for it in '
        'Auto Edit on the phone. Go on without it',
      );
    }
    return _engine.speech(scene, language ?? known.first, ask: false);
  }

  /// Whether there is a speech model that the user still has to allow.
  Future<bool> needsSpeechPermission() async =>
      (await _engine.speechLanguages()).isNotEmpty &&
      !await _engine.mayReadSpeech();
  Future<void> askToReadSpeech() => _engine.askToReadSpeech();

  final _messages = StreamController<Notice>.broadcast();
  final _thumbnails = <(String, int), Future<Uint8List?>>{};
  final _positions = <String, int>{};
  final _zooms = <String, double>{};
  final _waveforms = <String, Uint8List?>{};
  final _textSizes = <String, Size?>{};
  late final List<StreamSubscription<Object?>> _subscriptions;

  String _timelineId;
  String? _selectedClipId;
  Set<String>? _marked;
  (int, int)? _previewSize;
  Timer? _saveTimer;
  Future<void> _saving = Future.value();
  Project? _saved;
  ({String timelineId, String clipId})? _copied;
  var _snapping = true;
  var _linked = true;
  var _guides = false;
  var _showsFrames = false;
  var _historyRevision = 0;
  var _playing = false;
  var _original = false;
  var _savedLooks = <Look>[];
  var _textStyles = <SavedTextStyle>[];
  var _importing = false;
  var _listening = false;
  var _speechLanguages = <String>[];

  /// Where the voice-over being recorded starts.
  int? _recordingFrom;
  var _active = false;
  var _disposed = false;

  /// The scope over the preview, if any.
  final scope = ValueNotifier<Scope?>(null);

  /// Playhead in ticks. Separate from the rest because it changes constantly.
  final position = ValueNotifier(0);
  int? textureId;

  /// Problems to show to the user.
  Stream<Notice> get messages => _messages.stream;
  Project get project => editor.project;
  Timeline get timeline => project.timelineById(_timelineId);
  bool get playing => _playing;
  bool get importing => _importing;

  /// Whether a clip's sound is being examined.
  bool get listening => _listening;
  Track get mainTrack =>
      timeline.tracks.firstWhere((t) => t.kind == TrackKind.video);

  /// Whether the microphone is on.
  bool get recording => _recordingFrom != null;

  (Track, Clip)? get selected {
    for (final track in timeline.tracks) {
      for (final clip in track.clips) {
        if (clip.id == _selectedClipId) return (track, clip);
      }
    }
    return null;
  }

  /// The clip that a touch of the preview is about: the selected one, or the
  /// video below it while that is what [touchesBelow] asks for.
  (Track, Clip)? get touched {
    final over = selected;
    if (over == null || !_touchesBelow) return over;
    return Follower.below(project, timeline, over.$2, position.value);
  }

  var _touchesBelow = false;
  set touchesBelow(bool on) {
    if (on == _touchesBelow || _disposed) return;
    _touchesBelow = on;
    notifyListeners();
  }

  /// Whether the picture is as filmed, because a place on it is being chosen.
  bool get _asFilmed => const {
    PreviewTouch.object,
    PreviewTouch.focus,
    PreviewTouch.keyColor,
  }.contains(touch.value);
  var _wasAsFilmed = false;

  void _onTouch() {
    if (_disposed || _asFilmed == _wasAsFilmed) return;
    _wasAsFilmed = _asFilmed;
    if (timeline.tracks.any((t) => t.clips.any((c) => c.steady != null))) {
      unawaited(_updatePreview());
    }
  }

  /// Shows a message to the user.
  void report(String message, [NoticeKind kind = NoticeKind.info]) =>
      _say(message, kind);

  void _fail(String message) => _say(message, NoticeKind.error);

  void _say(String message, NoticeKind kind) {
    if (!_disposed) _messages.add((text: message, kind: kind));
  }

  void _onPosition((int, bool) update) {
    final (ticks, playing) = update;
    if (playing || _playing) position.value = ticks;
    if (_playing != playing) {
      _playing = playing;
      notifyListeners();
    }
  }

  // Preview

  /// Opens the preview. Call when the editor becomes visible.
  Future<void> resume() async {
    if (_held) {
      _resumes = true;
      return;
    }
    _active = true;
    proxies.open = true;
    await _updatePreview();
  }

  /// Whether something needs the decoders of the preview for itself, and
  /// whether the preview should come back afterwards.
  var _held = false;
  var _resumes = false;

  /// Runs [work], such as an export, while the preview is closed.
  Future<T> withoutPreview<T>(Future<T> Function() work) async {
    final shown = _active;
    if (shown) await suspend();
    _held = true;
    _resumes = shown;
    try {
      return await work();
    } finally {
      _held = false;
      if (_resumes && !_disposed) await resume();
    }
  }

  /// Frees the decoders and the screen surface while in the background.
  Future<void> suspend() async {
    _resumes = false;
    if (recording) await stopVoice();
    _active = false;
    proxies.open = false;
    _playing = false;
    _previewSize = null;
    textureId = null;
    await _engine.closePreview();
    await flush();
    await _saveHistory();
    if (!_disposed) notifyListeners();
  }

  Future<void> _updatePreview() async {
    if (!_active || _disposed) return;
    proxies.use(this.project.media);
    final shown = this.shown;
    final project = _trial?.$1 ?? this.project;
    final size = _sizeOf(shown);
    if (size != _previewSize) {
      _previewSize = size;
      final id = await _engine.openPreview(size.$1, size.$2);
      if (_disposed || !_active) return;
      textureId = id;
      notifyListeners();
    }
    final scene = sceneOf(
      project,
      shown,
      graded: !_original,
      showRangeOf: _showRange && !_original
          ? area?.id ?? _selectedClipId
          : null,
      tintedArea: _original ? null : _tintedArea,
      proxies: proxies.shown,
      onlyClip: range == null || !_alone ? null : _selectedClipId,
      steady: !_asFilmed,
    );
    // The microphone would pick up the sound.
    if (recording) scene['audioClips'] = const <Object?>[];
    await _engine.setScene(scene, position.value, range: range);
  }

  /// Whether a panel works on the selected clip, so that playing stays in it.
  var _staysInClip = false;
  var _alone = false;

  /// The part of the timeline that can be played, if it is not all of it.
  (int, int)? get range {
    if (!_staysInClip || recording || shown != timeline) return null;
    final clip = selected?.$2;
    return clip == null ? null : (clip.start, clip.end);
  }

  /// Keeps the playhead inside the selected clip while a panel works on it.
  /// [alone] hides the pictures of all other clips too.
  void stayInClip(bool on, {bool alone = false}) {
    if (on == _staysInClip && alone == _alone) return;
    _staysInClip = on;
    _alone = alone;
    _rangeChanged();
  }

  void _rangeChanged() {
    _keepInRange();
    notifyListeners();
    unawaited(_updatePreview());
  }

  void _keepInRange() => position.value = _possible(position.value);

  /// The nearest place to [ticks] where the playhead can be. At the end of a
  /// clip the next one is seen already.
  int _possible(int ticks) => switch (range) {
    (final from, final to) => ticks.clamp(
      from,
      max(from, to - timeline.frameRate.toTicks(1)),
    ),
    null => ticks.clamp(0, (_trial?.$2 ?? timeline).duration),
  };

  /// What the preview plays in place of the open timeline, to try something
  /// before it is added.
  (Project, Timeline)? _trial;
  var _beforeTrial = 0;

  /// Plays [timeline] of [project], which are like the open ones but are not
  /// kept. Done once the preview has it. Ends with [endTryOut].
  Future<void> tryOut(Project project, Timeline timeline) {
    if (_trial == null) {
      _beforeTrial = position.value;
      if (_playing) unawaited(_engine.pause());
    }
    _trial = (project, timeline);
    _keepInRange();
    notifyListeners();
    return _updatePreview();
  }

  void endTryOut() {
    if (_trial == null || _disposed) return;
    _trial = null;
    unawaited(_engine.pause());
    position.value = _beforeTrial;
    unawaited(_updatePreview());
  }

  /// Enough for the picture between the bars, or for the whole screen.
  (int, int) _sizeOf(Timeline t) =>
      scaledSize(t, _large ? min(1080, min(t.width, t.height)) : 540);
  var _large = false;

  /// Draws the preview sharp enough for the whole screen.
  Future<void> showLarge(bool large) async {
    if (large == _large) return;
    _large = large;
    if (textureId == null) return;
    final size = _previewSize = _sizeOf(shown);
    await _engine.resizePreview(size.$1, size.$2);
  }

  /// Pixels per second on the timeline.
  final zoom = ValueNotifier(60.0);

  /// How tall the tracks are, 1 for the usual height.
  final trackSize = ValueNotifier(1.0);

  /// The timeline in the preview: the open one, unless another is compared.
  Timeline get shown =>
      _trial?.$2 ??
      project.timelines.where((t) => t.id == _comparedId).firstOrNull ??
      timeline;
  String? _comparedId;

  /// Shows another timeline at the same moment, or with null the open one.
  void compare(String? timelineId) {
    if (timelineId == _comparedId) return;
    _comparedId = timelineId;
    unawaited(_engine.pause());
    notifyListeners();
    unawaited(_updatePreview());
  }

  void seek(int ticks) {
    position.value = _possible(ticks);
    unawaited(_engine.seek(position.value));
  }

  /// Plays from just before the clip [id] leaves, or from its start, so that
  /// a chosen intro or outro is seen at once.
  void playEdge(String id, {required bool leaving}) {
    for (final track in timeline.tracks) {
      final i = track.clips.indexWhere((c) => c.id == id);
      if (i < 0) continue;
      final clip = track.clips[i];
      seek(
        leaving
            ? max(
                clip.start,
                clip.end - track.edgesOf(i).outro - ticksPerSecond ~/ 3,
              )
            : clip.start,
      );
      unawaited(_engine.play());
    }
  }

  void togglePlay() => unawaited(_playing ? _engine.pause() : _engine.play());

  // Editing

  /// Runs commands as one undo step. Problems are shown to the user.
  /// Calls with the same [group] are undone together.
  EditResult? run(List<CommandCall> calls, {String? group}) {
    try {
      final result = editor.apply(calls, group: group);
      _changed();
      return result;
    } on EditException catch (e) {
      _say(e.message, NoticeKind.warning);
      return null;
    }
  }

  /// Like [edit], but replaces what [group] did so far. For values that each
  /// change rounds, so that a long drag does not add up the rounding.
  void editAgain(String name, Map<String, Object?> args, String group) {
    final undone = editor.undoGroup(group);
    if (edit(name, args, group: group) == null && undone) _changed();
  }

  /// Runs a command on the open timeline.
  EditResult? edit(String name, Map<String, Object?> args, {String? group}) =>
      run([
        CommandCall(name, {
          'timelineId': _timelineId,
          if (commandSpecs[name]!.params.containsKey('linked'))
            'linked': _linked,
          ...args,
        }),
      ], group: group);

  void undo() {
    if (editor.undo()) _changed();
  }

  void redo() {
    if (editor.redo()) _changed();
  }

  void _changed() {
    if (!project.timelines.any((t) => t.id == _timelineId)) {
      _timelineId = project.timelines.first.id;
      position.value = _positions[_timelineId] ?? 0;
    }
    if (selected == null) _selectedClipId = null;
    _keepInRange();
    _marked?.retainAll({
      for (final t in timeline.tracks)
        for (final c in t.clips) c.id,
    });
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), flush);
    notifyListeners();
    unawaited(_updatePreview());
  }

  void select(String? clipId) {
    _selectedClipId = clipId;
    _chosenTrackId = null;
    if (_choosingArea) _areaId = selected?.$2.areas.lastOrNull?.id;
    if (_staysInClip) return _rangeChanged();
    notifyListeners();
  }

  // Selections: areas of a clip with colours and effects of their own

  /// Whether what changes the selected clip should change an area of it.
  bool get choosingArea => _choosingArea;
  var _choosingArea = false;
  String? _areaId;

  /// The area that is being edited. Null while a new one is chosen.
  Area? get area => !_choosingArea
      ? null
      : selected?.$2.areas.where((a) => a.id == _areaId).firstOrNull;

  /// The selected clip, looking like the area that is being edited.
  Clip? get edited {
    final clip = selected?.$2;
    final area = this.area;
    return clip == null || area == null ? clip : clip.lookingLike(area);
  }

  void openAreas() {
    _choosingArea = true;
    chooseArea(selected?.$2.areas.lastOrNull?.id);
  }

  void closeAreas() {
    _choosingArea = false;
    _areaId = null;
    tintedArea = null;
    if (!_disposed) notifyListeners();
  }

  void chooseArea(String? id) {
    _areaId = id;
    notifyListeners();
  }

  /// The area that the preview shows in red, to see where it is.
  set tintedArea(String? id) {
    if (id == _tintedArea || _disposed) return;
    _tintedArea = id;
    unawaited(_updatePreview());
  }

  String? _tintedArea;

  /// Changes the shape of the mask, or of the area that is being edited. A new
  /// area is made if there is none.
  void setShape(Map<String, Object?> args, {String? group}) {
    final clip = selected?.$2;
    if (clip == null) return;
    if (!_choosingArea) {
      edit('mask_set', {'clipId': clip.id, ...args}, group: group);
      return;
    }
    final made = edit('area_set', {
      'clipId': clip.id,
      'areaId': ?area?.id,
      ...args,
    }, group: group);
    if (made?.createdIds.firstOrNull case final id?) chooseArea(id);
  }

  /// Whether the preview shows the outline of the area being edited.
  bool get areaEdge => _areaEdge;
  var _areaEdge = false;
  set areaEdge(bool on) {
    if (on == _areaEdge || _disposed) return;
    _areaEdge = on;
    notifyListeners();
  }

  void deleteArea() {
    final id = area?.id;
    final clip = selected?.$2;
    if (id == null || clip == null) return;
    edit('area_delete', {'clipId': clip.id, 'areaId': id});
    chooseArea(selected?.$2.areas.lastOrNull?.id);
  }

  // Tracks

  /// The track that new clips go to, instead of the usual one.
  Track? get chosenTrack => timeline.tracks
      .where((t) => t.id == _chosenTrackId && !t.locked)
      .firstOrNull;
  String? _chosenTrackId;

  /// Chooses where new clips go. The same track again, or the main one, goes
  /// back to the usual place.
  void chooseTrack(Track track) {
    final chosen = track.id == _chosenTrackId || ripples(track) || track.locked;
    select(null);
    _chosenTrackId = chosen ? null : track.id;
    notifyListeners();
  }

  /// Adds an empty track, and new clips go there.
  void addTrack(TrackKind kind) {
    final id = edit('track_add', {'kind': kind.name})?.createdIds.single;
    if (id == null) return;
    select(null);
    _chosenTrackId = id;
    notifyListeners();
  }

  /// The places of [track] and of the last track of its kind. Video tracks
  /// count from the main track upwards.
  (int, int) placeOf(Track track) {
    final same = [
      for (final t in timeline.tracks)
        if (t.kind == track.kind) t.id,
    ];
    return (same.indexOf(track.id), same.length - 1);
  }

  void moveTrack(Track track, int by) => edit('track_move', {
    'trackId': track.id,
    'index': placeOf(track).$1 + by,
  });

  /// Moves a clip to another track, or with no [to] to a new one. On the main
  /// track it goes to the cut at [start].
  void moveClip(Clip clip, Track from, Track? to, int start) =>
      edit('clip_move', {
        'clipId': clip.id,
        'startFrame': timeline.frameRate.nearestFrame(start),
        if (to == null) 'newTrack': true else 'trackId': to.id,
        if (to != null && ripples(to)) 'insert': true,
        if (ripples(from)) 'ripple': true,
      });

  /// The chosen layer above the main track, if there is one.
  Track? get _chosenLayer {
    final track = chosenTrack;
    return track == null || track.kind != TrackKind.video || ripples(track)
        ? null
        : track;
  }

  // Text

  /// The line of a mask that is being drawn, in parts of the frame.
  final maskLine = ValueNotifier<List<Offset>>(const []);

  void extendMaskLine(Offset at) {
    final line = maskLine.value;
    // Closer points would only slow the drawing down.
    if (line.isNotEmpty && (line.last - at).distance < 0.006) return;
    maskLine.value = [...line, at];
  }

  /// Gives [clip], or the area that is being edited, the shape of the drawn line.
  void endMaskLine(Clip clip, Placement place) {
    final line = maskLine.value;
    maskLine.value = const [];
    touch.value = PreviewTouch.mask;
    if (line.length < 8) {
      return _say('Draw all the way around it', NoticeKind.warning);
    }
    final step = max(1, (line.length / 200).ceil());
    final view = Size(timeline.width.toDouble(), timeline.height.toDouble());
    setShape({
      'shape': 'free',
      'points': [
        for (var i = 0; i < line.length; i += step)
          if (place.part(
                Offset(line[i].dx * view.width, line[i].dy * view.height),
                view,
              )
              case final at)
            [at.dx, at.dy],
      ],
    });
  }

  /// The same with something that can be drawn.
  void setMaskShape(Clip clip, DrawTool tool, Placement place) {
    final drawn = Stroke(
      tool: tool,
      points: const [(-0.3, -0.3), (0.3, 0.3)],
    ).lines.first;
    // As parts of a picture that is usually not square.
    final across = place.size.width * timeline.width;
    final down = place.size.height * timeline.height;
    final side = min(across, down);
    setShape({
      'shape': 'free',
      'points': [
        for (final (x, y) in drawn)
          [0.5 + x * side / across, 0.5 + y * side / down],
      ],
    });
  }

  /// Adds words at the playhead and selects them.
  void addText(String words) =>
      _addAbove('text_add', {'text': words, 'startFrame': _frame});

  /// Adds a layer whose grade changes everything below it.
  void addColorLayer() => _addAbove('adjustment_add', {'startFrame': _frame});

  void _addAbove(String command, Map<String, Object?> args) {
    final start = timeline.frameRate.toTicks(_frame);
    final layer = _chosenLayer;
    final result = edit(command, {
      if (layer != null &&
          layer.isFree(start, start + 3 * ticksPerSecond) &&
          commandSpecs[command]!.params.containsKey('trackId'))
        'trackId': layer.id,
      ...args,
    });
    if (result?.createdIds.first case final id?) select(id);
  }

  /// Gives every text on the timeline the style of [text], as one undo step.
  void styleAllText(TextContent text) {
    final style = text.style;
    run([
      for (final track in timeline.tracks)
        if (!track.locked)
          for (final clip in track.clips)
            if (clip.text != null)
              CommandCall('text_set', {
                'timelineId': _timelineId,
                'clipId': clip.id,
                ...style,
              }),
    ]);
  }

  /// Adds the captions of an SRT or WebVTT file.
  Future<void> importSubtitles() async {
    // Phones often do not know the type of these files.
    final file = await openFile();
    if (file == null || _disposed) return;
    try {
      final bytes = await file.readAsBytes();
      if (_disposed) return;
      String source;
      try {
        source = utf8.decode(bytes);
      } on FormatException {
        source = latin1.decode(bytes); // Common in older files.
      }
      addCaptions(parseSubtitles(source));
    } on FileSystemException catch (e) {
      _fail('Could not read ${file.name}: ${e.osError?.message ?? e.message}');
    }
  }

  /// Languages of the phone's own speech model. Empty hides the feature.
  List<String> get speechLanguages => _speechLanguages;
  Stream<double> get speechProgress => _engine.speechProgress;
  Future<void> cancelSpeech() => _engine.cancelSpeech();

  Future<void> loadSpeechLanguages() async {
    try {
      final found = await _engine.speechLanguages();
      if (_disposed) return;
      _speechLanguages = found;
      notifyListeners();
    } on PlatformException {
      // Captions from speech are then not offered.
    }
  }

  /// Adds captions for everything that is said on the timeline.
  Future<void> captionSpeech(
    String language, {
    bool highlightWords = false,
  }) async {
    final spoken = timeline;
    final scene = sceneOf(project, spoken);
    if ((scene['audioClips']! as List).isEmpty) {
      return _say('This timeline has no sound', NoticeKind.info);
    }
    try {
      if (_playing) await _engine.pause();
      final words = await _engine.speech(scene, language);
      if (_disposed || _timelineId != spoken.id) return;
      if (words.isEmpty) return _say('No speech was found', NoticeKind.info);
      final captions = spokenCaptions(words, spoken, language);
      addCaptions([
        for (final c in captions) (start: c.start, end: c.end, text: c.text),
      ], words: highlightWords ? [for (final c in captions) c.words] : null);
    } on PlatformException catch (e) {
      if (e.code != 'cancelled') {
        _fail('Could not create captions: ${e.message}');
      }
    }
  }

  /// Puts captions on a new layer, near the bottom, as one undo step. With
  /// [words], when each of them is said, they light up one after another.
  void addCaptions(List<Caption> captions, {List<List<int>>? words}) {
    final calls = captionCalls(timeline, captions, words: words);
    if (calls.isEmpty) {
      return _say('There are no captions to add', NoticeKind.info);
    }
    final group = randomId();
    final layer = _newLayer(group);
    if (layer == null) return;
    final added = run([for (final c in calls) onTrack(c, layer)], group: group);
    if (added == null) {
      editor.undoGroup(group);
      return _changed();
    }
    run(captionPlaces(timeline, added.createdIds), group: group);
  }

  /// Saves all text on the timeline as an SRT file in Downloads.
  Future<void> exportSubtitles() async {
    try {
      await saveSubtitles(timeline);
      _say(
        'Saved in Downloads, in the folder Single Scene',
        NoticeKind.success,
      );
    } on EditException catch (e) {
      _say(e.message, NoticeKind.info);
    } on PlatformException catch (e) {
      _fail('Could not save: ${e.message}');
    }
  }

  /// The same for any timeline.
  Future<void> saveSubtitles(Timeline timeline) async {
    final captions = [
      for (final track in timeline.tracks)
        if (!track.hidden)
          for (final c in track.clips)
            if (c.text case final text?)
              (start: c.start, end: c.end, text: text.text),
    ]..sort((a, b) => a.start.compareTo(b.start));
    if (captions.isEmpty) {
      throw const EditException('This timeline has no text');
    }
    final name = timeline.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    await _engine.saveText(writeSrt(captions), '$name.srt');
  }

  /// The size of drawn text in parts of the frame, or null until it is known.
  Size? textSize(TextContent text) {
    final aspect = timeline.width / timeline.height;
    final key = '$aspect ${jsonEncode(text.toJson())}';
    if (!_textSizes.containsKey(key)) {
      // Dragging a slider makes many of them.
      if (_textSizes.length > 200) _textSizes.clear();
      _textSizes[key] = null;
      unawaited(
        _engine.measureText(text, project, aspect).then((size) {
          _textSizes[key] = Size(size.$1, size.$2);
          if (!_disposed) notifyListeners();
        }, onError: (Object _) {}),
      );
    }
    return _textSizes[key];
  }

  /// The size of a drawing in parts of the frame.
  Size drawingSize(Drawing drawing) {
    final (x, y) = drawing.reach;
    return Size(2 * x * timeline.height / timeline.width, 2 * y);
  }

  /// Adds a font file and uses it for the selected text.
  Future<void> importFont() async {
    final clip = selected?.$2;
    if (clip?.text == null) return;
    final timelineId = _timelineId;
    // Phones often do not know the type of font files.
    final file = await openFile();
    if (file == null || _disposed) return;
    final name = file.name.replaceAll(RegExp(r'\.\w{1,5}$'), '');
    try {
      await _engine.checkFont(file.path);
      final path = await _store.importFile(
        project.id,
        File(file.path),
        file.name,
      );
      if (_disposed) return;
      final group = randomId();
      final added = run([
        CommandCall('font_add', {
          'name': name.trim().isEmpty ? 'Font' : name,
          'path': path,
        }),
      ], group: group);
      if (added == null) return;
      run([
        CommandCall('text_set', {
          'timelineId': timelineId,
          'clipId': clip!.id,
          'fontId': added.createdIds.single,
          // Most fonts look best as they were made.
          'bold': false,
        }),
      ], group: group);
    } on PlatformException {
      _fail('${file.name} is not a font that Android can use');
    } on FileSystemException catch (e) {
      _fail('Could not save: ${e.osError?.message ?? e.message}');
    }
  }

  // Drawing

  /// What is being drawn, or null. Points are in parts of the frame.
  final sketch = ValueNotifier<List<Stroke>?>(null);
  DrawTool drawTool = DrawTool.pen;
  String drawColor = '#FFCC00';
  static const usualDrawWidth = 0.01;
  double drawWidth = usualDrawWidth;
  bool drawFilled = false;

  void startDrawing() {
    if (_playing) unawaited(_engine.pause());
    select(null);
    touch.value = PreviewTouch.draw;
    sketch.value = const [];
    notifyListeners();
  }

  /// Changes how the next stroke is drawn.
  void setDrawing({DrawTool? tool, String? color, double? width, bool? fill}) {
    drawTool = tool ?? drawTool;
    drawColor = color ?? drawColor;
    drawWidth = width ?? drawWidth;
    drawFilled = fill ?? drawFilled;
    notifyListeners();
  }

  void beginStroke(Offset at) => sketch.value = [
    ...?sketch.value,
    Stroke(
      tool: drawTool,
      points: [(at.dx, at.dy)],
      // A marker lets the picture through.
      color: drawTool == DrawTool.marker
          ? '#80${drawColor.substring(1)}'
          : drawColor,
      width: drawTool == DrawTool.marker ? drawWidth * 3 : drawWidth,
      filled: drawFilled,
    ),
  ];

  void continueStroke(Offset at) {
    final strokes = sketch.value;
    if (strokes == null || strokes.isEmpty) return;
    final last = strokes.last;
    final (x, y) = last.points.last;
    // Points closer than this only make the project larger.
    if ((Offset(x, y) - at).distance < 0.003) return;
    sketch.value = [
      ...strokes.take(strokes.length - 1),
      last.copyWith(
        points: [
          if (last.tool.isShape) last.points.first else ...last.points,
          (at.dx, at.dy),
        ],
      ),
    ];
  }

  /// Takes back a shape that was only touched, which would be invisible.
  void endStroke() {
    final strokes = sketch.value;
    if (strokes == null || strokes.isEmpty) return;
    if (strokes.last.tool.isShape && strokes.last.points.length < 2) {
      undoStroke();
    }
  }

  void undoStroke() {
    final strokes = sketch.value;
    if (strokes == null || strokes.isEmpty) return;
    sketch.value = strokes.sublist(0, strokes.length - 1);
  }

  /// Leaves drawing. The strokes become one clip if they are [kept].
  void stopDrawing({required bool kept}) {
    final strokes = sketch.value;
    sketch.value = null;
    touch.value = PreviewTouch.clip;
    if (kept && strokes != null && strokes.isNotEmpty) {
      addDrawing(strokes);
    } else {
      notifyListeners();
    }
  }

  void addDrawing(List<Stroke> strokes) => _addAbove('drawing_add', {
    'startFrame': _frame,
    'strokes': [for (final s in strokes) s.toJson()],
  });

  /// Adds an emoji as large text, which can then be moved and animated.
  void addEmoji(String emoji) => _addAbove('text_add', {
    'text': emoji,
    'startFrame': _frame,
    'size': 0.16,
    'shadow': false,
    'bold': false,
  });

  /// Adds a shape in the middle of the picture.
  void addShape(DrawTool tool) {
    // Alike in width and height on the screen.
    final x = 0.12 * timeline.height / timeline.width;
    addDrawing([
      Stroke(
        tool: tool,
        points: tool == DrawTool.arrow
            ? [(0.5 - x, 0.5), (0.5 + x, 0.5)]
            : [(0.5 - x, 0.38), (0.5 + x, 0.62)],
        width: 0.015,
        filled: tool.isArea,
      ),
    ]);
  }

  /// Lets the selected drawing appear stroke by stroke, or removes that.
  void drawOn(bool on) {
    final clip = selected?.$2;
    if (clip?.drawing == null) return;
    final first = timeline.frameRate.nearestFrame(clip!.start);
    final length = timeline.frameRate.nearestFrame(clip.duration);
    final second = timeline.frameRate.nearestFrame(ticksPerSecond);
    CommandCall key(int frame, double value) => CommandCall('keyframe_set', {
      'timelineId': _timelineId,
      'clipId': clip.id,
      'property': ClipProp.drawn.name,
      'atFrame': frame,
      'value': value,
    });
    run([
      CommandCall('clip_set', {
        'timelineId': _timelineId,
        'clipId': clip.id,
        ClipProp.drawn.name: 1,
      }),
      if (on) ...[key(first, 0), key(first + min(second, length ~/ 2), 1)],
    ]);
  }

  // Colour

  /// Says how the selected clip's file was recorded, or all videos' files.
  void setLog(CameraLog? log, {bool everywhere = false}) {
    final own = selected?.$2.mediaId;
    run([
      for (final m in project.media)
        if (m.id == own || everywhere && m.kind == MediaKind.video && !m.isHdr)
          CommandCall('media_set_log', {'mediaId': m.id, 'log': ?log?.name}),
    ]);
  }

  /// A place for a new file of this project.
  Future<String> newFile(String ending) => _store.newFile(project.id, ending);

  /// Never disposed, because a closing panel still resets it.
  final touch = ValueNotifier(PreviewTouch.clip);
  Object? _touchOwner;

  /// Lets [panel] say what a touch of the preview does.
  void useTouch(Object panel, PreviewTouch what) {
    _touchOwner = panel;
    touch.value = what;
  }

  /// Goes back to the usual, unless another panel has opened since.
  void releaseTouch(Object panel) {
    if (panel != _touchOwner) return;
    _touchOwner = null;
    touch.value = _choosingArea ? PreviewTouch.mask : PreviewTouch.clip;
  }

  /// Makes sharp what is at [point], a place in the drawn part of the clip.
  Future<void> focusOn(Offset point) async {
    final clip = selected?.$2;
    final depth = project.findings
        .where((f) => f.id == clip?.depthId)
        .firstOrNull;
    if (clip == null || depth == null) return;
    final media = project.mediaById(clip.mediaId);
    try {
      final near = await _engine.depthAt(
        depth.path,
        clip.mediaAt(position.value.clamp(clip.start, clip.end), media) +
            depth.offset,
        ObjectPicker.onPicture(clip, point),
      );
      if (_disposed || selected?.$2.id != clip.id) return;
      setProps({ClipProp.focusAt: near});
    } on PlatformException catch (e) {
      _fail('That did not work: ${e.message}');
    }
  }

  /// Makes the colour at [point] see-through. [point] is a place in the drawn
  /// part of the selected clip, from 0 to 1.
  Future<void> pickKeyColor(Offset point) async {
    final clip = selected?.$2;
    if (clip == null) return;
    final media = project.mediaById(clip.mediaId);
    if (!media.kind.isFile) return;
    final timelineId = _timelineId;
    try {
      final color = await filmedColor(clip, position.value, point);
      if (_disposed || color == null) return;
      run([
        CommandCall('key_set', {
          'timelineId': timelineId,
          'clipId': clip.id,
          'color': color,
        }),
      ]);
    } on PlatformException catch (e) {
      _fail('Could not read the clip: ${e.message}');
    }
  }

  /// The colour at [point] of the drawn part of a clip, from the file itself,
  /// because the preview shows the grade too.
  Future<String?> filmedColor(Clip clip, int at, Offset point) async {
    final media = project.mediaById(clip.mediaId);
    final crop = clip.crop;
    final pixels = await _engine.framePixels(
      media,
      clip.mediaAt(at.clamp(clip.start, clip.end), media),
    );
    if (pixels == null) return null;
    final (r, g, b) = averageAt(
      pixels,
      crop.left + (clip.flipX ? 1 - point.dx : point.dx) * crop.width,
      crop.top + (clip.flipY ? 1 - point.dy : point.dy) * crop.height,
    );
    final hex = (r << 16 | g << 8 | b).toRadixString(16).padLeft(6, '0');
    return '#${hex.toUpperCase()}';
  }

  /// Light and white balance that suit a clip. Empty if it is too plain.
  Future<Map<GradeProp, double>> correctionFor(Clip clip) async {
    final media = project.mediaById(clip.mediaId);
    return autoGrade([
      for (final part in const [0.1, 0.5, 0.9])
        ?await _engine.framePixels(
          media,
          clip.mediaAt(clip.start + (clip.duration * part).round(), media),
        ),
    ]);
  }

  /// Corrects light and white balance from three frames of the clip.
  Future<void> autoCorrect() async {
    final clip = selected?.$2;
    if (clip == null) return;
    final timelineId = _timelineId;
    final media = project.mediaById(clip.mediaId);
    if (!media.kind.isFile) return;
    try {
      final props = await correctionFor(clip);
      if (_disposed) return;
      if (props.isEmpty) {
        return _say('There is too little to go by here', NoticeKind.warning);
      }
      run([
        CommandCall('grade_set', {
          'timelineId': timelineId,
          'clipId': clip.id,
          for (final MapEntry(:key, :value) in props.entries) key.name: value,
        }),
      ]);
    } on PlatformException catch (e) {
      _fail('Could not read the clip: ${e.message}');
    }
  }

  /// The photo that a clip was last matched to, to use it on others too. It is
  /// small, and gone when the project is closed.
  StylePhoto? get stylePhoto => _stylePhoto;
  StylePhoto? _stylePhoto;

  /// Whether a clip is being matched to a photo.
  bool get matching => _matching;
  var _matching = false;

  /// Lets the user choose a photo, from the file browser or the gallery, and
  /// gives the selected clip its light and colours.
  Future<void> matchPhoto({required bool fromFiles}) async {
    final id = selected?.$2.id;
    XFile? file;
    try {
      file = fromFiles
          ? await openFile(
              acceptedTypeGroups: const [
                XTypeGroup(label: 'Photos', mimeTypes: ['image/*']),
              ],
            )
          : await ImagePicker().pickImage(source: ImageSource.gallery);
    } on PlatformException catch (e) {
      return _fail('No photo could be chosen: ${e.message}');
    }
    if (file == null || _disposed) return;
    final StylePhoto photo;
    try {
      photo = await StylePhoto.read(await file.readAsBytes());
    } on Object {
      return _fail('${file.name} is not a photo that can be read');
    }
    // The user may have gone on to another clip meanwhile.
    if (_disposed || selected?.$2.id != id) return;
    await matchStyleOf(photo);
  }

  /// Sets the sliders and wheels of the selected clip so that it looks like
  /// [photo]. What only depends on the clip stays: sharpness, noise, corners,
  /// a table for log footage and which colours are changed.
  Future<void> matchStyleOf(StylePhoto photo) async {
    final clip = selected?.$2;
    if (clip == null || _matching) return;
    final timelineId = _timelineId;
    final media = project.mediaById(clip.mediaId);
    if (!media.kind.isFile) return;
    _matching = true;
    notifyListeners();
    try {
      final grade = await gradeLike(photo, clip, timeline.frameRate);
      if (_disposed) return;
      if (grade == null) {
        return _say(
          'The photo or the clip is too plain to match',
          NoticeKind.warning,
        );
      }
      if (run(gradeCalls(grade, timelineId, clip.id)) != null) {
        _stylePhoto = photo;
      }
    } on PlatformException catch (e) {
      _fail('Could not read the clip: ${e.message}');
    } finally {
      _matching = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// The grade with which [clip] looks like [photo], or null if one of them is
  /// too plain.
  Future<Grade?> gradeLike(StylePhoto photo, Clip clip, FrameRate rate) async {
    final old = clip.grade;
    final lut = old.lut?.first == true ? old.lut : null;
    final frames = [
      for (final picture in await _engine.stills(
        project,
        _pictureOf(
          clip.copyWith(grade: Grade(lut: lut)),
          project.mediaById(clip.mediaId),
          rate,
        ),
        [
          for (final part in const [0.1, 0.5, 0.9])
            rate.nearestFrame((clip.duration * part).round()),
        ],
        longest: 160,
      ))
        await smallPixels(picture),
    ];
    final pixels = photo.pixels;
    final found = await Isolate.run(() => matchStyle(pixels, frames));
    if (found == null) return null;
    var grade = found.withLut(lut).withRange(old.range);
    for (final p in const [
      GradeProp.sharpen,
      GradeProp.denoise,
      GradeProp.vignette,
    ]) {
      grade = grade.withProp(p, old[p]);
    }
    return grade;
  }

  /// A timeline with nothing but the picture of [clip], filling the frame.
  Timeline _pictureOf(Clip clip, MediaItem media, FrameRate rate) => Timeline(
    id: 'alone',
    name: '',
    width: max(16, (media.width * clip.crop.width).round()),
    height: max(16, (media.height * clip.crop.height).round()),
    frameRate: rate,
    tracks: [
      Track(
        id: 'alone',
        kind: TrackKind.video,
        clips: [
          clip.copyWith(
            start: 0,
            props: const {},
            blend: Blend.normal,
            transition: () => null,
            mask: () => null,
            key: () => null,
            steady: () => null,
            onlyPeople: false,
            smooth: false,
            areas: const [],
          ),
        ],
      ),
    ],
  );

  List<Look> get savedLooks => _savedLooks;
  List<SavedTextStyle> get textStyles => _textStyles;

  /// Runs a grade command on the selected clip, or on the area being edited.
  void editGrade(
    String name, [
    Map<String, Object?> args = const {},
    String? group,
  ]) {
    final clip = selected?.$2;
    if (clip == null) return;
    edit(name, {'clipId': clip.id, 'areaId': ?area?.id, ...args}, group: group);
  }

  void applyLook(Grade grade) {
    final clip = edited;
    if (clip == null) return;
    run(lookCalls(grade, _timelineId, clip, areaId: area?.id));
  }

  /// Adds a .cube file and uses it on the selected clip.
  Future<void> importLut() async {
    // Phones do not know the type of .cube files, so any file can be picked.
    final file = await openFile();
    if (file == null || _disposed) return;
    // The picker can replace the ending, for example by ".bin".
    final name = file.name.replaceAll(RegExp(r'\.\w{1,5}$'), '');
    try {
      await _engine.checkLut(file.path);
      final path = await _store.importFile(
        project.id,
        File(file.path),
        file.name,
      );
      if (_disposed) return;
      final group = randomId();
      final added = run([
        CommandCall('lut_add', {
          'name': name.trim().isEmpty ? 'LUT' : name,
          'path': path,
        }),
      ], group: group);
      if (added != null) {
        editGrade('grade_set_lut', {'lutId': added.createdIds.single}, group);
      }
    } on PlatformException catch (e) {
      _fail('Could not read ${file.name}: ${e.message}');
    } on FileSystemException catch (e) {
      _fail('Could not save: ${e.osError?.message ?? e.message}');
    }
  }

  /// Shows the clips without their grades, to compare.
  void showOriginal(bool original) {
    _original = original;
    unawaited(_updatePreview());
  }

  /// Whether the preview is grey where the selected grade changes nothing.
  bool get showRange => _showRange;
  var _showRange = false;
  set showRange(bool on) {
    if (on == _showRange || _disposed) return;
    _showRange = on;
    notifyListeners();
    unawaited(_updatePreview());
  }

  /// Limits the selected grade to the colour at [point] of the frame.
  Future<void> pickRange(Offset point) async {
    final clip = selected?.$2;
    if (clip == null || !_active) return;
    final timelineId = _timelineId;
    final areaId = area?.id;
    // The range is judged before the clip's own grade, so look at that.
    await _engine.setScene(
      sceneOf(project, timeline, ungradedId: areaId ?? clip.id),
      position.value,
    );
    final pixels = await _engine.scopePixels();
    if (_disposed) return;
    if (pixels == null) return _updatePreview();
    final (r, g, b) = averageAt(pixels, point.dx, point.dy);
    final range = ColorRange.around(r / 255, g / 255, b / 255);
    final done = run([
      CommandCall('grade_set_range', {
        'timelineId': timelineId,
        'clipId': clip.id,
        'areaId': ?areaId,
        ...range.toJson(),
      }),
    ]);
    if (done == null) return _updatePreview();
    showRange = true;
  }

  Future<ScopePixels?> scopePixels() => _engine.scopePixels();

  Future<void> _loadToolOrder() async {
    try {
      toolOrder = await _store.loadToolOrder();
      if (!_disposed) notifyListeners();
    } on Object {
      // The usual order is fine.
    }
  }

  Future<void> _loadLooks() async {
    try {
      _savedLooks = await _store.loadLooks();
      if (!_disposed) notifyListeners();
    } on Object {
      _fail('Your saved grades could not be read');
    }
  }

  /// A look with the same name is replaced. Colour tables belong to one
  /// project, so a look leaves them out.
  Future<void> saveLook(Look look) => _changeLooks([
    for (final l in _savedLooks)
      if (l.name != look.name) l,
    Look(look.name, look.grade.withLut(null)),
  ]);

  Future<void> deleteLook(Look look) => _changeLooks([
    for (final l in _savedLooks)
      if (l != look) l,
  ]);

  Future<void> _changeLooks(List<Look> looks) async {
    try {
      await _store.saveLooks(looks);
      _savedLooks = looks;
      if (!_disposed) notifyListeners();
    } on FileSystemException catch (e) {
      _fail('Could not save: ${e.osError?.message ?? e.message}');
    }
  }

  Future<void> _loadTextStyles() async {
    try {
      _textStyles = await _store.loadTextStyles();
      if (!_disposed) notifyListeners();
    } on Object {
      _fail('Your saved text styles could not be read');
    }
  }

  /// Keeps the style of [text] for every project. One with the same name is
  /// replaced.
  Future<void> saveTextStyle(String name, TextContent text) =>
      _changeTextStyles([
        for (final s in _textStyles)
          if (s.name != name) s,
        SavedTextStyle.of(name, text),
      ]);

  Future<void> deleteTextStyle(SavedTextStyle style) => _changeTextStyles([
    for (final s in _textStyles)
      if (s != style) s,
  ]);

  Future<void> _changeTextStyles(List<SavedTextStyle> styles) async {
    try {
      await _store.saveTextStyles(styles);
      _textStyles = styles;
      if (!_disposed) notifyListeners();
    } on FileSystemException catch (e) {
      _fail('Could not save: ${e.osError?.message ?? e.message}');
    }
  }

  /// Removes parts of a clip, as frames from its start.
  void cutOut(Clip clip, List<(int, int)> parts) {
    final first = timeline.frameRate.nearestFrame(clip.start);
    edit('clip_cut_out', {
      'clipId': clip.id,
      'parts': [
        for (final (from, to) in parts) [first + from, first + to],
      ],
      // Pauses are cut to tighten the clip, so it closes up on any track.
      'ripple': true,
    });
  }

  // Several clips at once

  /// The marked clips, or null when only one clip can be selected.
  Set<String>? get marked => _marked;

  /// Starts with the selected clip, if there is one.
  void startMarking() {
    _marked = {?_selectedClipId};
    _selectedClipId = null;
    notifyListeners();
  }

  void stopMarking() {
    _marked = null;
    notifyListeners();
  }

  void toggleMarked(String clipId) {
    final marked = _marked!;
    if (!marked.remove(clipId)) marked.add(clipId);
    notifyListeners();
  }

  /// Runs one command on every marked clip, as one undo step.
  void editMarked(String name, [Map<String, Object?> args = const {}]) {
    final calls = [
      for (final track in timeline.tracks)
        for (final clip in track.clips)
          if (_marked!.contains(clip.id))
            CommandCall(name, {
              'timelineId': _timelineId,
              'clipId': clip.id,
              if (commandSpecs[name]!.params.containsKey('ripple'))
                'ripple': ripples(track),
              if (commandSpecs[name]!.params.containsKey('linked'))
                'linked': _linked,
              ...args,
            }),
    ];
    if (calls.isNotEmpty) run(calls);
  }

  /// How far the marked clips are being dragged, in ticks.
  int get markedShift => _markedShift;
  int _markedShift = 0;

  /// Whether the marked clips can be dragged. Those on the main track cannot,
  /// because they follow one another without gaps.
  bool get canMoveMarked => !timeline.tracks.any(
    (t) =>
        (t.locked || ripples(t)) && t.clips.any((k) => _marked!.contains(k.id)),
  );

  void dragMarked(int ticks) {
    final first = [
      for (final track in timeline.tracks)
        for (final clip in track.clips)
          if (_marked!.contains(clip.id)) clip.start,
    ].reduce(min);
    _markedShift = max(ticks, -first);
    notifyListeners();
  }

  /// Moves the marked clips to where they were dragged, as one undo step.
  void dropMarked() {
    final rate = timeline.frameRate;
    final frames = (_markedShift / rate.ticksPerFrame).round();
    _markedShift = 0;
    if (frames == 0) return notifyListeners();
    run([
      for (final track in timeline.tracks)
        // The clip in front makes room for the next one.
        for (final clip in frames > 0 ? track.clips.reversed : track.clips)
          if (_marked!.contains(clip.id))
            CommandCall('clip_move', {
              'timelineId': _timelineId,
              'clipId': clip.id,
              'startFrame': rate.nearestFrame(clip.start) + frames,
            }),
    ]);
    notifyListeners(); // Also after a refused move.
  }

  // Markers

  /// Marks this moment of the selected clip, or else of the timeline.
  void addMarker() =>
      edit('marker_set', {'atFrame': _frame, 'clipId': ?selected?.$2.id});

  /// Refreshes after a change that did not go through [run], as by the AI.
  void editedOutside() => _changed();

  /// Opens at [position], or where the timeline was left.
  void openTimeline(String id, {int? position}) {
    if (position != null) _positions[id] = position;
    if (id == _timelineId) return;
    _positions[_timelineId] = this.position.value;
    _zooms[_timelineId] = zoom.value;
    _timelineId = id;
    _selectedClipId = null;
    _chosenTrackId = null;
    this.position.value = (_positions[id] ?? 0).clamp(0, timeline.duration);
    zoom.value = _zooms[id] ?? zoom.value;
    unawaited(_engine.pause());
    notifyListeners();
    unawaited(_updatePreview());
  }

  void addTimeline({required bool clone}) {
    final result = clone
        ? edit('timeline_clone', const {})
        : run([
            CommandCall('timeline_create', {
              'name': 'Timeline ${project.timelines.length + 1}',
              'width': timeline.width,
              'height': timeline.height,
              'frameRate': timeline.frameRate.toJson(),
            }),
          ]);
    if (result == null) return;
    // A clone opens at the same moment as the original.
    openTimeline(
      result.createdIds.first,
      position: clone ? position.value : null,
    );
  }

  // Clip settings

  /// The frame on screen. The playhead can be anywhere within it.
  int get _frame => timeline.frameRate.floorFrame(position.value);
  int get _frameStart => timeline.frameRate.toTicks(_frame);

  /// The keyframe at the playhead of what is being edited.
  Keyframe? keyframeHere(ClipProp prop) {
    final clip = edited;
    return clip == null
        ? null
        : keyframeAt(clip, prop, _frameStart, timeline.frameRate);
  }

  /// The area that a change of [prop] is meant for, if any.
  Map<String, Object?> _target(ClipProp prop) => {
    'areaId': ?Area.has(prop) ? area?.id : null,
  };

  /// Changes the selected clip, or the area being edited. A value that moves
  /// gets a keyframe here.
  void setProps(Map<ClipProp, double> values, {String? group}) {
    final clip = edited;
    if (clip == null) return;
    run([
      for (final MapEntry(key: prop, :value) in values.entries)
        if (clip.prop(prop).moves)
          CommandCall('keyframe_set', {
            'timelineId': _timelineId,
            'clipId': clip.id,
            ..._target(prop),
            'property': prop.name,
            'atFrame': _frame,
            'value': value,
          })
        else
          _fixed(clip, prop, value),
    ], group: group);
  }

  CommandCall _fixed(Clip clip, ClipProp prop, double value) {
    final target = _target(prop);
    return CommandCall(target.isEmpty ? 'clip_set' : 'area_set', {
      'timelineId': _timelineId,
      'clipId': clip.id,
      ...target,
      prop.name: value,
    });
  }

  /// Gives [prop] one value at every moment, without keyframes.
  void fixProp(ClipProp prop, double value) {
    final clip = edited;
    if (clip != null) run([_fixed(clip, prop, value)]);
  }

  /// Puts a node on the volume line of [clip], or changes the one there. If
  /// [from] is given, the node there moves to [frame].
  void setVolumeNode(
    Clip clip, {
    int? from,
    required int frame,
    required double value,
    Easing? easing,
    String? group,
  }) {
    final args = {
      'timelineId': _timelineId,
      'clipId': clip.id,
      'property': ClipProp.volume.name,
    };
    final rate = timeline.frameRate;
    final old = from == null || from == frame
        ? null
        : keyframeAt(clip, ClipProp.volume, rate.toTicks(from), rate);
    final way = easing ?? old?.easing;
    run([
      if (old != null)
        CommandCall('keyframe_delete', {...args, 'atFrame': from}),
      CommandCall('keyframe_set', {
        ...args,
        'atFrame': frame,
        'value': value,
        if (way != null) 'easing': way.name,
      }),
    ], group: group);
  }

  /// Gives nodes of the volume line other values. Without a frame it is the
  /// volume of a [clip] that has no nodes.
  void setVolumeNodes(
    Clip clip,
    List<({int? frame, double value})> nodes, {
    String? group,
  }) => run([
    for (final (:frame, :value) in nodes)
      if (frame == null)
        _fixed(clip, ClipProp.volume, value)
      else
        CommandCall('keyframe_set', {
          'timelineId': _timelineId,
          'clipId': clip.id,
          'property': ClipProp.volume.name,
          'atFrame': frame,
          'value': value,
        }),
  ], group: group);

  void removeVolumeNode(Clip clip, int frame) => edit('keyframe_delete', {
    'clipId': clip.id,
    'property': ClipProp.volume.name,
    'atFrame': frame,
  });

  /// Moves a clip so that it starts at [ticks], between its neighbours.
  void slide(Clip clip, int ticks, String group) {
    final rate = timeline.frameRate;
    final frames = rate.nearestFrame(ticks) - rate.nearestFrame(clip.start);
    if (frames == 0) return;
    edit('clip_slide', {'clipId': clip.id, 'frames': frames}, group: group);
  }

  /// Makes every picture on the main track cover the frame or fit inside it,
  /// as after changing the shape. Clips with keyframes for this stay.
  void fitAll({required bool cover}) =>
      run(fitCalls(project, timeline, mainTrack.clips, cover: cover));

  /// Sizes the selected clip so that it covers or fits inside the frame.
  void fit({required bool cover}) {
    final (_, clip) = selected!;
    setProps({
      ClipProp.scale: cover
          ? coverScale(clip, project.mediaById(clip.mediaId), timeline)
          : 1,
      ClipProp.x: 0,
      ClipProp.y: 0,
    }, group: randomId());
  }

  /// The easing that starts at the playhead, or null without a keyframe here.
  Easing? get easingHere =>
      ClipProp.values.map((p) => keyframeHere(p)?.easing).nonNulls.firstOrNull;

  void setEasing(Easing easing) {
    final clip = selected!.$2;
    run([
      for (final prop in ClipProp.values)
        if (keyframeHere(prop) case final key?)
          CommandCall('keyframe_set', {
            'timelineId': _timelineId,
            'clipId': clip.id,
            'property': prop.name,
            'atFrame': _frame,
            'value': key.value,
            'easing': easing.name,
          }),
    ]);
  }

  /// Holds the picture at the playhead for two seconds.
  void freeze() {
    final clip = selected?.$2;
    if (clip == null) return;
    edit('clip_freeze', {'clipId': clip.id, 'atFrame': _frame});
  }

  void toggleKeyframe(ClipProp prop) {
    final clip = edited;
    if (clip == null) return;
    final args = {
      'clipId': clip.id,
      ..._target(prop),
      'property': prop.name,
      'atFrame': _frame,
    };
    if (keyframeHere(prop) != null) {
      edit('keyframe_delete', args);
    } else {
      edit('keyframe_set', {
        ...args,
        'value': clip.valueAt(prop, position.value),
      });
    }
  }

  /// The clip that [split] would cut: the selected one, or the main one. The
  /// playhead stops on the last frame of a clip, so a cut there would only
  /// leave a single frame behind.
  Clip? get _toSplit {
    final at = _frameStart;
    final frame = timeline.frameRate.toTicks(1);
    bool inside(Clip c) => at > c.start && at + frame < c.end;
    final chosen = selected;
    return chosen == null
        ? mainTrack.clips.where(inside).firstOrNull
        : inside(chosen.$2)
        ? chosen.$2
        : null;
  }

  /// Whether the playhead is where a clip can be split.
  bool get canSplit => _toSplit != null;

  /// Cuts the selected clip, or the main clip, at the playhead.
  void split() {
    final clip = _toSplit;
    if (clip == null) {
      return _say(
        'Move the playhead away from the ends of the clip to split it',
        NoticeKind.warning,
      );
    }
    edit('clip_split', {'clipId': clip.id, 'atFrame': _frame});
  }

  bool get snapping => _snapping;
  bool get canPaste => _copied != null;

  /// Whether overlays and audio follow edits of the main track.
  bool get linked => _linked;

  /// Lines on the preview that help to place things.
  bool get guides => _guides;
  void toggleGuides() {
    _guides = !_guides;
    notifyListeners();
  }

  /// Whether positions are shown in frames instead of seconds.
  bool get showsFrames => _showsFrames;
  void toggleFrames() {
    _showsFrames = !_showsFrames;
    notifyListeners();
  }

  void toggleLinked() {
    _linked = !_linked;
    notifyListeners();
  }

  void toggleSnapping() {
    _snapping = !_snapping;
    notifyListeners();
  }

  /// Pulls a position to the playhead or another clip's edge within [reach].
  int snap(int ticks, String clipId, int reach) {
    if (!_snapping) return ticks;
    return snapTo(ticks, [
      0,
      position.value,
      for (final m in timeline.markers) m.at,
      for (final track in timeline.tracks)
        for (final c in track.clips)
          if (c.id != clipId && !(_marked?.contains(c.id) ?? false)) ...[
            c.start,
            c.end,
            ...c.beats(project.mediaById(c.mediaId)),
            for (final (_, at) in c.shownMarkers) at,
          ],
    ], reach);
  }

  /// The timelines that can be shown inside the open one.
  List<Timeline> get nestable => [
    for (final t in project.timelines)
      if (t.duration > 0 && !project.contains(t.id, _timelineId)) t,
  ];

  /// Shows another timeline at the end of the main track, like a video.
  void nest(Timeline other) {
    final added = edit('clip_add', {
      'trackId': mainTrack.id,
      'mediaId': other.id,
    });
    if (added?.createdIds.firstOrNull case final id?) select(id);
  }

  /// The timeline that the selected clip shows, if any.
  Timeline? get selectedNested {
    final id = selected?.$2.mediaId;
    return project.timelines.where((t) => t.id == id).firstOrNull;
  }

  void copy() {
    final clip = selected?.$2;
    if (clip == null) return;
    _copied = (timelineId: _timelineId, clipId: clip.id);
    notifyListeners();
    report('Copied. Select other clips to paste only its adjustments');
  }

  /// The clip that was copied, as it is now, unless it was deleted.
  Clip? get copiedClip => switch (_copied) {
    null => null,
    (:final timelineId, :final clipId) =>
      project.timelines
          .where((t) => t.id == timelineId)
          .expand((t) => t.tracks)
          .expand((t) => t.clips)
          .where((c) => c.id == clipId)
          .firstOrNull,
  };

  /// Gives the selected or the marked clips some adjustments of the copied
  /// one, as one undo step.
  void pasteLook(Set<LookPart> parts) {
    final copied = _copied;
    if (copied == null) return;
    final to = _marked ?? {?_selectedClipId};
    final done = run([
      for (final track in timeline.tracks)
        for (final clip in track.clips)
          if (to.contains(clip.id) && clip.id != copied.clipId)
            CommandCall('clip_paste_look', {
              'timelineId': _timelineId,
              'clipId': clip.id,
              'fromClipId': copied.clipId,
              'fromTimelineId': copied.timelineId,
              for (final part in parts) part.name: true,
            }),
    ]);
    if (done != null) report('Adjustments pasted', NoticeKind.success);
  }

  /// Pastes into the open timeline, which can differ from the copied clip's.
  void paste() {
    final copied = _copied;
    if (copied == null) return;
    final Track from;
    final Clip source;
    try {
      from = project
          .timelineById(copied.timelineId)
          .tracks
          .firstWhere((t) => t.clips.any((c) => c.id == copied.clipId));
      source = from.clips.firstWhere((c) => c.id == copied.clipId);
    } on Object {
      _copied = null;
      notifyListeners();
      return _say('The copied clip no longer exists', NoticeKind.warning);
    }
    final group = randomId();
    final track = from.kind == TrackKind.audio
        ? _audioTrackFor(position.value, source.duration, group: group)
        : _chosenLayer ??
              (source.isBuiltIn
                  ? topTrackWithRoom(
                      timeline,
                      position.value,
                      position.value + source.duration,
                    )
                  : mainTrack);
    // At the closest cut on the main track, so no clip is split by surprise.
    final at = track == mainTrack
        ? snapTo(position.value, [
            0,
            for (final c in mainTrack.clips) c.end,
          ], timeline.duration + 1)
        : track != null && track == _chosenLayer
        ? nextFree(track.clips, position.value, source.duration)
        : position.value;
    final result = run([
      CommandCall('clip_copy', {
        'timelineId': copied.timelineId,
        'clipId': copied.clipId,
        'toTimelineId': _timelineId,
        'toTrackId': track?.id ?? _newLayer(group),
        'startFrame': timeline.frameRate.floorFrame(at),
        'insert': true,
        'linked': _linked,
      }),
    ], group: group);
    if (result != null) select(result.createdIds.single);
  }

  String? _newLayer(String group) => run([
    CommandCall('track_add', {'timelineId': _timelineId, 'kind': 'video'}),
  ], group: group)?.createdIds.single;

  /// Moves the selected clip from the main track to a layer above it.
  void moveToOverlay() {
    final (track, clip) = selected!;
    final layer = timeline.tracks
        .where((t) => t.kind == TrackKind.video && !ripples(t) && !t.locked)
        .where((t) => t.isFree(clip.start, clip.end))
        .firstOrNull;
    moveClip(clip, track, layer, clip.start);
  }

  void moveTimeline(int by) => edit('timeline_reorder', {
    'index': max(0, project.timelines.indexOf(timeline) + by),
  });

  /// The main track has no gaps, so its later clips follow an edit.
  bool ripples(Track track) => track.id == mainTrack.id;

  // Media

  /// Adds videos and photos from the gallery.
  Future<void> importMedia() => _import(_pickMedia);

  static Future<List<PickedFile>> _pickMedia() async =>
      _picked(await ImagePicker().pickMultipleMedia());
  static List<PickedFile> _picked(List<XFile> files) => [
    for (final f in files) PickedFile(f.name, path: f.path),
  ];

  /// Opens the phone's whole camera app, with its log, HDR and lenses. The
  /// small camera that apps can borrow records only 640 by 480 on some phones.
  Future<void> openCamera({required bool video}) async {
    try {
      await _engine.openCamera(video: video);
      _atCamera = true;
    } on PlatformException catch (e) {
      _fail(e.message ?? 'The camera could not be opened');
    }
  }

  var _atCamera = false;

  /// Call when the app is visible again. After the camera it offers the newest
  /// recordings.
  void cameBack() {
    if (!_atCamera) return;
    _atCamera = false;
    unawaited(importMedia());
  }

  /// Android can end the app while the picker is open. This brings back what
  /// was picked.
  Future<void> _recoverMedia() async {
    try {
      final lost = await ImagePicker().retrieveLostData();
      if (lost.files case final files? when files.isNotEmpty && !_disposed) {
        await _import(() async => _picked(files));
      }
    } on Object {
      // Only Android has this.
    }
  }

  /// Names of tools in the order that the user chose.
  List<String> toolOrder = const [];

  Future<void> saveToolOrder(List<String> order) async {
    toolOrder = order;
    notifyListeners();
    try {
      await _store.saveToolOrder(order);
    } on FileSystemException {
      _fail('The order of the tools could not be saved');
    }
  }

  /// Adds videos, photos and audio from the file browser.
  Future<void> importFiles() => _import(
    () => _engine.pickFiles(types: const ['video/*', 'image/*', 'audio/*']),
  );

  Future<void> _import(Future<List<PickedFile>> Function() pick) async {
    if (_importing) return;
    _importing = true;
    notifyListeners();
    try {
      final picked = await pick();
      final failed = <String>[];
      for (final file in picked) {
        if (!await _importOne(file)) failed.add(file.name);
      }
      if (failed.isNotEmpty) _fail('Could not read ${failed.join(', ')}');
    } on PlatformException catch (e) {
      _fail(e.message ?? 'The files could not be opened');
    } on FileSystemException catch (e) {
      _fail('Could not save the media: ${e.osError?.message ?? e.message}');
    } finally {
      _importing = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> _importOne(PickedFile file) async {
    final picked = file.path;
    if (picked == null) return false;
    final facts = await _engine.probe(picked);
    if (facts == null || _disposed) {
      // Only a copy of the user's file.
      await File(picked).delete().then<void>((_) {}, onError: (Object _) {});
      return false;
    }
    final path = await _store.importFile(project.id, File(picked), file.name);
    return _addMedia(facts, path, file.name, position.value);
  }

  /// The chosen audio track or another free one, made if there is none.
  Track _audioTrackFor(int start, int length, {String? group}) {
    final chosen = chosenTrack;
    final free =
        chosen?.kind == TrackKind.audio && chosen!.isFree(start, start + length)
        ? chosen
        : freeAudioTrack(timeline, start, start + length);
    if (free != null) return free;
    final id = run([
      CommandCall('track_add', {'timelineId': _timelineId, 'kind': 'audio'}),
    ], group: group)!.createdIds.single;
    return timeline.tracks.firstWhere((t) => t.id == id);
  }

  /// Sound goes to [at], pictures to the end of the main track, or to [at] if
  /// another layer is chosen.
  /// [part] is the wanted start and length, in ticks. A picture that is to lie
  /// [onTop] gets a layer of its own at [at]. [atEnd] is the end of the main
  /// track, whatever is chosen.
  bool _addMedia(
    MediaFacts facts,
    String path,
    String name,
    int at, {
    (int, int)? part,
    String? address,
    String? author,
    double volume = 1,
    bool onTop = false,
    bool atEnd = false,
  }) {
    final String id;
    try {
      id = editor.addMedia(
        CommandCall('media_add', {
          'kind': facts.kind.name,
          'path': path,
          'name': name,
          if (facts.kind != MediaKind.image) 'durationTicks': facts.duration,
          'width': facts.width,
          'height': facts.height,
          'hasAudio': facts.hasAudio,
          if (facts.isHdr) 'isHdr': true,
          'sourceUrl': ?address,
          'sourceAuthor': ?author,
        }),
      );
    } on EditException catch (e) {
      _say(e.message, NoticeKind.warning);
      return false;
    }
    _changed();
    return _place(
      project.mediaById(id),
      at,
      part: part,
      volume: volume,
      onTop: onTop,
      atEnd: atEnd,
      group: randomId(),
    );
  }

  /// Puts a file of the project on the timeline, as described at [_addMedia].
  bool _place(
    MediaItem facts,
    int at, {
    required String group,
    (int, int)? part,
    double volume = 1,
    bool onTop = false,
    bool atEnd = false,
  }) {
    final sound = facts.kind == MediaKind.audio;
    final rate = timeline.frameRate;
    // The file can be a little shorter than its web page says.
    final from = min(part?.$1 ?? 0, facts.duration - rate.toTicks(1));
    final length = min(part?.$2 ?? facts.duration, facts.duration - from);
    final layer = onTop || atEnd ? null : _chosenLayer;
    final track = sound
        ? _audioTrackFor(at, length, group: group)
        : layer ?? mainTrack;
    final own = onTop && !sound
        ? edit('track_add', {'kind': 'video'}, group: group)?.createdIds.single
        : null;
    final shown = facts.kind == MediaKind.image ? 3 * ticksPerSecond : length;
    final placed = edit('clip_add', {
      'trackId': own ?? track.id,
      'mediaId': facts.id,
      if (sound || own != null)
        'startFrame': rate.floorFrame(at)
      else if (layer != null)
        'startFrame': rate.floorFrame(nextFree(layer.clips, at, shown)),
      if (part != null) ...{
        'sourceInFrame': rate.floorFrame(from),
        'durationFrames': max(1, rate.floorFrame(length)),
      },
    }, group: group);
    if (placed == null) return false;
    if (volume != 1) {
      edit('clip_set', {
        'clipId': placed.createdIds.single,
        'volume': volume,
      }, group: group);
    }
    return true;
  }

  /// Puts [media] of the pool on the timeline, as one undo step: sounds at the
  /// playhead, pictures at the end of the main track, or [onTop] of the
  /// others from the playhead on. Several follow each other.
  bool addFromPool(List<MediaItem> media, {bool onTop = false}) {
    final group = randomId();
    final start = position.value;
    final rate = timeline.frameRate;
    var soundAt = start;
    var pictureAt = start;
    String? layer;
    for (final m in media) {
      final sound = m.kind == MediaKind.audio;
      final length = rate.floorFrame(
        m.kind == MediaKind.image ? 3 * ticksPerSecond : m.duration,
      );
      final bool done;
      if (sound) {
        done = _place(m, soundAt, group: group);
        soundAt += rate.toTicks(length);
      } else if (onTop) {
        layer ??= _newLayer(group);
        done =
            layer != null &&
            edit('clip_add', {
                  'trackId': layer,
                  'mediaId': m.id,
                  'startFrame': rate.floorFrame(pictureAt),
                }, group: group) !=
                null;
        pictureAt += rate.toTicks(length);
      } else {
        done = _place(m, start, atEnd: true, group: group);
      }
      if (!done) {
        // All or nothing.
        if (editor.undoGroup(group)) _changed();
        return false;
      }
    }
    return true;
  }

  /// Takes unused files out of the project. Their storage is free once no undo
  /// step needs them.
  Future<bool> removeFromPool(List<MediaItem> media) async {
    final paths = [
      for (final m in media) ...[
        m.path,
        _store.proxyFile(project.id, m.id).path,
        for (final f in project.findings)
          if (f.mediaId == m.id) f.path,
      ],
    ];
    final removed = run([
      for (final m in media) CommandCall('media_remove', {'mediaId': m.id}),
    ]);
    if (removed == null) return false;
    try {
      await _store.noteRemoved(project.id, paths);
    } on FileSystemException {
      // They only take space for longer.
    }
    return true;
  }

  Future<FileFacts?> fileFactsOf(MediaItem media) async {
    try {
      return await _engine.fileFacts(media.path);
    } on PlatformException {
      return null;
    }
  }

  /// A picture for a card of the pool.
  Future<Uint8List?> poolPicture(MediaItem media) =>
      _poolPictures[media.id] ??= _engine
          .thumbnail(media.path, media.duration ~/ 10, 240)
          .catchError((Object _) => null);
  final _poolPictures = <String, Future<Uint8List?>>{};

  Future<void> pausePreview() => _engine.pause();

  /// Puts a fetched file in the project without placing it, for the AI.
  /// Returns its media id.
  Future<String> keepFound(
    String file, {
    required String title,
    required String address,
    String? author,
    required String group,
  }) async {
    final facts = await _engine.probe(file);
    if (facts == null) {
      throw const EditException('The phone cannot play this file');
    }
    final path = await _store.importFile(
      project.id,
      File(file),
      file.split('/').last,
    );
    return editor.addMedia(
      CommandCall('media_add', {
        'kind': facts.kind.name,
        'path': path,
        'name': title,
        if (facts.kind != MediaKind.image) 'durationTicks': facts.duration,
        'width': facts.width,
        'height': facts.height,
        'hasAudio': facts.hasAudio,
        if (facts.isHdr) 'isHdr': true,
        'sourceUrl': address,
        'sourceAuthor': ?author,
      }),
    );
  }

  // Sound effects

  /// Copies a sound effect of the app to a file that the engine can open.
  Future<File> _effectFile(String name) async {
    final file = File('${Directory.systemTemp.path}/$name.m4a');
    final data = await rootBundle.load('assets/sounds/$name.m4a');
    return file.writeAsBytes(Uint8List.sublistView(data));
  }

  /// Plays a file on its own.
  Future<void> listen(String path, {int from = 0}) async {
    if (_playing) await _engine.pause();
    await _engine.listen(path, from: from);
  }

  /// How loud a file is, or null if that cannot be measured.
  Future<Uint8List?> peaksOf(String path) async {
    try {
      return await _engine.waveform(path);
    } on PlatformException {
      return null;
    }
  }

  Playlists get playlists => _store.playlists;

  /// What is in a file, or null if the phone cannot play it.
  Future<MediaFacts?> factsOf(String path) => _engine.probe(path);

  /// Adds a part of a sound or video from the internet. Sounds start [at] a
  /// moment or the playhead. Videos go to the end of the main track or, if they
  /// are to lie [onTop], to a layer of their own.
  Future<bool> addFoundSound(
    String file, {
    required String title,
    required String address,
    required int from,
    required int length,
    String? author,
    int? at,
    double volume = 1,
    bool onTop = false,
  }) async {
    at ??= position.value;
    try {
      final facts = await _engine.probe(file);
      if (facts == null || _disposed) return false;
      final path = await _store.importFile(
        project.id,
        File(file),
        file.split('/').last,
      );
      // Measured already, while the part was chosen.
      final peaks = File('$file.peaks');
      if (peaks.existsSync()) peaks.renameSync('$path.peaks');
      return !_disposed &&
          _addMedia(
            facts,
            path,
            title,
            at,
            part: (from, length),
            address: address,
            author: author,
            volume: volume,
            onTop: onTop,
          );
    } on PlatformException catch (e) {
      _fail('Could not add the sound: ${e.message}');
    } on FileSystemException catch (e) {
      _fail('Could not save: ${e.osError?.message ?? e.message}');
    }
    return false;
  }

  /// Adds a photo from the internet: [onTop] on a layer of its own at the
  /// playhead, otherwise at the end of the main track.
  Future<bool> addFoundPhoto(
    String file, {
    required String title,
    required String address,
    required bool onTop,
    String? author,
  }) async {
    final at = position.value;
    try {
      final facts = await _engine.probe(file);
      if (facts == null || _disposed) return false;
      final path = await _store.importFile(
        project.id,
        File(file),
        file.split('/').last,
      );
      return !_disposed &&
          _addMedia(
            facts,
            path,
            title,
            at,
            address: address,
            author: author,
            onTop: onTop,
            atEnd: !onTop,
          );
    } on PlatformException catch (e) {
      _fail('Could not add the photo: ${e.message}');
    } on FileSystemException catch (e) {
      _fail('Could not save: ${e.osError?.message ?? e.message}');
    }
    return false;
  }

  Future<void> listenToEffect(String name) async {
    try {
      await listen((await _effectFile(name)).path);
    } on PlatformException catch (e) {
      _fail('Could not play: ${e.message}');
    } on FileSystemException catch (e) {
      _fail('Could not play: ${e.osError?.message ?? e.message}');
    }
  }

  Future<void> stopListening() => _engine.stopListening();

  /// Adds a sound effect of the app at the playhead.
  Future<void> addEffect(String name, String title) async {
    final at = position.value;
    try {
      final file = await _effectFile(name);
      final facts = await _engine.probe(file.path);
      if (facts == null || _disposed) return;
      final path = await _store.importFile(project.id, file, '$name.m4a');
      if (!_disposed) _addMedia(facts, path, title, at);
    } on PlatformException catch (e) {
      _fail('Could not add the sound: ${e.message}');
    } on FileSystemException catch (e) {
      _fail('Could not save: ${e.osError?.message ?? e.message}');
    }
  }

  /// Adds a sound effect to any timeline, for the AI. Returns the clip's id.
  Future<String> placeEffect(
    String timelineId,
    String name,
    int frame, {
    required String title,
    required double volume,
    required String group,
  }) async {
    final file = await _effectFile(name);
    final facts = (await _engine.probe(file.path))!;
    String apply(String command, Map<String, Object?> args) => editor
        .apply([CommandCall(command, args)], group: group, label: 'AI edit')
        .createdIds
        .single;
    final known = project.media
        .where((m) => m.name == title && m.duration == facts.duration)
        .firstOrNull;
    final media =
        known?.id ??
        apply('media_add', {
          'kind': facts.kind.name,
          'path': await _store.importFile(project.id, file, '$name.m4a'),
          'name': title,
          'durationTicks': facts.duration,
          'hasAudio': true,
        });
    final target = project.timelineById(timelineId);
    final start = target.frameRate.toTicks(frame);
    final clip = apply('clip_add', {
      'timelineId': timelineId,
      'trackId':
          freeAudioTrack(target, start, start + facts.duration)?.id ??
          apply('track_add', {'timelineId': timelineId, 'kind': 'audio'}),
      'mediaId': media,
      'startFrame': frame,
    });
    if (volume != 1) {
      editor.apply(
        [
          CommandCall('clip_set', {
            'timelineId': timelineId,
            'clipId': clip,
            'volume': volume,
          }),
        ],
        group: group,
        label: 'AI edit',
      );
    }
    return clip;
  }

  // Voice-over

  /// Records from the playhead while the timeline plays silently.
  Future<void> startVoice() async {
    if (recording) return;
    try {
      if (_playing) await _engine.pause();
      if (!await _engine.startVoice()) {
        return _say(
          'Allow the microphone to record a voice-over',
          NoticeKind.warning,
        );
      }
      _recordingFrom = position.value;
      notifyListeners();
      await _updatePreview();
      if (position.value < timeline.duration) await _engine.play();
    } on PlatformException catch (e) {
      _fail('Could not record: ${e.message}');
    }
  }

  Future<void> stopVoice() async {
    final from = _recordingFrom;
    if (from == null) return;
    _recordingFrom = null;
    notifyListeners();
    try {
      await _engine.pause();
      final file = await _engine.stopVoice();
      final facts = file == null ? null : await _engine.probe(file);
      if (facts == null) return _say('Nothing was recorded', NoticeKind.info);
      final path = await _store.importFile(
        project.id,
        File(file!),
        'voice.m4a',
      );
      if (!_disposed) _addMedia(facts, path, 'Voice-over', from);
    } on PlatformException catch (e) {
      _fail('Could not record: ${e.message}');
    } on FileSystemException catch (e) {
      _fail('Could not save: ${e.osError?.message ?? e.message}');
    } finally {
      if (!_disposed) await _updatePreview();
    }
  }

  /// The loudness of [media], or null while it is being measured.
  Uint8List? waveform(MediaItem media) {
    if (!media.kind.isFile) return null;
    if (!_waveforms.containsKey(media.id)) {
      _waveforms[media.id] = null;
      unawaited(
        _engine.waveform(media.path).then((peaks) {
          _waveforms[media.id] = peaks;
          if (!_disposed) notifyListeners();
        }, onError: (Object _) {}),
      );
    }
    return _waveforms[media.id];
  }

  /// Marks the beat of the selected clip's music, so other clips snap to it.
  Future<void> markBeats() async {
    final media = _selectedSound;
    if (media == null || _listening) return;
    _listening = true;
    notifyListeners();
    try {
      final beats = await beatsIn(media);
      if (_disposed) return;
      if (beats.isEmpty) {
        return _say('No steady beat was found', NoticeKind.info);
      }
      _setBeats(media, beats);
    } on PlatformException catch (e) {
      _fail('Could not read the sound: ${e.message}');
    } finally {
      _listening = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// The beats of music, in seconds. Empty if there is no steady one.
  Future<List<double>> beatsIn(MediaItem media) async =>
      compute(findBeats, await _engine.onsets(media.path));

  /// The volume at which a clip is as loud as others, or null if it is silent.
  /// It can be more than the app allows.
  Future<double?> usualVolume(Clip clip) async {
    final media = project.mediaById(clip.mediaId);
    final from = clip.mediaAt(clip.start, media);
    final until = clip.mediaAt(clip.end, media);
    final loudness = await _engine.loudness(
      media.path,
      max(0, min(from, until)),
      max(from, until),
    );
    return loudness == null
        ? null
        : pow(10, (_targetLoudness - loudness) / 20).toDouble();
  }

  /// Loudness that phones and video sites play without turning it down.
  static const _targetLoudness = -14.0;

  /// Sets the selected clip's volume so that it sounds as loud as others that
  /// were matched.
  Future<void> matchLoudness() async {
    final media = _selectedSound;
    if (media == null || _listening) return;
    final clip = selected!.$2;
    final timelineId = _timelineId;
    _listening = true;
    notifyListeners();
    try {
      final volume = await usualVolume(clip);
      if (_disposed) return;
      if (volume == null) return _say('This part is silent', NoticeKind.info);
      run([
        CommandCall('clip_set', {
          'timelineId': timelineId,
          'clipId': clip.id,
          'volume': min(volume, ClipProp.volume.max),
        }),
      ]);
      if (volume > ClipProp.volume.max) {
        _say(
          'This is very quiet, so it is as loud as it can be',
          NoticeKind.info,
        );
      }
    } on PlatformException catch (e) {
      _fail('Could not read the sound: ${e.message}');
    } finally {
      _listening = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Starts to remove steady noise from the selected clip.
  Future<void> cleanSound() async {
    final media = _selectedSound;
    if (media == null || _listening) return;
    final clip = selected!.$2;
    final timelineId = _timelineId;
    _listening = true;
    notifyListeners();
    try {
      await _engine.findNoise(media.path);
      if (_disposed) return;
      run([
        CommandCall('clip_set', {
          'timelineId': timelineId,
          'clipId': clip.id,
          ClipProp.sndClean.name: 0.8,
        }),
      ]);
    } on PlatformException catch (e) {
      _fail('Could not read the sound: ${e.message}');
    } finally {
      _listening = false;
      if (!_disposed) notifyListeners();
    }
  }

  void clearBeats() {
    final media = _selectedSound;
    if (media != null) _setBeats(media, const []);
  }

  void _setBeats(MediaItem media, List<double> seconds) => run([
    CommandCall('media_set_beats', {'mediaId': media.id, 'seconds': seconds}),
  ]);

  /// The selected clip's media, if it can be heard.
  MediaItem? get _selectedSound {
    final clip = selected?.$2;
    if (clip == null || clip.freezeAt != null) return null;
    final media = project.mediaById(clip.mediaId);
    return media.hasAudio && media.kind.isFile ? media : null;
  }

  /// Whether the selected clip has sound.
  bool get selectedSounds => _selectedSound != null;

  bool get selectedHasBeats => _selectedSound?.beats.isNotEmpty ?? false;

  Future<Uint8List?> thumbnail(MediaItem media, int ticks) {
    final second = ticks ~/ ticksPerSecond;
    return _thumbnails[(media.id, second)] ??= _engine
        .thumbnail(media.path, second * ticksPerSecond, 96)
        .catchError((Object _) => null);
  }

  // Saving

  /// Writes unsaved changes now.
  Future<void> flush() {
    _saveTimer?.cancel();
    return _saving = _saving.then((_) async {
      final current = project;
      if (identical(current, _saved)) return;
      try {
        await _store.save(current);
        _saved = current;
      } on FileSystemException catch (e) {
        _fail('Could not save: ${e.osError?.message ?? e.message}');
      }
    });
  }

  /// Undo steps are large, so they are saved only when leaving the editor.
  Future<void> _saveHistory() async {
    if (_historyRevision == editor.revision) return;
    final revision = editor.revision;
    try {
      await _store.saveHistory(project.id, editor.historyToJson());
      _historyRevision = revision;
    } on FileSystemException {
      // The project itself is saved, and reports its own errors.
    }
  }

  /// Brings back the undo steps of the last session.
  Future<void> restoreHistory() async {
    unawaited(_loadLooks());
    unawaited(_loadTextStyles());
    unawaited(_loadToolOrder());
    unawaited(proxies.load());
    unawaited(models.check());
    unawaited(_recoverMedia());
    final history = await _store.loadHistory(project.id);
    if (_disposed) return;
    if (history != null &&
        editor.revision == 0 &&
        editor.restoreHistory(history)) {
      notifyListeners();
    }
    await _store.deleteRemoved(project.id);
  }

  @override
  void dispose() {
    _disposed = true;
    proxies.dispose();
    objects.dispose();
    models.dispose();
    exports.dispose();
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    // Another project may have opened the preview meanwhile.
    if (_active) unawaited(_engine.closePreview());
    unawaited(flush().then((_) => _saveHistory()));
    unawaited(_messages.close());
    position.dispose();
    zoom.dispose();
    trackSize.dispose();
    scope.dispose();
    sketch.dispose();
    super.dispose();
  }
}
