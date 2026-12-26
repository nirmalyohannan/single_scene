// A bridge whose "AI" renames the open timeline every 2 seconds, to check that
// the app keeps working in the background. Uses no AI account.
// Run: dart run test/endurance.dart <seconds> <host the phone can reach>
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:scene_bridge/client.dart';
import 'package:scene_bridge/server.dart';

class _Clockwork implements AgentProvider {
  _Clockwork(this.seconds);
  final int seconds;

  @override
  String get id => 'clockwork';
  @override
  String get label => 'Clockwork test';
  @override
  Future<bool> isInstalled() async => true;
  @override
  Future<List<AiModel>> models() async => const [];
  @override
  Future<void> forget(String sessionId, Directory workDir) async {}

  @override
  Future<void> tidy(Directory workDir) async {}
  @override
  Stream<AgentEvent> run(AgentRequest r) async* {
    final timeline = RegExp(r'\(id (\w+)\)').firstMatch(r.prompt)![1]!;
    final http = HttpClient();
    var failed = 0;
    var slowest = Duration.zero;
    final count = seconds ~/ 2;
    for (var i = 1; i <= count; i++) {
      final watch = Stopwatch()..start();
      final request = await http.postUrl(r.mcpUrl);
      request.headers.set('authorization', 'Bearer ${r.mcpToken}');
      request.write(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': i,
          'method': 'tools/call',
          'params': {
            'name': 'timeline_rename',
            'arguments': {'timelineId': timeline, 'name': 'Edit $i'},
          },
        }),
      );
      final body = await (await request.close()).transform(utf8.decoder).join();
      final ok =
          ((jsonDecode(body) as Map)['result'] as Map)['isError'] != true;
      if (!ok) failed++;
      if (watch.elapsed > slowest) slowest = watch.elapsed;
      stdout.writeln('$i ${ok ? 'ok' : 'FAILED $body'}');
      await Future<void>.delayed(const Duration(seconds: 2) - watch.elapsed);
    }
    http.close();
    final summary =
        '$count edits, $failed failed, slowest ${slowest.inMilliseconds} ms';
    stdout.writeln('DONE $summary');
    yield AgentText(summary);
  }
}

Future<void> main(List<String> args) async {
  final dir = await Directory.systemTemp.createTemp('endurance');
  final identity = await Identity.load(dir);
  final bridge = await Bridge.start(
    identity: identity,
    providers: [_Clockwork(int.parse(args[0]))],
    port: 0,
  );
  stdout.writeln(
    Pairing(
      hosts: [args[1]],
      port: bridge.port,
      token: identity.token,
      fingerprint: identity.certificateFingerprint,
    ).encode(),
  );
  await ProcessSignal.sigint.watch().first;
  await bridge.close();
  await dir.delete(recursive: true);
  exit(0);
}
