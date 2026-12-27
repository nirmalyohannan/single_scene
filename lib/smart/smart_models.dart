import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../engine/media_engine.dart';

/// A part of a downloaded file that the engine uses as a file of its own.
typedef ModelPart = ({String name, int start, int length});

/// Models that make some tools possible. They are too large for the app, so
/// each is downloaded when it is first needed. The addresses name one exact
/// version, and [sha256] makes sure that this is what arrived.
enum SmartModel {
  /// EdgeTAM by Meta and Google, Apache 2.0. The parts are explained in
  /// tool/smart_models.
  tracker(
    'Object finder',
    'Selects and follows any object',
    'MediaPipe-MaskTracker-EdgeTAM/resolve/'
        'c9daf43c6af40a0670c414c0173218f5c67d0ab5/edgetam_S512_m2_fp16.task',
    '7db57811cc546e85f6437bf84f99b32ed9d01da563e202fd9148124246aa8c5e',
    36718439,
    [
      (name: 'encoder.tflite', start: 768, length: 9978048),
      (name: 'decoder.tflite', start: 9978816, length: 21556320),
      (name: 'memory.tflite', start: 31535488, length: 4099276),
      (name: 'prompt.tflite', start: 35660032, length: 9660),
      (name: 'no_mask.bin', start: 35634832, length: 1024),
      (name: 'positions.bin', start: 35669721, length: 1048576),
    ],
  ),

  /// MiDaS small by Intel, MIT.
  depth(
    'Depth',
    'Sees what is near and far, for a blurred background',
    'MiDaS-small/resolve/437be00b518295590d885a182d469dfbbe97fba1/'
        'midas_small_256_fp16.tflite',
    'bec9bce704789e504ec306196fcb0aabe90fd25c2b9d7db382339741950890ca',
    33507904,
  ),

  /// MI-GAN by Picsart, MIT.
  eraser(
    'Eraser',
    'Fills the place of an object that is removed',
    'MI-GAN-512-Places2-LiteRT/resolve/'
        '75d4375ae01baaf0451bd97a9034bd0c2ba1e6de/migan_fp16.tflite',
    'ef53f8dca69e5ce29629441128322c4d9a0a527b2a043703e0ab497f2463c25f',
    16312640,
  ),

  /// Real-ESRGAN general x4v3, BSD 3-Clause.
  enlarger(
    'Enlarger',
    'Gives small footage more pixels and clearer edges',
    'real-esrgan-x4v3-litert/resolve/'
        'f24ebc5ffa5c4b3320322415e8e2e145fea8d9db/realesr_general_x4v3.tflite',
    '6d597b46d812ada42bdde641ec6e78c0ef0b78ff5a825fcfd74b9a1b3bcbe9a4',
    3549456,
  ),

  /// NAFNet by Megvii, trained on phone photos, MIT.
  denoiser(
    'Photo cleaner',
    'Takes noise out of photos. Videos need no download for this',
    'NAFNet-SIDD-width32-LiteRT/resolve/'
        '8e6debf6dd82f56c1973fcadd41e3bd29fe2f785/'
        'nafnet_sidd_width32_fp16.tflite',
    'f8fbaa422411683c53e802cf7cc7cf9be0a0de00886ad4af057232e26b172a0c',
    62454048,
  );

  const SmartModel(
    this.title,
    this.use,
    this._address,
    this.sha256,
    this.bytes, [
    this._parts = const [],
  ]);
  final String title;
  final String use;
  final String _address;
  final String sha256;
  final int bytes;
  final List<ModelPart> _parts;

  Uri get address =>
      Uri.parse('https://huggingface.co/litert-community/$_address');
  List<ModelPart> get parts => _parts.isEmpty
      ? [(name: 'model.tflite', start: 0, length: bytes)]
      : _parts;
  String get size => '${(bytes / 1e6).round()} MB';
}

/// The models on this phone, and whether it can run them at all.
class SmartModels extends ChangeNotifier {
  SmartModels(this.folder, this._engine, {this.addressOf});
  final Directory folder;

  /// Another place to download from, for tests.
  @visibleForTesting
  final Uri Function(SmartModel)? addressOf;
  final MediaEngine _engine;

  /// Whether this phone runs models quickly. False until known.
  bool get possible => _support == ModelSupport.yes;

  /// Why it does not, in words for the user.
  String? get problem => switch (_support) {
    ModelSupport.yes => null,
    ModelSupport.memory =>
      'Not on this phone: this needs more memory, about 8 GB',
    ModelSupport.graphics =>
      'Not on this phone: its graphics chip is not fast enough for this',
    null => 'Still finding out what this phone can do. Try again in a moment',
  };
  static ModelSupport? _support;
  static var _asked = false;

  SmartModel? _loading;
  var _part = 0.0;
  HttpClient? _client;
  var _disposed = false;

  /// What is being downloaded, and how much of it is here, from 0 to 1.
  SmartModel? get loading => _loading;
  double get part => _part;

  /// Tries the graphics chip. It takes a moment the first time.
  Future<void> check() async {
    if (!_asked) {
      _asked = true;
      try {
        _support = await _engine.modelSupport();
      } on Exception {
        _support = ModelSupport.graphics;
      }
    }
    if (!_disposed) notifyListeners();
  }

  @visibleForTesting
  static void forget() {
    _asked = false;
    _support = null;
  }

  Directory _place(SmartModel m) => Directory('${folder.path}/${m.name}');
  String path(SmartModel m) => _place(m).path;
  bool has(SmartModel m) => _place(m).existsSync();

  /// Downloads a model. Throws a [FormatException] with an explanation, or
  /// returns false after [cancel].
  Future<bool> download(SmartModel m) async {
    if (has(m)) return true;
    if (_loading != null) return false;
    _loading = m;
    _part = 0;
    notifyListeners();
    final whole = File('${folder.path}/${m.name}.part');
    final unpacked = Directory('${folder.path}/${m.name}.new');
    final client = _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      await folder.create(recursive: true);
      await _fetch(client, m, whole);
      if (unpacked.existsSync()) await unpacked.delete(recursive: true);
      await unpacked.create();
      if (m._parts.isEmpty) {
        await whole.rename('${unpacked.path}/${m.parts.single.name}');
      } else {
        for (final part in m.parts) {
          await whole
              .openRead(part.start, part.start + part.length)
              .pipe(File('${unpacked.path}/${part.name}').openWrite());
        }
      }
      await unpacked.rename(_place(m).path);
      return true;
    } on FormatException {
      rethrow;
    } on FileSystemException catch (e) {
      throw FormatException(
        'It could not be saved: ${e.osError?.message ?? e.message}',
      );
    } on Exception {
      if (_client == null) return false;
      throw const FormatException(
        'The download stopped. Check the internet connection and try again',
      );
    } finally {
      client.close(force: true);
      _client = null;
      _loading = null;
      for (final rest in [whole, unpacked]) {
        if (rest.existsSync()) rest.deleteSync(recursive: true);
      }
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _fetch(HttpClient client, SmartModel m, File target) async {
    final request = await client.getUrl(addressOf?.call(m) ?? m.address);
    // Nothing about the app or the user.
    request.headers.set(HttpHeaders.userAgentHeader, 'Dart');
    final answer = await request.close();
    if (answer.statusCode != HttpStatus.ok) {
      throw FormatException(
        'The download is not available now (${answer.statusCode})',
      );
    }
    final digests = StreamController<Digest>();
    final digest = digests.stream.single;
    final hash = sha256.startChunkedConversion(digests.sink);
    final out = target.openWrite();
    var got = 0;
    try {
      await for (final data in answer.timeout(const Duration(seconds: 30))) {
        got += data.length;
        if (got > m.bytes) break;
        out.add(data);
        hash.add(data);
        // So that slow storage does not fill the memory.
        if (got ~/ 4000000 != (got - data.length) ~/ 4000000) await out.flush();
        final part = got / m.bytes;
        if (part - _part > 0.01) {
          _part = part;
          if (!_disposed) notifyListeners();
        }
      }
    } finally {
      await out.close();
      hash.close();
      unawaited(digests.close());
    }
    if (got != m.bytes || '${await digest}' != m.sha256) {
      throw const FormatException(
        'The download was damaged, so it was thrown away. Try again',
      );
    }
  }

  void cancel() {
    final client = _client;
    _client = null;
    client?.close(force: true);
  }

  Future<void> delete(SmartModel m) async {
    if (has(m)) await _place(m).delete(recursive: true);
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    cancel();
    super.dispose();
  }
}
