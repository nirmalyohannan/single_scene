import 'dart:convert';
import 'dart:math';

import 'package:scene_core/scene_core.dart';
import 'package:test/test.dart';

void main() {
  Editor wide() => Editor(
    Project(
      id: 'p',
      name: 'P',
      timelines: [
        Timeline(
          id: 't',
          name: 'T',
          width: 1920,
          height: 1080,
          frameRate: const FrameRate(30),
          tracks: [Track(id: 'v', kind: TrackKind.video)],
        ),
      ],
    ),
  );
  Clip draw(Editor e, List<Map<String, Object?>> strokes) {
    e.apply([
      CommandCall('drawing_add', {
        'timelineId': 't',
        'startFrame': 0,
        'strokes': strokes,
      }),
    ]);
    return e.project.timelines.single.tracks.last.clips.last;
  }

  test('a drawing is placed where it was drawn', () {
    final clip = draw(wide(), [
      {
        'tool': 'line',
        'points': [
          [0.5, 0.5],
          [1, 0.75],
        ],
        'width': 0.02,
      },
    ]);
    expect(clip.prop(ClipProp.x).fixed, closeTo(0.25, 1e-9));
    expect(clip.prop(ClipProp.y).fixed, closeTo(0.125, 1e-9));
    final (x, y) = clip.drawing!.strokes.single.points.last;
    expect(x, closeTo(16 / 9 / 4, 1e-9));
    expect(y, closeTo(0.125, 1e-9));
    final (across, down) = clip.drawing!.reach;
    expect(across, closeTo(16 / 9 / 4 + 0.01, 0.003));
    expect(down, closeTo(0.125 + 0.01, 0.003));
  });

  test('shapes fill the box between their corners', () {
    for (final tool in DrawTool.values.where((t) => t.isShape)) {
      if (tool == DrawTool.arrow || tool == DrawTool.line) continue;
      final lines = Stroke(
        tool: tool,
        // From the lower right to the upper left.
        points: const [(0.3, 0.2), (-0.1, -0.4)],
      ).lines;
      final all = lines.expand((l) => l);
      Matcher near(double v) =>
          closeTo(v, tool == DrawTool.check ? 0.04 : 0.01);
      expect(all.map((p) => p.$1).reduce(min), near(-0.1), reason: tool.name);
      expect(all.map((p) => p.$1).reduce(max), near(0.3), reason: tool.name);
      expect(all.map((p) => p.$2).reduce(min), near(-0.4), reason: tool.name);
      expect(all.map((p) => p.$2).reduce(max), near(0.2), reason: tool.name);
      if (tool.isArea) {
        final (first, last) = (lines.single.first, lines.single.last);
        expect(first.$1, closeTo(last.$1, 1e-9));
        expect(first.$2, closeTo(last.$2, 1e-9));
      }
    }
  });

  test('the pen goes through the start and the end, without corners', () {
    final line = const Stroke(
      tool: DrawTool.pen,
      points: [(0, 0), (0.1, 0), (0.1, 0.1), (0.2, 0.1)],
    ).lines.single;
    expect(line.first, (0, 0));
    expect(line.last, (0.2, 0.1));
    for (var i = 2; i < line.length; i++) {
      double way(int k) =>
          atan2(line[k].$2 - line[k - 1].$2, line[k].$1 - line[k - 1].$1);
      expect((way(i) - way(i - 1)).abs(), lessThan(0.7));
    }
    expect(const Stroke(tool: DrawTool.pen, points: [(1, 1)]).lines.single, [
      (1, 1),
      (1, 1),
    ]);
  });

  test('is saved, recoloured and explained when wrong', () {
    final e = wide();
    final clip = draw(e, [
      {
        'tool': 'heart',
        'points': [
          [0.4, 0.4],
          [0.6, 0.6],
        ],
        'filled': true,
      },
    ]);
    e.apply([
      CommandCall('drawing_set', {
        'timelineId': 't',
        'clipId': clip.id,
        'color': '#FF0000',
        'width': 0.03,
      }),
    ]);
    final json = jsonDecode(jsonEncode(e.project.toJson())) as Map;
    final stroke = Project.fromJson(json.cast())
        .timelines
        .single
        .tracks
        .last
        .clips
        .single
        .drawing!
        .strokes
        .single;
    expect(
      (stroke.color, stroke.width, stroke.isFilled),
      ('#FF0000', 0.03, true),
    );
    for (final (bad, why) in [
      (<String, Object?>{'tool': 'pen'}, 'no points'),
      ({'tool': 'spray', 'points': []}, 'no points'),
      (
        {
          'tool': 'spray',
          'points': [
            [0, 0],
          ],
        },
        'unknown tool',
      ),
      (
        {
          'tool': 'pen',
          'points': [
            [0, 0],
          ],
          'color': 'red',
        },
        'not a colour',
      ),
      (
        {
          'tool': 'pen',
          'points': [
            [0, 'x'],
          ],
        },
        'wrong point',
      ),
    ]) {
      expect(
        () => draw(e, [bad]),
        throwsA(
          isA<EditException>().having((x) => x.message, 'why', contains(why)),
        ),
      );
    }
    final tool = ToolHost.tools.firstWhere((t) => t['name'] == 'drawing_add');
    expect(jsonEncode(tool), contains('"bubble"'));
  });

  test('own fonts belong to the project', () {
    final e = wide();
    final font = e
        .apply([
          const CommandCall('font_add', {'name': 'Mine', 'path': '/f.ttf'}),
        ])
        .createdIds
        .single;
    final clip = e
        .apply([
          CommandCall('text_add', {
            'timelineId': 't',
            'startFrame': 0,
            'text': 'Hi',
            'fontId': font,
          }),
        ])
        .createdIds
        .first;
    TextContent text() =>
        e.project.timelines.single.tracks.last.clips.single.text!;
    void set(Map<String, Object?> args) => e.apply([
      CommandCall('text_set', {'timelineId': 't', 'clipId': clip, ...args}),
    ]);
    expect(text().fontId, font);
    set({'size': 0.1});
    expect(text().fontId, font);
    set({'font': 'serif'});
    expect(text().fontId, isNull);
    expect(() => set({'fontId': 'x'}), throwsA(isA<EditException>()));
    expect(ToolHost(e).describe().toString(), isNot(contains('/f.ttf')));
  });
}
