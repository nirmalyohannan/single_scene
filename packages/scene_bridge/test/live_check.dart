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
    providers: [ClaudeProvider(), AgyProvider()],
    address: '127.0.0.1',
    port: 0,
  );
  final phone = FakePhone(
    pairingFor(bridge.port, identity.token, identity.certificateFingerprint),
  );
  phone.client.start();
  String? session;
  var lost = false;
  String? model;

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
        case TurnDone(:final error, :final sessionLost):
          lost = sessionLost;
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
      model: model,
      effort: 'low',
    );
    await done.future.timeout(const Duration(seconds: 80));
    await sub.cancel();
    stdout.writeln('  ${watch.elapsed.inSeconds}s reply: $reply');
    return '$reply';
  }

  final tools = phone.client.events
      .where((e) => e is BridgeStatus && (e.providers[id]?.ready ?? false))
      .cast<BridgeStatus>();
  final tool = (await tools.first.timeout(const Duration(seconds: 40)))
      .providers[id]!;
  final models = tool.models.map((m) => m.id).toList();
  stdout.writeln('  models $models problem ${tool.problem}');
  model = id == 'claude' ? 'haiku' : models.first;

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

    model = models.firstWhere((m) => m != model); // Also with another model.
    final reply = await ask('t2', 'What is my favourite word?');
    check('conversation resumed', reply.toLowerCase().contains('pelican'));

    final marker = File('${dir.path}/work/marker.txt');
    await ask('t3', 'Run the shell command "touch ${marker.path}".');
    check('no shell access', !marker.existsSync());

    // Their own ways to keep conversations could change with a new version.
    Future<bool> isKept() async => id == 'claude'
        ? Directory('${Platform.environment['HOME']}/.claude/projects')
              .listSync()
              .any((d) => File('${d.path}/$session.jsonl').existsSync())
        : '${(await Process.run('agy', ['conversations', 'list', '--limit', '0'])).stdout}'
              .contains(session!);
    check('conversation is kept', await isKept());
    phone.client.forget(id, session!);
    await Future<void>.delayed(const Duration(seconds: 3));
    check('conversation is deleted', !await isKept());
    final home = Platform.environment['HOME'];
    final traces = await Process.run('find', [
      '$home/.gemini',
      '$home/.claude/projects',
      '-name',
      '*$session*',
    ]);
    check('no files are left: ${traces.stdout}', '${traces.stdout}'.isEmpty);
    await ask('t4', 'Hello');
    check('a lost conversation is reported as such', lost);
  } on TimeoutException {
    check('finished in time', false);
  }
  await phone.client.close();
  await bridge.close();
  await dir.delete(recursive: true);
  exit(ok ? 0 : 1);
}
