import 'dart:io';

import 'package:build/build.dart';
import 'package:build_test/build_test.dart';
import 'package:dox_view/builder.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

/// the warnings of the last [_build]
final List<String> _warnings = <String>[];

void _onLog(LogRecord record) {
  if (record.level == Level.WARNING) _warnings.add(record.message);
}

const String _path = 'resources/prompts/support/reply.dox.md';

/// Runs the builder on [code] with the template [template]. Gives the
/// result and the generated part, null when the build fails.
Future<(TestBuilderResult, String?)> _build(
  String code, {
  String? template,
}) async {
  _warnings.clear();
  TestBuilderResult result = await testBuilder(
    doxPromptBuilder(BuilderOptions.empty),
    <String, String>{
      'dox_view|lib/prompt.dart': "export 'src/prompt/prompt.dart';",
      'dox_view|lib/src/prompt/prompt.dart': File('lib/src/prompt/prompt.dart')
          .readAsStringSync(),
      'a|$_path': ?template,
      'a|lib/reply_prompt.dart': code,
    },
    rootPackage: 'a',
    onLog: _onLog,
  );
  String? output;
  if (result.succeeded) {
    // where build_runner keeps a part before the combine step
    output = result.readerWriter.testing.readString(
      AssetId(
        'a',
        '.dart_tool/build/generated/a/lib/'
            'reply_prompt.dox_prompt_generator.g.part',
      ),
    );
  }
  return (result, output);
}

/// a `@Prompt` class with [members]
String _class(String members) =>
    '''
import 'package:dox_view/prompt.dart';
part 'reply_prompt.g.dart';
@Prompt('support/reply')
class ReplyPrompt extends Base {
  $members
}
class Base {
  late final String inherited;
}
''';

/// [code] without white space, so formatting does not matter
String _flat(String code) => code.replaceAll(RegExp(r'\s'), '');

Future<String> _errors(String code, {String? template}) async {
  TestBuilderResult result = (await _build(code, template: template)).$1;
  expect(result.succeeded, isFalse);
  return result.errors.join('\n');
}

void main() {
  test('the code is the same as the fixture that prompt_test runs', () async {
    String fixtures = 'test/fixtures';
    (TestBuilderResult, String?) built = await _build(
      File('$fixtures/reply_prompt.dart').readAsStringSync(),
      template: File('$fixtures/reply.dox.md').readAsStringSync(),
    );
    String fixture = File('$fixtures/reply_prompt.g.dart').readAsStringSync();
    String code = built.$2!;
    String from = r'extension $ReplyPrompt';
    expect(
      _flat(code.substring(code.indexOf(from))),
      _flat(fixture.substring(fixture.indexOf(from))),
    );
    expect(_warnings, isEmpty);
  });

  test('a variable that is not a field fails, with file and line', () async {
    String errors = await _errors(
      _class(
        'final String name; static String shared; String _own; '
        'String get upper => name;',
      ),
      template:
          '@system\n{{ name }} {{ inherited }}\n@end\n@user\n{{ nmae }}\n'
          '@each(x in items)\n{{ x }}\n@end\n'
          '{{ shared }}\n{{ _own }}\n{{ upper }}\n@end',
    );
    expect(
      errors,
      contains('$_path:5: "nmae" is not a public field of ReplyPrompt.'),
    );
    for (String use in <String>[
      ':6: "items"',
      ':9: "shared"',
      ':10: "_own"',
      ':11: "upper"',
    ]) {
      expect(errors, contains('$_path$use'));
    }
    expect(errors, isNot(contains('"name"')));
    expect(errors, isNot(contains('"inherited"')));
    expect(errors, isNot(contains('"x"')));
  });

  test('a field that the template does not use gives a warning', () async {
    (TestBuilderResult, String?) built = await _build(
      _class('final String name; final String tone;'),
      template: '@user\n{{ name }} {{ inherited }}\n@end',
    );
    expect(built.$2, contains("'name': this.name"));
    expect(built.$2, isNot(contains('this.tone')));
    expect(_warnings, hasLength(1));
    expect(
      _warnings.single,
      contains('$_path does not use the field "tone" of ReplyPrompt.'),
    );
  });

  test('a field with the name of a @let in a branch keeps its value', () async {
    for (String source in <String>[
      "@user\n@if(x)\n@let(tone = 'warm')\n@end\nTone: {{ tone }}\n@end",
      "@user\n@each(i in x)\n@else\n@let(tone = 'warm')\n@end\n"
          'Tone: {{ tone }}\n@end',
    ]) {
      (TestBuilderResult, String?) built = await _build(
        _class('final Object x; final String tone;'),
        template: source.replaceFirst('Tone', '{{ inherited }}Tone'),
      );
      expect(built.$2, contains("'tone': this.tone"));
      expect(_warnings, isEmpty);
      // the class has no such field: no error, the @let makes it
      built = await _build(
        _class('final Object x;'),
        template: source.replaceFirst('Tone', '{{ inherited }}Tone'),
      );
      expect(built.$1.succeeded, isTrue);
      expect(built.$2, isNot(contains('this.tone')));
    }
  });

  test('the fields of a primary constructor are variables', () async {
    (TestBuilderResult, String?) built = await _build('''
import 'package:dox_view/prompt.dart';
part 'reply_prompt.g.dart';
@Prompt('support/reply')
class const ReplyPrompt({required final String x, final int unused = 1});
''', template: '@user\n{{ x }}\n@end');
    expect(built.$1.errors, isEmpty);
    expect(built.$2, contains("'x': this.x"));
    expect(_warnings.single, contains('the field "unused"'));
  });

  test('a syntax error has the file and the line', () async {
    expect(
      await _errors(_class(''), template: '@user\n\n@if(a\n@end'),
      contains('$_path:3: @if( is not closed with )'),
    );
  });

  test('a Blade name gives a warning', () async {
    await _build(
      _class(''),
      template: '@user\n{{ inherited }}\n@foreach(a)\n@end',
    );
    expect(
      _warnings.single,
      contains('support/reply:3 "@foreach" is not a Dox tag'),
    );
  });

  test('no template: the error tells what build.yaml needs', () async {
    String errors = await _errors(_class(''));
    expect(errors, contains('$_path is not found'));
    expect(errors, contains('additional_public_assets:'));
  });

  test('a member with the name messages fails', () async {
    for (String member in <String>[
      'final int messages;',
      'void messages() {}',
    ]) {
      expect(
        await _errors(_class(member), template: '@user\n@end'),
        contains('has a member "messages"'),
      );
    }
  });

  test('@Prompt on a function fails', () async {
    expect(
      await _errors(
        "import 'package:dox_view/prompt.dart';\n"
        "part 'reply_prompt.g.dart';\n@Prompt('x')\nvoid a() {}",
      ),
      contains('@Prompt is only for a class'),
    );
  });
}
