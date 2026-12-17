import 'dart:io';

import 'package:firespec/src/playground.dart';
import 'package:test/test.dart';

void main() {
  test('the playground output for the example and for a broken spec', () {
    final ok = runPlayground(File('example/firestore.yaml').readAsStringSync());
    expect(ok['ok'], isTrue);
    expect(ok['summary'], startsWith('OK (3 collections'));
    for (final key in ['dart', 'ts', 'rules']) {
      expect(ok[key] as List, isNotEmpty, reason: key);
    }
    // Same text as the CLI writes.
    expect(
      ((ok['rules'] as List).single as Map)['contents'],
      contains('function isValidUser(data) {'),
    );

    final broken = runPlayground('''
openapi: 3.1.0
info: {title: T, version: "1"}
components:
  schemas:
    User:
      type: object
      x-firestore-collection: users
      properties:
        home: {\$ref: "#/components/schemas/Missing"}
''');
    expect(broken['ok'], isFalse);
    expect(broken['dart'], isEmpty);
    expect('${broken['issues']}', contains('does not exist'));

    expect(runPlayground('a: [')['ok'], isFalse);
  });
}
