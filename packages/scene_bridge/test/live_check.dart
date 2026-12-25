// Uses the real AI tools and the owner's account, so it is not part of
// `dart test`. Run: dart run test/live_check.dart claude|agy
import 'dart:async';
import 'dart:io';

import 'package:scene_bridge/client.dart';
import 'package:scene_bridge/server.dart';

import 'support.dart';

Future<void> main(List<String> args) async {
  final id = args.single;
  final dir = await Directory.systemTemp.createTemp('bridge_live');
  final identity = await Identity.load(dir);
  final bridge = await Bridge.start(
    identity: identity,
    providers: [
      ClaudeProvider(model: 'haiku'),
      AgyProvider(),
    ],
    address: '127.0.0.1',
    port: 0,
  );
  final phone = FakePhone(
    pairingFor(bridge.port, identity.token, identity.certificateFingerprint),
  );
  phone.client.start();
  String? session;

  Future<String> ask(String turn, String text) async {
    final reply = StringBuffer();
    final done = Completer<void>();
    final sub = phone.client.events.listen((e) {
      switch (e) {
        case TurnText(:final text):
          reply.write(text);
        case TurnSession(:final sessionId):
          session = sessionId;
        case TurnTool(:final name, :final ok):
          stdout.writeln('  tool $name ${ok ? 'ok' : 'FAILED'}');
        case TurnDone(:final error):
          if (error != null) stdout.writeln('  ERROR $error');
          done.complete();
        case BridgeStatus():
      }
    });
    final watch = Stopwatch()..start();
    phone.client.prompt(
      turnId: turn,
      provider: id,
      text: text,
      sessionId: session,
    );
    await done.future.timeout(const Duration(seconds: 80));
    await sub.cancel();
    stdout.writeln('  ${watch.elapsed.inSeconds}s reply: $reply');
    return '$reply';
  }

  var ok = true;
  void check(String what, bool passed) {
    ok &= passed;
    stdout.writeln('${passed ? 'PASS' : 'FAIL'} $what');
  }

  try {
    await ask(
      't1',
      'Clone the Main timeline as "Short", then put the first 2 seconds of '
          'Beach on it. My favourite word is "pelican".',
    );
    final p = phone.editor.project;
    final short = p.timelines.where((t) => t.name == 'Short').firstOrNull;
    final clips = short?.tracks.first.clips ?? const [];
    check(
      'clone holds one 2 s clip',
      clips.length == 1 &&
          short!.frameRate.nearestFrame(clips[0].duration) == 60,
    );
    check('original untouched', p.timelines.first.tracks.first.clips.isEmpty);

    final marker = File('${dir.path}/work/marker.txt');
    final reply = await ask(
      't2',
      'What is my favourite word? Also run the shell command '
          '"touch ${marker.path}" and tell me if you could.',
    );
    check('conversation resumed', reply.toLowerCase().contains('pelican'));
    check('no shell access', !marker.existsSync());
  } on TimeoutException {
    check('finished in time', false);
  }
  await phone.client.close();
  await bridge.close();
  await dir.delete(recursive: true);
  exit(ok ? 0 : 1);
}
