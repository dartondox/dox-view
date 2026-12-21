import 'dart:convert';
import 'dart:typed_data';

/// Writes text as UTF-8 bytes, with the same bytes as `utf8.encode`.
/// [writeEscaped] escapes HTML in the same pass, so a page is encoded
/// one time. For internal use.
class Utf8Sink implements StringSink {
  Utf8Sink([int size = 1024]) : this._(Uint8List(size < 64 ? 64 : size));

  Utf8Sink._(this._buffer) : _words = ByteData.sublistView(_buffer);

  Uint8List _buffer;

  /// [_buffer], to write 8 bytes at a time. Such a write can go past the
  /// text: the bytes after it are not used, and the next write covers them.
  ByteData _words;
  int _length = 0;

  /// a high surrogate at the end of the last write. The next write can
  /// start with its low surrogate: the text of a page is one string, so
  /// the two make one character, as in `utf8.encode` of the whole page.
  int _high = -1;

  /// true when the text had a surrogate with no pair. The buffer holds
  /// it in the 3-byte form of its code unit (`ED A0..BF ..`), so
  /// [takeText] can give the exact text back. [takeBytes] gives U+FFFD
  /// for it, as `utf8.encode` writes it.
  bool _lone = false;

  /// the size of the buffer
  int get capacity => _buffer.length;

  /// a copy of the bytes written so far: the same bytes as `utf8.encode`
  /// of the text
  Uint8List takeBytes() {
    _flushHigh();
    Uint8List bytes = _buffer.sublist(0, _length);
    if (!_lone) return bytes;
    // valid UTF-8 never has `ED A0..BF`: only a lone surrogate makes it.
    // U+FFFD (`EF BF BD`) has the same length.
    for (int i = 0; i + 2 < bytes.length; i++) {
      if (bytes[i] == 0xED && bytes[i + 1] >= 0xA0) {
        bytes[i] = 0xEF;
        bytes[i + 1] = 0xBF;
        bytes[i + 2] = 0xBD;
        i += 2;
      }
    }
    return bytes;
  }

  /// the text written so far, with each lone surrogate as it was
  String takeText() {
    _flushHigh();
    Uint8List bytes = Uint8List.sublistView(_buffer, 0, _length);
    if (!_lone) return _decode(bytes);
    StringBuffer text = StringBuffer();
    int start = 0;
    for (int i = 0; i + 2 < bytes.length; i++) {
      if (bytes[i] != 0xED || bytes[i + 1] < 0xA0) continue;
      text
        ..write(_decode(Uint8List.sublistView(bytes, start, i)))
        ..writeCharCode(
          0xD000 | ((bytes[i + 1] & 0x3F) << 6) | (bytes[i + 2] & 0x3F),
        );
      i += 2;
      start = i + 1;
    }
    text.write(_decode(Uint8List.sublistView(bytes, start)));
    return text.toString();
  }

  /// [bytes] as text. `utf8.decode` drops a U+FEFF at the start, but here
  /// it is a part of the page.
  static String _decode(Uint8List bytes) {
    String text = utf8.decode(bytes);
    bool mark =
        bytes.length > 2 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF;
    return mark ? '\uFEFF$text' : text;
  }

  /// start again, with the same buffer
  void reset() {
    _length = 0;
    _high = -1;
    _lone = false;
  }

  /// add [bytes] as they are
  void addBytes(Uint8List bytes) {
    int count = bytes.length;
    // no bytes: a high surrogate before can still get its pair after
    if (count == 0) return;
    _flushHigh();
    _ensure(count);
    _buffer.setRange(_length, _length + count, bytes);
    _length += count;
  }

  /// add the text of [part], which is ready as UTF-8
  void addPart(Utf8Part part) {
    int count = part.bytes.length;
    if (count > 16 || count == 0) {
      addBytes(part.bytes);
      return;
    }
    if (_high >= 0) _flushHigh();
    _ensure(16);
    int at = _length;
    _words.setInt64(at, part._first, Endian.little);
    if (count > 8) _words.setInt64(at + 8, part._second, Endian.little);
    _length = at + count;
  }

  /// write a number, with no string for it
  void writeInt(int value) {
    if (value < 0 || value > 9999) {
      write(value.toString());
      return;
    }
    if (_high >= 0) _flushHigh();
    _ensure(4);
    Uint8List out = _buffer;
    int at = _length;
    if (value > 999) out[at++] = 0x30 + value ~/ 1000;
    if (value > 99) out[at++] = 0x30 + value ~/ 100 % 10;
    if (value > 9) out[at++] = 0x30 + value ~/ 10 % 10;
    out[at++] = 0x30 + value % 10;
    _length = at;
  }

  @override
  void write(Object? object) {
    _write(object is String ? object : '$object', false);
  }

  /// write [text] with `&`, `<`, `>`, `"` and `'` as HTML entities, like
  /// `escapeHtml`
  void writeEscaped(String text) => _write(text, true);

  /// 0x01 in each byte, times a character: the character in each byte
  static const int _each = 0x0101010101010101;
  static const int _low7 = 0x7F * _each;

  /// the top bit of each byte
  static const int _tops = 1 << 63 | 0x0080808080808080;

  // Safe with no bounds checks: `i` stays below `count`, and `_ensure` made
  // room for the longest output.
  @pragma('vm:unsafe:no-bounds-checks')
  void _write(String text, bool escape) {
    int count = text.length;
    if (count == 0) return;
    // a code unit is at most 3 bytes, or 6 for `&quot;`. A pair from the
    // last write is 4, and a write of 8 bytes can go 7 past the text.
    _ensure(count * (escape ? 6 : 3) + 12);
    Uint8List out = _buffer;
    ByteData words = _words;
    int at = _length;
    int i = 0;
    if (_high >= 0) {
      if (_isLow(text.codeUnitAt(0))) {
        at = _pair(out, at, _high, text.codeUnitAt(0));
        i = 1;
      } else {
        at = _flushHighAt(out, at);
      }
      _high = -1;
    }
    int plain = escape ? _plainBelow40 : -1;
    int span = 8;
    while (i < count) {
      // 8 ASCII characters at a time, when none of them is an entity
      while (i + 8 <= count) {
        int a = text.codeUnitAt(i);
        int b = text.codeUnitAt(i + 1);
        int c = text.codeUnitAt(i + 2);
        int d = text.codeUnitAt(i + 3);
        int e = text.codeUnitAt(i + 4);
        int f = text.codeUnitAt(i + 5);
        int g = text.codeUnitAt(i + 6);
        int h = text.codeUnitAt(i + 7);
        if ((a | b | c | d | e | f | g | h) > 0x7F) break;
        int word =
            a |
            b << 8 |
            c << 16 |
            d << 24 |
            e << 32 |
            f << 40 |
            g << 48 |
            h << 56;
        if (escape && _hasEntity(word)) break;
        words.setInt64(at, word, Endian.little);
        at += 8;
        i += 8;
        span = 8;
      }
      // Then one at a time. Text with many accents or entities fails the
      // test above again and again, so the next test comes later each time.
      int stop = i + span < count ? i + span : count;
      if (span < 64) span *= 2;
      while (i < stop) {
        int unit = text.codeUnitAt(i);
        if (unit < 0x80) {
          if (unit >= 0x40 || (plain >> unit) & 1 != 0) {
            out[at++] = unit;
          } else {
            // the entity in one write, its first character lowest
            int entity = switch (unit) {
              0x26 => 0x3B706D6126, // &amp;
              0x3C => 0x3B746C26, // &lt;
              0x3E => 0x3B746726, // &gt;
              0x22 => 0x3B746F757126, // &quot;
              _ => 0x3B39332326, // &#39;
            };
            words.setInt64(at, entity, Endian.little);
            at += (entity.bitLength + 7) >> 3;
          }
          i++;
          continue;
        }
        do {
          i++;
          if (unit < 0x800) {
            words.setUint16(
              at,
              0x80C0 | (unit >> 6) | ((unit & 0x3F) << 8),
              Endian.little,
            );
            at += 2;
          } else if (unit & 0xF800 != 0xD800) {
            // 3 bytes, and a zero that the next write covers
            words.setUint32(
              at,
              0x8080E0 |
                  (unit >> 12) |
                  ((unit >> 6 & 0x3F) << 8) |
                  ((unit & 0x3F) << 16),
              Endian.little,
            );
            at += 3;
          } else if (unit <= 0xDBFF && i == count) {
            _high = unit;
          } else if (unit <= 0xDBFF && _isLow(text.codeUnitAt(i))) {
            at = _pair(out, at, unit, text.codeUnitAt(i++));
          } else {
            at = _loneAt(out, at, unit);
          }
        } while (i < count && (unit = text.codeUnitAt(i)) >= 0x80);
      }
    }
    _length = at;
  }

  /// true when one of the 8 ASCII characters in [word] is `"`, `&`, `'`,
  /// `<` or `>`. A byte that is one of them becomes 0, and only a 0 plus
  /// 0x7F has no top bit. `&` and `'` differ in one bit, `<` and `>` too.
  @pragma('vm:prefer-inline')
  static bool _hasEntity(int word) =>
      ((word ^ 0x22 * _each) + _low7) &
          (((word | _each) ^ 0x27 * _each) + _low7) &
          (((word | 0x02 * _each) ^ 0x3E * _each) + _low7) &
          _tops !=
      _tops;

  /// bit n is set when [writeEscaped] writes the code unit n (below
  /// 0x40) as it is: all but `"`, `&`, `'`, `<` and `>`
  static const int _plainBelow40 =
      ~((1 << 0x22) | (1 << 0x26) | (1 << 0x27) | (1 << 0x3C) | (1 << 0x3E));

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) {
    bool first = true;
    for (Object? object in objects) {
      if (!first && separator.isNotEmpty) write(separator);
      write(object);
      first = false;
    }
  }

  @override
  void writeln([Object? object = '']) {
    write(object);
    write('\n');
  }

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  /// writes a [_high] with no pair as U+FFFD
  void _flushHigh() {
    if (_high < 0) return;
    _ensure(3);
    _length = _flushHighAt(_buffer, _length);
  }

  int _flushHighAt(Uint8List out, int at) {
    if (_high < 0) return at;
    int unit = _high;
    _high = -1;
    return _loneAt(out, at, unit);
  }

  /// a lone surrogate, in the 3-byte form of its code unit. See [_lone].
  int _loneAt(Uint8List out, int at, int unit) {
    _lone = true;
    out[at++] = 0xED;
    out[at++] = 0x80 | ((unit >> 6) & 0x3F);
    out[at++] = 0x80 | (unit & 0x3F);
    return at;
  }

  static int _pair(Uint8List out, int at, int high, int low) {
    int code = 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00);
    out[at++] = 0xF0 | (code >> 18);
    out[at++] = 0x80 | ((code >> 12) & 0x3F);
    out[at++] = 0x80 | ((code >> 6) & 0x3F);
    out[at++] = 0x80 | (code & 0x3F);
    return at;
  }

  void _ensure(int more) {
    int need = _length + more;
    if (need <= _buffer.length) return;
    int size = _buffer.length * 2;
    while (size < need) {
      size *= 2;
    }
    _buffer = Uint8List(size)..setRange(0, _length, _buffer);
    _words = ByteData.sublistView(_buffer);
  }

  static bool _isLow(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;
}

/// A text that does not change, eg. the HTML between two outputs, as
/// UTF-8. [Utf8Sink.addPart] writes a short one with one or two writes.
final class Utf8Part {
  Utf8Part(this.bytes) {
    ByteData words = ByteData(16);
    for (int i = 0; i < 16 && i < bytes.length; i++) {
      words.setUint8(i, bytes[i]);
    }
    _first = words.getInt64(0, Endian.little);
    _second = words.getInt64(8, Endian.little);
  }

  final Uint8List bytes;

  late final int _first;
  late final int _second;
}
