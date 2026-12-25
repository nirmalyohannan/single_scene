import 'package:scene_core/scene_core.dart';
import 'package:test/test.dart';

const ms = ticksPerSecond ~/ 1000;

void main() {
  List<(int, int, String)> make(List<(int, String)> words, {int end = 60000}) =>
      [
        for (final c in captionsFromWords([
          for (final (at, text) in words) (at * ms, text),
        ], end * ms))
          (c.start ~/ ms, c.end ~/ ms, c.text),
      ];

  test('breaks at sentences and pauses', () {
    expect(
      make([
        (0, 'Good'),
        (300, 'morning.'),
        (900, 'Welcome'),
        (1300, 'back'),
        (5000, 'Later'),
      ]),
      [
        // The next caption starts before "morning." would be over.
        (0, 900, 'Good morning.'),
        (900, 2080, 'Welcome back'),
        (5000, 5850, 'Later'),
      ],
    );
  });

  test('keeps captions short and never past the end', () {
    final captions = make([
      for (var i = 0; i < 40; i++) (i * 250, 'word$i'),
    ], end: 9900);
    expect(captions.every((c) => c.$3.length <= 36), isTrue);
    expect(captions.last.$2, 9900);
    for (var i = 1; i < captions.length; i++) {
      expect(captions[i].$1, greaterThanOrEqualTo(captions[i - 1].$2));
    }
    expect(captions.map((c) => c.$3).join(' ').split(' '), hasLength(40));
  });

  test('silence and languages without spaces', () {
    expect(make([]), isEmpty);
    expect(
      captionsFromWords(
        [(0, '你'), (ms, '好')],
        9000 * ms,
        spaced: false,
      ).single.text,
      '你好',
    );
  });
}
