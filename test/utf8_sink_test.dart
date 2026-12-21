import 'dart:convert';
import 'dart:math';

import 'package:dox_view/src/safe_string.dart';
import 'package:dox_view/src/utf8_sink.dart';
import 'package:test/test.dart';

void main() {
  test('random pieces give the bytes of utf8.encode', () {
    Random random = Random(5);
    // the first and the last unit of each kind of text
    List<List<int>> kinds = <List<int>>[
      <int>[0x20, 0x7E], <int>[0x00, 0x7F], <int>[0x80, 0x7FF], //
      <int>[0x800, 0xD7FF], <int>[0xD800, 0xDFFF], <int>[0xE000, 0xFFFF],
      <int>[0x22, 0x3E],
    ];
    // one sink for all, so old bytes in the buffer would show
    Utf8Sink sink = Utf8Sink(64);
    for (int round = 0; round < 20000; round++) {
      sink.reset();
      StringBuffer want = StringBuffer();
      for (int pieces = random.nextInt(6); pieces >= 0; pieces--) {
        int main = random.nextInt(kinds.length);
        int rate = 1 + random.nextInt(30);
        String text = String.fromCharCodes(<int>[
          for (int n = random.nextInt(40); n > 0; n--)
            () {
              List<int> kind =
                  kinds[random.nextInt(rate) == 0
                      ? random.nextInt(kinds.length)
                      : main];
              return kind[0] + random.nextInt(kind[1] - kind[0] + 1);
            }(),
        ]);
        switch (random.nextInt(4)) {
          case 0:
            sink.write(text);
            want.write(text);
          case 1:
            int number = random.nextInt(1 << random.nextInt(20)) - 5;
            sink.writeInt(number);
            want.write(number);
          case 2:
            String fixed = text.replaceAll(RegExp(r'[\uD800-\uDFFF]'), '<');
            sink.addPart(Utf8Part(utf8.encode(fixed)));
            want.write(fixed);
          default:
            sink.writeEscaped(text);
            want.write(escapeHtml(text));
        }
      }
      expect(sink.takeText(), want.toString());
      expect(sink.takeBytes(), utf8.encode(want.toString()));
    }
  });

  test('takeText keeps a U+FEFF at the start and after half a pair', () {
    for (String text in <String>['\uFEFFa', '\uFEFF', 'a\uD800\uFEFFb']) {
      expect((Utf8Sink()..write(text)).takeText(), text);
    }
  });

  test('each entity at each place of 8 characters', () {
    for (int unit = 0; unit < 0x80; unit++) {
      for (int at = 0; at < 17; at++) {
        String text = '${'x' * at}${String.fromCharCode(unit)}${'y' * 9}';
        Utf8Sink sink = Utf8Sink()..writeEscaped(text);
        expect(sink.takeBytes(), utf8.encode(escapeHtml(text)));
      }
    }
  });
}
