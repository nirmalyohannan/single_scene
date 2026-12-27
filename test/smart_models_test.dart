import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/smart/smart_models.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late HttpServer server;
  late SmartModels models;
  late void Function(HttpRequest) answer;

  setUp(() async {
    HttpOverrides.global = null; // The tests' own one refuses everything.
    dir = await Directory.systemTemp.createTemp('models_test');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) => answer(r));
    models = SmartModels(
      Directory('${dir.path}/models'),
      MediaEngine(),
      addressOf: (f) => Uri.parse('http://127.0.0.1:${server.port}/${f.name}'),
    );
  });
  tearDown(() async {
    models.dispose();
    SmartModels.forget();
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  Matcher says(String words) => throwsA(
    isA<FormatException>().having((e) => e.message, 'message', contains(words)),
  );

  test('every model has an exact address and parts inside of its file', () {
    for (final m in SmartModel.values.expand((m) => m.files)) {
      expect(m.address.isScheme('https'), isTrue);
      expect(m.address.path, matches(RegExp('/resolve/[0-9a-f]{40}/')));
      expect(m.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
      for (final p in m.parts) {
        expect(p.start + p.length, lessThanOrEqualTo(m.bytes));
      }
      for (final at in m.changes.keys) {
        expect(at + 4, lessThan(m.bytes));
      }
    }
  });

  test('a wrong or damaged download is thrown away', () async {
    answer = (r) => r.response
      ..statusCode = 404
      ..close();
    await expectLater(models.download(SmartModel.depth), says('404'));
    late HttpHeaders asked;
    answer = (r) {
      asked = r.headers;
      r.response
        ..add([1, 2, 3])
        ..close();
    };
    await expectLater(models.download(SmartModel.depth), says('damaged'));
    expect(asked.value('user-agent'), 'Dart');
    expect(models.has(SmartModel.depth), isFalse);
    expect(models.loading, isNull);
    expect(models.folder.listSync(), isEmpty);
  });

  test('a download can be stopped', () async {
    answer = (r) => r.response
      ..bufferOutput = false
      ..contentLength = SmartModel.depth.bytes
      ..add(List.filled(1000000, 0));
    final done = models.download(SmartModel.depth);
    while (models.part == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    models.cancel();
    expect(await done, isFalse);
    expect(models.folder.listSync(), isEmpty);
  });

  test('phones that cannot run models are asked only once', () async {
    var asked = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('single_scene/engine'),
      (call) async {
        asked++;
        throw PlatformException(code: 'failed');
      },
    );
    await models.check();
    await models.check();
    expect(models.possible, isFalse);
    expect(asked, 1);
  });
}
