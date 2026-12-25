import 'package:scene_core/scene_core.dart';
import 'package:test/test.dart';

void main() {
  late Editor editor;
  late ToolHost host;
  setUp(() {
    editor = Editor(
      Project(
        id: 'p',
        name: 'Start',
        media: const [
          MediaItem(
            id: 'm',
            kind: MediaKind.image,
            path: '/private/photo.jpg',
            name: 'Photo',
          ),
        ],
        timelines: [
          Timeline(
            id: 't',
            name: 'Main',
            width: 1080,
            height: 1920,
            frameRate: const FrameRate(30),
            tracks: [Track(id: 'v', kind: TrackKind.video)],
          ),
        ],
      ),
    );
    host = ToolHost(editor);
  });

  test('file paths are not shown to the AI', () {
    expect(host.describe().toString(), isNot(contains('/private/')));
  });

  test('media_add is not available, also not inside a batch', () {
    expect(ToolHost.tools.map((t) => t['name']), isNot(contains('media_add')));
    final batch = {
      'commands': [
        {'name': 'media_add', 'args': <String, Object?>{}},
      ],
    };
    expect(
      () => host.call('edit_batch', batch, turnId: 'a', callId: '1'),
      throwsA(isA<EditException>()),
    );
  });

  test('a batch applies together and retries once', () {
    final batch = {
      'commands': [
        for (var i = 0; i < 2; i++)
          {
            'name': 'clip_add',
            'args': {'timelineId': 't', 'trackId': 'v', 'mediaId': 'm'},
          },
      ],
    };
    final first = host.call('edit_batch', batch, turnId: 'a', callId: '1');
    final retry = host.call('edit_batch', batch, turnId: 'a', callId: '1');
    expect(retry, first);
    expect(editor.project.timelines.single.tracks.single.clips, hasLength(2));
  });

  test('the AI can undo its own turn but not the user\'s edits', () {
    editor.apply([
      const CommandCall('project_rename', {'name': 'User'}),
    ]);
    Object? undo() =>
        host.call('undo_my_edits', {}, turnId: 'a', callId: 'x')['undone'];
    expect(undo(), isFalse);
    host.call('project_rename', {'name': 'AI'}, turnId: 'a', callId: '1');
    expect(undo(), isTrue);
    expect(undo(), isFalse);
    expect(editor.project.name, 'User');
  });
}
