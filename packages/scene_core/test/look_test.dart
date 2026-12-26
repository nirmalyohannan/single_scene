import 'package:scene_core/scene_core.dart';
import 'package:test/test.dart';

void main() {
  final host = ToolHost(
    Editor(
      Project(
        id: 'p',
        name: 'P',
        media: const [
          MediaItem(
            id: 'v',
            kind: MediaKind.video,
            path: '/v',
            name: 'Beach',
            duration: 8 * ticksPerSecond,
            width: 1920,
            height: 1080,
          ),
          MediaItem(
            id: 's',
            kind: MediaKind.audio,
            path: '/s',
            name: 'Song',
            duration: 8 * ticksPerSecond,
          ),
        ],
        timelines: [
          Timeline(
            id: 't',
            name: 'T',
            width: 1080,
            height: 1920,
            frameRate: const FrameRate(30),
          ),
        ],
      ),
    ),
  );
  List<double> times(Map<String, Object?> args) => [
    for (final t in host.sheetToView(args).$2) t / ticksPerSecond,
  ];

  test('a contact sheet spreads over the footage or a part of it', () {
    expect(times({'mediaId': 'v', 'count': 4}), [1, 3, 5, 7]);
    expect(times({'mediaId': 'v'}), hasLength(16));
    expect(
      times({'mediaId': 'v', 'fromSeconds': 6, 'toSeconds': 99, 'count': 2}),
      [6.5, 7.5],
    );
    // A tenth of a second has only three frames.
    expect(times({'mediaId': 'v', 'toSeconds': 0.1}), hasLength(3));
    final (timeline, _) = host.sheetToView({'mediaId': 'v'});
    expect((timeline.width, timeline.height), (1920, 1080));
  });

  test('says why there is nothing to see', () {
    for (final args in <Map<String, Object?>>[
      {},
      {'mediaId': 'v', 'timelineId': 't'},
      {'mediaId': 'x'},
      {'mediaId': 's'},
      {'timelineId': 't'},
      {'mediaId': 'v', 'fromSeconds': 8},
      {'mediaId': 'v', 'fromSeconds': 'soon'},
      {'mediaId': 'v', 'count': 31},
    ]) {
      expect(() => times(args), throwsA(isA<EditException>()), reason: '$args');
    }
    expect(
      host.sourceToView({'mediaId': 's'}).tracks.single.kind,
      TrackKind.audio,
    );
  });
}
