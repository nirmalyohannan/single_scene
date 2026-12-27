import 'dart:math';

import 'subtitles.dart';
import 'time.dart';

/// A caption, and when each of its words starts.
typedef SpokenCaption = ({int start, int end, String text, List<int> words});

/// Joins spoken words into captions that are short enough to read at a glance.
/// [words] are in order, with the moment each one starts. [end] is the end of
/// the sound. Use [spaced] false for languages without spaces.
List<SpokenCaption> captionsFromWords(
  List<(int, String)> words,
  int end, {
  int maxLetters = 36,
  bool spaced = true,
}) {
  const longest = 4 * ticksPerSecond;
  // Only starts are known. More than this between two is a pause.
  const pause = 12 * ticksPerSecond ~/ 10;
  final groups = <List<(int, String)>>[];
  for (final word in words) {
    final (at, text) = word;
    if (text.trim().isEmpty || at >= end) continue;
    if (groups.isNotEmpty) {
      final group = groups.last;
      final letters = group.fold(0, (n, w) => n + w.$2.length + 1);
      final done = RegExp(r'[.!?。！？]$').hasMatch(group.last.$2);
      if (!done &&
          letters + text.length <= maxLetters &&
          at - group.last.$1 <= pause &&
          at - group.first.$1 < longest) {
        group.add(word);
        continue;
      }
    }
    groups.add([word]);
  }
  return [
    for (final (i, group) in groups.indexed)
      () {
        // About as long as the last word takes to say, and a moment more.
        final (last, text) = group.last;
        final spoken =
            last + (500 + 70 * text.length) * (ticksPerSecond ~/ 1000);
        final limit = i + 1 < groups.length ? groups[i + 1].first.$1 : end;
        return (
          start: group.first.$1,
          end: min(spoken, limit),
          text: group.map((w) => w.$2).join(spaced ? ' ' : ''),
          words: [for (final (at, _) in group) at],
        );
      }(),
  ];
}
