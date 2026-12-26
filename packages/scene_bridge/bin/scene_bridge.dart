import 'dart:convert';
import 'dart:io';

import 'package:qr/qr.dart';
import 'package:scene_bridge/client.dart';
import 'package:scene_bridge/server.dart';

Future<void> main(List<String> args) async {
  final home = Platform.environment['HOME'];
  if (home == null) {
    stderr.writeln('HOME is not set');
    exitCode = 64;
    return;
  }
  final folder = Directory(
    '$home/Library/Application Support/SingleSceneBridge',
  );
  switch (args) {
    case []:
      await _runBridge(folder);
    case ['mcp']:
      await serveDesktopApp(folder, stdin, stdout.writeln);
    default:
      stdout.writeln(_help);
      if (args.first != '--help') exitCode = 64;
  }
}

/// This program, or how to start it from its source.
List<String> get _command {
  final script = Platform.script.toFilePath();
  return script.endsWith('.dart')
      ? [Platform.resolvedExecutable, 'run', script]
      : [Platform.resolvedExecutable];
}

String get _help {
  final [program, ...rest] = _command;
  final config = const JsonEncoder.withIndent('  ').convert({
    'mcpServers': {
      'single-scene': {
        'command': program,
        'args': [...rest, 'mcp'],
      },
    },
  });
  final words = [..._command, 'mcp'].map((w) => '"$w"').join(' ');
  return '''
scene_bridge          Connect your phone. Keep it running while you edit.
scene_bridge mcp      For AI apps. They start this by themselves.

To edit from an AI app on this computer, add this server to it once.

Claude Code:
  claude mcp add --scope user single-scene -- $words

Claude Desktop, Antigravity, Cursor and others, in their MCP settings file:
$config

Then, with scene_bridge running, open the project on the phone, open Auto Edit,
choose "Desktop apps" and press "Let desktop apps edit".''';
}

Future<void> _runBridge(Directory folder) async {
  final identity = await Identity.load(folder);
  final bridge = await Bridge.start(
    identity: identity,
    providers: [ClaudeProvider(), AgyProvider(), DesktopProvider(folder)],
  );
  final hosts = await _addresses();
  final pairing = Pairing(
    hosts: hosts,
    port: bridge.port,
    token: identity.token,
    fingerprint: identity.certificateFingerprint,
  ).encode();

  stdout
    ..writeln(_qr(pairing))
    ..writeln('Scan this with your phone, or paste this code in Single Scene:')
    ..writeln(pairing)
    ..writeln('Anyone with this code can use your AI tools. Keep it private.')
    ..writeln('AI tools: ${bridge.providers.map((p) => p.label).join(', ')}')
    ..writeln('Addresses: ${hosts.join(', ')}  Port: ${bridge.port}')
    ..writeln('To edit from other AI apps here, see: scene_bridge --help')
    ..writeln('Press Ctrl+C to stop.');

  await ProcessSignal.sigint.watch().first;
  await bridge.close();
  exit(0);
}

/// This computer's IPv4 addresses, with Tailscale's (100.64.0.0/10) last.
Future<List<String>> _addresses() async {
  final all = [
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
      for (final a in i.addresses) a,
  ];
  bool tailscale(InternetAddress a) =>
      a.rawAddress[0] == 100 && (a.rawAddress[1] & 0xc0) == 64;
  return [
    ...all.where((a) => !tailscale(a)).map((a) => a.address),
    ...all.where(tailscale).map((a) => a.address),
  ];
}

/// Draws two rows per line, dark on light so phones can read it.
String _qr(String text) {
  final image = QrImage(
    QrCode(
      payload: QrPayload.fromString(text),
      errorCorrectLevel: QrErrorCorrectLevel.low,
    ),
  );
  final n = image.moduleCount;
  bool dark(int row, int col) =>
      row >= 0 && col >= 0 && row < n && col < n && image.isDark(row, col);
  final out = StringBuffer();
  for (var row = -2; row < n + 2; row += 2) {
    out.write('\x1b[30;107m');
    for (var col = -2; col < n + 2; col++) {
      out.write(switch ((dark(row, col), dark(row + 1, col))) {
        (true, true) => '█',
        (true, false) => '▀',
        (false, true) => '▄',
        _ => ' ',
      });
    }
    out.writeln('\x1b[0m');
  }
  return out.toString();
}
