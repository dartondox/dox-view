import 'dart:convert';

import 'package:dox_view/dox_view.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() => ViewEngine.renderListener = null);

  test('renderListener gets the name and data of each render', () {
    List<String> seen = <String>[];
    ViewEngine.renderListener = (String name, Map<String, Object?> data) =>
        seen.add('$name ${data.keys}');
    ViewEngine engine = ViewEngine(
      MemoryTemplateLoader(<String, String>{'page': 'Hi {{ who }}'}),
    );
    expect(engine.render('page', <String, Object?>{'who': 'Ann'}), 'Hi Ann');
    expect(
      utf8.decode(engine.renderBytes('page', <String, Object?>{'who': 'Bo'})),
      'Hi Bo',
    );
    expect(seen, <String>['page (who)', 'page (who)']);
    ViewEngine.renderListener = (String n, Map<String, Object?> d) =>
        throw StateError('x');
    expect(engine.render('page', <String, Object?>{'who': 'C'}), 'Hi C');
  });
}
