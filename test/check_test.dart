import 'dart:io';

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

  test('circular \$ref aliases are reported instead of overflowing', () async {
    const text = '''
openapi: 3.1.0
info: {title: Cycle, version: "1"}
components:
  schemas:
    U:
      type: object
      x-firestore-collection: u
      properties:
        a: {\$ref: "#/components/schemas/A"}
        l: {\$ref: "#/components/schemas/L"}
    A: {\$ref: "#/components/schemas/B"}
    B: {\$ref: "#/components/schemas/A"}
    L: {type: array, items: {\$ref: "#/components/schemas/L"}}
''';
    final doc = parseDocument(text);
    final errors = checkDocument(
      doc,
    ).where((i) => i.severity == Severity.error).map((i) => '$i').toList();
    expect(errors, [
      allOf(contains('schemas/A'), contains('circular')),
      allOf(contains('schemas/L'), contains('circular')),
    ]);
    expect(() => buildModel(doc), throwsFormatException);

    final dir = await Directory.systemTemp.createTemp('firespec_cycle_');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/c.yaml').writeAsStringSync(text);
    final err = StringBuffer();
    final code = await runCli([
      'check',
      '${dir.path}/c.yaml',
    ], io: CliIO(out: err, err: err));
    expect(code, 1);
    expect('$err', contains('circular'));
  });

  test('type names that collide are made unique with a warning', () {
    final doc = parseDocument('''
openapi: 3.1.0
info: {title: Names, version: "1"}
components:
  schemas:
    User:
      type: object
      x-firestore-collection: users
      properties:
        profile:
          type: object
          properties:
            bio: {type: string}
        role: {type: string, enum: [a, b]}
    UserProfile:
      type: object
      properties:
        avatar: {type: string}
    UserRole: {type: string, enum: [x, y]}
    FirespecGeoPoint:
      type: object
      properties:
        lat: {type: number}
''');
    final model = buildModel(doc);
    final names = [
      ...model.objects.map((o) => o.name),
      ...model.enums.map((e) => e.name),
    ];
    expect(names.toSet().length, names.length, reason: '$names');
    expect(
      names,
      containsAll(['UserProfile', 'UserProfile2', 'UserRole', 'UserRole2']),
    );
    expect(names, isNot(contains('FirespecGeoPoint')));
    final warnings = checkDocument(
      doc,
    ).where((i) => i.severity == Severity.warning).map((i) => '$i').toList();
    expect(
      warnings,
      unorderedMatches([
        contains('"UserProfile2"'),
        contains('"UserRole2"'),
        contains('"FirespecGeoPoint2"'),
      ]),
    );
  });
}
