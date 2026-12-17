import 'package:firespec/src/check.dart';
import 'package:firespec/src/cli.dart';
import 'package:firespec/src/spec.dart';
import 'package:test/test.dart';

void main() {
  test('the example spec passes check', () async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runCli([
      'check',
      'example/firestore.yaml',
    ], io: CliIO(out: out, err: err));
    expect(err.toString(), isEmpty);
    expect(code, 0);
    expect(out.toString(), contains('OK (3 collections'));
  });

  test('check reports broken references and unknown types', () {
    final doc = parseDocument('''
openapi: 3.0.3
info: {title: Broken, version: "1"}
components:
  schemas:
    User:
      type: object
      x-firestore-collection: users
      required: [name, missing]
      properties:
        name: {type: string}
        team: {type: string, x-firestore-type: reference, x-firestore-reference: teams}
        home: {\$ref: "#/components/schemas/Address"}
        when: {type: integer, x-firestore-type: timestamp}
        mystery: {description: no type at all}
        place: {type: object, x-firestore-type: location}
        list: {type: array}
''');
    final errors = checkDocument(doc)
        .where((i) => i.severity == Severity.error)
        .map((i) => i.toString())
        .toList();
    expect(errors, [
      contains('#/openapi'),
      contains('"teams", but no schema has that x-firestore-collection'),
      contains('#/components/schemas/Address'),
      contains('x-firestore-type: timestamp must be written as type: string'),
      contains('properties/mystery: the type is unknown'),
      contains('unknown Firestore type "location"'),
      contains('list/items: an array must declare items'),
      contains('"missing" is required but not defined'),
    ]);
  });

  test('embedding a collection schema with \$ref is an error', () {
    final doc = parseDocument('''
openapi: 3.1.0
info: {title: Embed, version: "1"}
components:
  schemas:
    User:
      type: object
      x-firestore-collection: users
      properties:
        owner: {\$ref: "#/components/schemas/Team"}
        teams: {type: array, items: {\$ref: "#/components/schemas/Team"}}
    Team:
      type: object
      x-firestore-collection: teams
      properties:
        title: {type: string}
''');
    final errors = checkDocument(
      doc,
    ).where((i) => i.severity == Severity.error).map((i) => '$i').toList();
    expect(errors, [
      allOf(contains('owner/\$ref'), contains('x-firestore-type: reference')),
      allOf(contains('items/\$ref'), contains('x-firestore-type: reference')),
    ]);
  });
}
