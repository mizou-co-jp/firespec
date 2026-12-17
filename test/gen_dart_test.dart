import 'dart:convert';
import 'dart:io';

import 'package:firespec/src/cli.dart';
import 'package:firespec/src/gen_dart.dart';
import 'package:firespec/src/spec.dart';
import 'package:firespec/src/spec_io.dart';
import 'package:test/test.dart';

import 'support/run_dart.dart';

void main() {
  test('gen dart writes one library and part per collection', () async {
    final dir = await Directory.systemTemp.createTemp('firespec_gen_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final out = StringBuffer();
    final code = await runCli([
      'gen',
      'dart',
      'example/firestore.yaml',
      '-o',
      dir.path,
    ], io: CliIO(out: out, err: out));
    expect(code, 0, reason: '$out');
    final names = dir.listSync().map((f) => f.uri.pathSegments.last).toSet();
    expect(names, {
      'firespec_runtime.dart',
      'schemas.dart',
      'users.dart',
      'users.firestore.dart',
      'teams.dart',
      'teams.firestore.dart',
      'posts.dart',
      'posts.firestore.dart',
    });
  });

  test('generated classes read SDK-like values and write them back', () async {
    final model = buildModel(loadDocument('example/firestore.yaml'));
    final output = await runGeneratedDart(generateDart(model), r'''
import 'dart:convert';
import 'dart:typed_data';

import 'lib/firespec_runtime.dart';
import 'lib/schemas.dart';
import 'lib/teams.dart';
import 'lib/users.dart';

// Stand-ins for cloud_firestore's Timestamp, DocumentReference, GeoPoint.
class Timestamp {
  Timestamp(this.date);
  final DateTime date;
  DateTime toDate() => date;
}

class DocRef {
  DocRef(this.path);
  final String path;
}

class GeoPoint {
  GeoPoint(this.latitude, this.longitude);
  final double latitude;
  final double longitude;
}

void main() {
  final user = User.fromFirestore({
    'displayName': 'Ada',
    'role': 'admin',
    'createdAt': Timestamp(DateTime.utc(2026, 1, 2)),
    'team': DocRef('teams/t1'),
    'tags': ['a', 'b'],
    'address': {'city': 'Tokyo'},
    'avatar': Uint8List.fromList([1, 2]),
    'settings': {'notifications': true, 'theme': 'dark'},
    'email': null,
  }, id: 'u1');
  final team = Team.fromFirestore({
    'name': 'Core',
    'members': ['projects/p/databases/(default)/documents/users/u1'],
    'location': GeoPoint(35.5, 139.7),
    'scores': {'q1': 3},
  }, id: 't1');
  final encoder = FirespecEncoder(
    timestamp: (d) => d.millisecondsSinceEpoch,
    reference: (p) => 'ref:$p',
  );
  print(jsonEncode({
    'user': user.toFirestore(encoder),
    'team': team.toFirestore(),
    'role': user.role == UserRole.admin,
    'address': user.address is Address,
  }));
}
''');
    expect(jsonDecode(output), {
      'user': {
        'displayName': 'Ada',
        'role': 'admin',
        'createdAt': DateTime.utc(2026, 1, 2).millisecondsSinceEpoch,
        'team': 'ref:teams/t1',
        'tags': ['a', 'b'],
        'address': {'city': 'Tokyo'},
        'avatar': [1, 2],
        'settings': {'notifications': true, 'theme': 'dark'},
      },
      'team': {
        'name': 'Core',
        'members': ['users/u1'],
        'location': {'latitude': 35.5, 'longitude': 139.7},
        'scores': {'q1': 3.0},
      },
      'role': true,
      'address': true,
    });
  });

  test('gen removes files it generated before but no longer does', () async {
    final dir = await Directory.systemTemp.createTemp('firespec_stale_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final out = StringBuffer();
    Future<int> gen(String spec) => runCli([
      'gen',
      'dart',
      spec,
      '-o',
      '${dir.path}/out',
    ], io: CliIO(out: out, err: out));
    expect(await gen('example/firestore.yaml'), 0, reason: '$out');
    File('${dir.path}/out/mine.dart').writeAsStringSync('// my own code\n');
    final smaller = File('example/firestore.yaml')
        .readAsStringSync()
        .replaceFirst('x-firestore-collection: users/{userId}/posts', '');
    File('${dir.path}/small.yaml').writeAsStringSync(smaller);
    out.clear();
    expect(await gen('${dir.path}/small.yaml'), 0, reason: '$out');
    final names = Directory(
      '${dir.path}/out',
    ).listSync().map((f) => f.uri.pathSegments.last).toSet();
    expect(names, isNot(contains('posts.dart')));
    expect(names, isNot(contains('posts.firestore.dart')));
    expect(names, containsAll(['mine.dart', 'users.dart', 'schemas.dart']));
    expect(
      '$out'.split('\n').where((l) => l.startsWith('Removed ')).length,
      2,
      reason: '$out',
    );
  });
}
