import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

final _random = Random.secure();

String newSecret() => base64Url
    .encode([for (var i = 0; i < 32; i++) _random.nextInt(256)])
    .replaceAll('=', '');

/// Compares without revealing where the values differ.
bool sameSecret(String a, String b) {
  final x = sha256.convert(utf8.encode(a)).bytes;
  final y = sha256.convert(utf8.encode(b)).bytes;
  var diff = 0;
  for (var i = 0; i < x.length; i++) {
    diff |= x[i] ^ y[i];
  }
  return diff == 0;
}

String fingerprint(List<int> der) => sha256.convert(der).toString();

/// The bridge's lasting identity: a TLS certificate and a pairing token.
/// Files are readable only by the current user.
class Identity {
  Identity._(this.dir, this.token, this.certificateFingerprint);

  final Directory dir;

  /// What phones need to connect.
  String token;
  final String certificateFingerprint;

  String get _cert => '${dir.path}/cert.pem';
  String get _key => '${dir.path}/key.pem';

  SecurityContext get securityContext => SecurityContext()
    ..useCertificateChain(_cert)
    ..usePrivateKey(_key);

  static Future<Identity> load(Directory dir) async {
    await dir.create(recursive: true);
    await _run('chmod', ['700', dir.path]);
    final cert = File('${dir.path}/cert.pem');
    final key = File('${dir.path}/key.pem');
    final token = File('${dir.path}/token');
    if (!cert.existsSync() || !key.existsSync()) {
      await _run('openssl', [
        'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-sha256', //
        '-days', '3650', '-subj', '/CN=Single Scene Bridge',
        '-keyout', key.path, '-out', cert.path,
      ]);
    }
    if (!token.existsSync()) await token.writeAsString(newSecret());
    await _run('chmod', ['600', key.path, token.path]);
    final body = (await cert.readAsLines())
        .where((line) => !line.startsWith('-----'))
        .join();
    return Identity._(
      dir,
      (await token.readAsString()).trim(),
      fingerprint(base64.decode(body)),
    );
  }

  /// Shuts out every phone that was paired.
  Future<void> renewToken() async {
    final file = File('${dir.path}/token');
    final next = newSecret();
    await file.writeAsString(next, flush: true); // Keeps its permissions.
    token = next;
  }

  static Future<void> _run(String command, List<String> args) async {
    final result = await Process.run(command, args);
    if (result.exitCode != 0) {
      throw StateError('$command failed: ${result.stderr}');
    }
  }
}
