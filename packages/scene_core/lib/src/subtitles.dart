import 'time.dart';

/// Words shown from [start] to [end], in ticks.
typedef Caption = ({int start, int end, String text});

final _timing = RegExp(
  r'(?:(\d+):)?(\d{1,2}):(\d{1,2})[,.](\d{1,3})\s*-->\s*'
  r'(?:(\d+):)?(\d{1,2}):(\d{1,2})[,.](\d{1,3})',
);

/// Reads an SRT or WebVTT file. Parts that make no sense are left out. If two
/// captions overlap, the first ends early.
List<Caption> parseSubtitles(String source) {
  int time(RegExpMatch m, int group) {
    int part(int i) => int.parse(m[group + i] ?? '0');
    final ms = int.parse(m[group + 3]!.padRight(3, '0'));
    return ((part(0) * 60 + part(1)) * 60 + part(2)) * ticksPerSecond +
        ms * (ticksPerSecond ~/ 1000);
  }

  final found = <Caption>[];
  final lines = source.replaceAll(RegExp(r'\r\n?'), '\n').split('\n');
  for (var i = 0; i < lines.length; i++) {
    final match = _timing.firstMatch(lines[i]);
    if (match == null) continue;
    final words = <String>[];
    while (i + 1 < lines.length && lines[i + 1].trim().isNotEmpty) {
      words.add(lines[++i]);
    }
    final text = words
        .join('\n')
        .replaceAll(RegExp(r'</?[a-zA-Z][^>]*>|\{\\[^}]*\}'), '')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .trim();
    final start = time(match, 1);
    final end = time(match, 5);
    if (text.isNotEmpty && end > start) {
      found.add((start: start, end: end, text: text));
    }
  }
  found.sort((a, b) => a.start.compareTo(b.start));
  return [
    for (final (i, c) in found.indexed)
      if (i + 1 == found.length || c.end <= found[i + 1].start)
        c
      else if (found[i + 1].start > c.start)
        (start: c.start, end: found[i + 1].start, text: c.text),
  ];
}

String writeSrt(List<Caption> captions) {
  String time(int ticks) {
    final ms = (ticks / (ticksPerSecond ~/ 1000)).round();
    String pad(int v, [int width = 2]) => '$v'.padLeft(width, '0');
    return '${pad(ms ~/ 3600000)}:${pad(ms ~/ 60000 % 60)}:'
        '${pad(ms ~/ 1000 % 60)},${pad(ms % 1000, 3)}';
  }

  return [
    for (final (i, c) in captions.indexed)
      // An empty line would end the caption.
      '${i + 1}\n${time(c.start)} --> ${time(c.end)}\n'
          '${c.text.replaceAll(RegExp(r'\n\s*\n'), '\n')}\n',
  ].join('\n');
}
