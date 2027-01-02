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

  test('files stay in the project when edits are undone', () {
    const file = CommandCall('media_add', {
      'kind': 'image',
      'path': '/b.jpg',
      'name': 'B',
    });
    final track = {'timelineId': 't', 'trackId': 'v'};
    editor.apply([
      CommandCall('clip_add', {...track, 'mediaId': 'm'}),
    ]);
    editor.undo();
    final id = editor.addMedia(file);
    expect(editor.canRedo, isTrue);
    editor.apply([
      CommandCall('clip_add', {...track, 'mediaId': id}),
    ]);
    final saved = editor.historyToJson();
    while (editor.undo()) {}
    expect(editor.project.timelines.single.duration, 0);
    expect(editor.project.media.map((m) => m.id), ['m', id]);
    editor.redo();
    expect(editor.project.timelines.single.duration, greaterThan(0));

    // Also in the next session.
    final next = Editor(
      Project.fromJson((saved['current']! as Map).cast<String, Object?>()),
    );
    expect(next.restoreHistory(saved), isTrue);
    next.undo();
    expect(next.project.media, hasLength(2));
    // Taking it out by hand can be undone.
    next.apply([
      CommandCall('media_remove', {'mediaId': id}),
    ]);
    expect(next.project.media, hasLength(1));
    next.undo();
    expect(next.project.media, hasLength(2));
  });

  test('only the user takes files out of the project', () {
    expect(
      ToolHost.tools.map((t) => t['name']),
      isNot(contains('media_remove')),
    );
    expect(
      () =>
          host.call('media_remove', {'mediaId': 'm'}, turnId: 'a', callId: '1'),
      throwsA(isA<EditException>()),
    );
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
