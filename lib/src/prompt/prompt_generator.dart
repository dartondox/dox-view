import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:build/build.dart';
import 'package:source_gen/source_gen.dart';

import '../view_exception.dart';
import 'prompt.dart';
import 'prompt_template.dart';

/// Writes `messages()` for each `@Prompt` class. The text of the template
/// goes into the code. So the app runs the template that the build checked,
/// and it does not read a file.
class PromptGenerator extends GeneratorForAnnotation<Prompt> {
  const PromptGenerator() : super(inPackage: 'dox_view');

  @override
  Future<String> generateForAnnotatedElement(
    Element element,
    ConstantReader annotation,
    BuildStep buildStep,
  ) async {
    if (element is! ClassElement) {
      throw InvalidGenerationSourceError(
        '@Prompt is only for a class.',
        element: element,
      );
    }
    String className = element.name!;
    Set<String> fields = _fields(element);

    String name = annotation.read('template').stringValue;
    String path = 'resources/prompts/$name.dox.md';
    AssetId file = AssetId(buildStep.inputId.package, path);
    if (!await buildStep.canRead(file)) {
      throw InvalidGenerationSourceError(
        '$path is not found, or it is not part of the build. '
        'The build.yaml of the app must have this:\n\n'
        'additional_public_assets:\n'
        '  - resources/prompts/**\n\n'
        'If build.yaml has a "sources" list, add resources/prompts/** to '
        'that list too.',
        element: element,
      );
    }
    String source = await buildStep.readAsString(file);

    StringBuffer warnings = StringBuffer();
    List<PromptVariable> used;
    try {
      used = PromptTemplate(name, source, warnings: warnings).variables;
    } on ViewException catch (error) {
      throw InvalidGenerationSourceError(
        '$path:${error.line}: ${error.message}.',
        element: element,
      );
    }
    if (warnings.isNotEmpty) log.warning('$warnings'.trim());

    List<String> unknown = <String>[
      for (PromptVariable variable in used)
        if (!variable.maybeMade && !fields.contains(variable.name))
          '$path:${variable.line}: "${variable.name}" is not a public field '
              'of $className.',
    ];
    if (unknown.isNotEmpty) {
      throw InvalidGenerationSourceError(unknown.join('\n'), element: element);
    }
    Set<String> names = <String>{
      for (PromptVariable variable in used)
        if (fields.contains(variable.name)) variable.name,
    };
    for (String field in fields.difference(names)) {
      log.warning('$path does not use the field "$field" of $className.');
    }

    // `this.`: a top-level name of the file must not win over the field
    return '''
// ignore_for_file: type=lint

extension \$$className on $className {
  static final PromptTemplate _template = PromptTemplate(
    ${_literal(name)},
    ${_lines(source)},
  );

  /// The messages of `$path`, in the order of the file.
  List<PromptMessage> messages() => _template.render(<String, Object?>{
    ${names.map(_entry).join('\n    ')}
  });
}''';
  }

  /// the names of the public fields of [element] and its parents
  static Set<String> _fields(ClassElement element) {
    Set<String> names = <String>{};
    for (InterfaceType type in <InterfaceType>[
      element.thisType,
      ...element.allSupertypes,
    ]) {
      if (type.getMethod('messages') != null ||
          type.getGetter('messages') != null) {
        throw InvalidGenerationSourceError(
          '${element.name} has a member "messages". The build writes a method '
          'with this name, so use another name.',
          element: element,
        );
      }
      for (FieldElement field in type.element.fields) {
        // the second one: a field of a primary constructor
        bool declared =
            field.isOriginDeclaration || field.isOriginDeclaringFormalParameter;
        if (!declared || field.isStatic || field.isPrivate) continue;
        names.add(field.name!);
      }
    }
    return names;
  }

  static String _entry(String name) => '${_literal(name)}: this.$name,';

  /// one literal for each line of [source], so a diff is easy to read
  static String _lines(String source) =>
      source.split(RegExp(r'(?<=\n)')).map(_literal).join('\n    ');

  /// [text] as a Dart string. `$` and `'` in a template must not run as
  /// code.
  static String _literal(String text) {
    String escaped = text
        .replaceAll(r'\', r'\\')
        .replaceAll(r'$', r'\$')
        .replaceAll("'", r"\'")
        .replaceAll('\r', r'\r')
        .replaceAll('\n', r'\n');
    return "'$escaped'";
  }
}
