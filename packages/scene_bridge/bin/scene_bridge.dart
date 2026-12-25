import 'dart:io';

import 'package:qr/qr.dart';
import 'package:scene_bridge/client.dart';
import 'package:scene_bridge/server.dart';

Future<void> main(List<String> args) async {
  final home = Platform.environment['HOME'];
  if (home == null || args.isNotEmpty) {
    stderr.writeln('Usage: scene_bridge');
    exitCode = 64;
    return;
  }
  final identity = await Identity.load(
    Directory('$home/Library/Application Support/SingleSceneBridge'),
  );
  final bridge = await Bridge.start(
    identity: identity,
    providers: [ClaudeProvider(), AgyProvider()],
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
