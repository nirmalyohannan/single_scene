import 'dart:convert';

import 'package:scene_bridge/client.dart';
import 'package:scene_core/scene_core.dart';

/// Stands in for the phone app: a toy project and its connection.
class FakePhone {
  FakePhone(Pairing pairing, {String? id}) {
    final host = ToolHost(editor);
    client = PhoneClient(
      pairing: pairing,
      deviceId: id,
      deviceName: id == null ? null : 'Phone $id',
      tools: ToolHost.tools,
      runTool: (name, args, {required turnId, required callId}) {
        toolCalls.add(name);
        return [
          {
            'type': 'text',
            'text': jsonEncode(
              host.call(name, args, turnId: turnId, callId: callId),
            ),
          },
        ];
      },
    );
  }

  late final PhoneClient client;
  final toolCalls = <String>[];
  final editor = Editor(
    Project(
      id: 'p',
      name: 'Toy',
      media: const [
        MediaItem(
          id: 'beach',
          kind: MediaKind.video,
          path: '/beach.mp4',
          name: 'Beach',
          duration: 10 * ticksPerSecond,
        ),
      ],
      timelines: [
        Timeline(
          id: 'main',
          name: 'Main',
          width: 1080,
          height: 1920,
          frameRate: const FrameRate(30),
          tracks: [Track(id: 'v1', kind: TrackKind.video)],
        ),
      ],
    ),
  );
}

Pairing pairingFor(int port, String token, String fingerprint) => Pairing(
  hosts: ['127.0.0.1'],
  port: port,
  token: token,
  fingerprint: fingerprint,
);
