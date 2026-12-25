import 'package:scene_core/scene_core.dart';
import 'package:test/test.dart';

const ms = ticksPerSecond ~/ 1000;

void main() {
  test('reads SRT with Windows lines, tags and an overlap', () {
    final captions = parseSubtitles(
      '\uFEFF1\r\n00:00:01,000 --> 00:00:03,500\r\n<i>Hello</i>\r\nworld\r\n'
      '\r\n2\r\n00:00:03,000 --> 01:00:04,020\r\n{\\an8}a < b\r\n'
      '\r\n3\r\n00:00:09,000 --> 00:00:08,000\r\nbackwards\r\n',
    );
    expect(captions, [
      (start: 1000 * ms, end: 3000 * ms, text: 'Hello\nworld'),
      (start: 3000 * ms, end: 3604020 * ms, text: 'a < b'),
    ]);
  });

  test('reads WebVTT', () {
    expect(
      parseSubtitles(
        'WEBVTT\n\nintro\n00:01.500 --> 00:02.000 align:start\nA &amp; B\n',
      ),
      [(start: 1500 * ms, end: 2000 * ms, text: 'A & B')],
    );
    expect(parseSubtitles('nothing here'), isEmpty);
  });

  test('what is written can be read again', () {
    final captions = [
      (start: 0, end: 1234 * ms, text: 'One\ntwo'),
      (start: 3600000 * ms, end: 3661001 * ms, text: 'Three'),
    ];
    expect(writeSrt(captions), contains('01:00:00,000 --> 01:01:01,001'));
    expect(parseSubtitles(writeSrt(captions)), captions);
  });
}
