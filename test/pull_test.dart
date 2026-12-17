import 'dart:convert';
import 'dart:io';

import 'package:firespec/src/check.dart';
import 'package:firespec/src/cli.dart';
import 'package:firespec/src/gen_dart.dart';
import 'package:firespec/src/pull.dart';
import 'package:firespec/src/spec.dart';
import 'package:firespec/src/spec_io.dart';
import 'package:test/test.dart';

import 'support/rest_fixture.dart';
import 'support/run_dart.dart';

Future<String> _pullToFile(
  Directory dir, {
  List<String> extra = const [],
}) async {
  final path = '${dir.path}/firestore.yaml';
  final err = StringBuffer();
  final code = await runCli(
    ['pull', '-p', project, '-o', path, ...extra],
    io: CliIO(out: err, err: err),
    send: fakeSend,
  );
  expect(code, 0, reason: '$err');
  return path;
}

void main() {
  late Directory dir;
  setUp(
    () async => dir = await Directory.systemTemp.createTemp('firespec_pull_'),
  );
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'pull samples every collection over REST and writes a valid spec',
    () async {
      final path = await _pullToFile(dir, extra: ['--enum']);
      final out = StringBuffer();
      expect(
        await runCli(['check', path], io: CliIO(out: out, err: out)),
        0,
        reason: '$out\n${File(path).readAsStringSync()}',
      );

      final schemas =
          (loadDocument(path)['components'] as Map)['schemas'] as Map;
      final user = schemas['User'] as Map;
      expect(user['x-firestore-collection'], 'users');
      expect(user['required'], [
        'createdAt',
        'displayName',
        'history',
        'lastLogin',
        'profile',
        'role', //
        'score', 'tags', 'team',
      ]);
      final props = user['properties'] as Map;
      expect(props['role'], {
        'type': 'string',
        'enum': ['admin', 'member'],
      });
      expect(props['lastLogin'], {
        'type': ['string', 'null'],
        'format': 'date-time',
        'x-firestore-type': 'timestamp',
      });
      expect(props['team'], {
        'type': 'string',
        'x-firestore-type': 'reference',
        'x-firestore-reference': 'teams',
      });
      final team = (schemas['Team'] as Map)['properties'] as Map;
      // 25 distinct keys: a map with arbitrary keys, not 25 properties.
      expect(team['scores'], {
        'type': 'object',
        'additionalProperties': {'type': 'integer', 'format': 'int64'},
      });
      expect((team['location'] as Map)['x-firestore-type'], 'geopoint');
    },
  );

  test('pull -> gen dart keeps every value and type (round trip)', () async {
    final path = await _pullToFile(dir);
    final model = buildModel(loadDocument(path));

    // The spec's view of the users collection.
    final user = model.collections.firstWhere((c) => c.collection == 'users');
    String describe(FType t) => switch (t) {
      PrimitiveType p => p.kind,
      EnumType() => 'enum',
      FirestoreType f => f.target == null ? f.kind : '${f.kind}->${f.target}',
      ArrayType a =>
        'array<${describe(a.items)}${a.items.nullable ? '?' : ''}>',
      MapType m => 'map<${describe(m.values)}>',
      ObjectRefType o => o.model.name,
    };
    expect(
      {
        for (final p in user.properties)
          p.key:
              '${describe(p.type)}${p.type.nullable ? '?' : ''}'
              '${p.required ? '' : ' (optional)'}',
      },
      {
        'age': 'integer (optional)',
        'avatar': 'bytes (optional)',
        'createdAt': 'timestamp',
        'displayName': 'string',
        'history': 'array<timestamp?>',
        'lastLogin': 'timestamp?',
        'profile': 'UserProfile',
        'role': 'string',
        'score': 'number',
        'tags': 'array<string>',
        'team': 'reference->teams',
      },
    );

    // Read the original REST documents with the generated classes, write
    // them back, and compare with what Firestore returned.
    final output = await runGeneratedDart(
      generateDart(model),
      _roundTripProgram(jsonEncode(documents)),
    );
    final written = jsonDecode(output) as Map<String, Object?>;
    for (final MapEntry(:key, :value) in documents.entries) {
      expect(
        _normalize(written[key]),
        _normalize([for (final d in value) d['fields']]),
        reason: key,
      );
    }
  });

  test('subcollections of different parents become one schema', () async {
    final err = StringBuffer();
    final path = '${dir.path}/sub.yaml';
    File('${dir.path}/docs.json').writeAsStringSync(
      jsonEncode({
        'users/u1/posts': [
          doc('users/u1/posts/p1', {'t': s('a')}),
        ],
        'users/u2/posts': [
          doc('users/u2/posts/p2', {'t': s('b'), 'n': i(1)}),
        ],
      }),
    );
    expect(
      await runCli([
        'pull',
        '--from-json',
        '${dir.path}/docs.json',
        '-o',
        path,
      ], io: CliIO(out: err, err: err)),
      0,
      reason: '$err',
    );
    expect(
      await runCli(['check', path], io: CliIO(out: err, err: err)),
      0,
      reason: '$err',
    );
    final schemas = (loadDocument(path)['components'] as Map)['schemas'] as Map;
    expect(schemas.keys, ['Post']);
    final post = schemas['Post'] as Map;
    expect(post['x-firestore-collection'], 'users/{userId}/posts');
    expect(post['required'], ['t']);
  });

  test('--enum keeps null in the enum of a nullable field', () {
    final spec = inferSpec({
      'users': [
        doc('users/a', {'role': s('admin')}),
        doc('users/b', {'role': s('member')}),
        doc('users/c', {'role': s('member')}),
        doc('users/d', {'role': nul}),
      ],
    }, enums: true);
    final user = (spec['components'] as Map)['schemas']['User'] as Map;
    expect((user['properties'] as Map)['role'], {
      'type': ['string', 'null'],
      'enum': ['admin', 'member', null],
    });
    final doc2 = parseDocument(toYaml(spec));
    expect(
      checkDocument(doc2).where((i) => i.severity == Severity.error),
      isEmpty,
    );
    expect(buildModel(doc2).enums.single.values, ['admin', 'member']);
  });
}

/// Timestamps are compared as instants (the text form may differ).
Object? _normalize(Object? v) {
  if (v is Map) {
    if (v['timestampValue'] is String) {
      return {
        'timestampValue': DateTime.parse(
          v['timestampValue'] as String,
        ).toUtc().microsecondsSinceEpoch,
      };
    }
    return {for (final e in v.entries) e.key: _normalize(e.value)};
  }
  if (v is List) return v.map(_normalize).toList();
  return v;
}

String _roundTripProgram(String documentsJson) =>
    '''
import 'dart:convert';
import 'dart:typed_data';

import 'lib/firespec_runtime.dart';
import 'lib/teams.dart';
import 'lib/users.dart';

const root = '$root';

class Ref {
  Ref(this.path);
  final String path;
}

// REST Value -> what a client hands to fromFirestore.
Object? decode(Object? v) {
  final m = v as Map<String, dynamic>;
  if (m.containsKey('nullValue')) return null;
  if (m.containsKey('stringValue')) return m['stringValue'];
  if (m.containsKey('booleanValue')) return m['booleanValue'];
  if (m.containsKey('integerValue')) return int.parse(m['integerValue']);
  if (m.containsKey('doubleValue')) return (m['doubleValue'] as num).toDouble();
  if (m.containsKey('timestampValue')) return m['timestampValue'];
  if (m.containsKey('referenceValue')) return m['referenceValue'];
  if (m.containsKey('geoPointValue')) return m['geoPointValue'];
  if (m.containsKey('bytesValue')) return m['bytesValue'];
  if (m.containsKey('mapValue')) {
    final f = (m['mapValue'] as Map)['fields'] as Map? ?? {};
    return {for (final e in f.entries) e.key as String: decode(e.value)};
  }
  final values = (m['arrayValue'] as Map)['values'] as List? ?? [];
  return values.map(decode).toList();
}

// What toFirestore produced -> REST Value.
Object? encode(Object? v) {
  if (v == null) return {'nullValue': null};
  if (v is String) return {'stringValue': v};
  if (v is bool) return {'booleanValue': v};
  if (v is int) return {'integerValue': '\$v'};
  if (v is double) return {'doubleValue': v};
  if (v is DateTime) return {'timestampValue': v.toUtc().toIso8601String()};
  if (v is Ref) return {'referenceValue': '\$root/\${v.path}'};
  if (v is FirespecGeoPoint) {
    return {'geoPointValue': {'latitude': v.latitude, 'longitude': v.longitude}};
  }
  if (v is Uint8List) return {'bytesValue': base64.encode(v)};
  if (v is Map) {
    return {'mapValue': v.isEmpty ? {} : {'fields': {for (final e in v.entries) e.key: encode(e.value)}}};
  }
  final list = v as List;
  return {'arrayValue': list.isEmpty ? {} : {'values': list.map(encode).toList()}};
}

Map<String, dynamic> fields(Map<String, dynamic> doc) =>
    decode({'mapValue': doc}) as Map<String, dynamic>;

void main() {
  final docs = jsonDecode(r\'\'\'$documentsJson\'\'\') as Map<String, dynamic>;
  final encoder = FirespecEncoder(reference: Ref.new, geoPoint: (g) => g);
  String id(Map d) => (d['name'] as String).split('/').last;
  Object? out(Map<String, dynamic> m) =>
      (encode(m) as Map)['mapValue']['fields'] ?? {};
  print(jsonEncode({
    'users': [
      for (final d in docs['users'])
        out(User.fromFirestore(fields(d), id: id(d)).toFirestore(encoder)),
    ],
    'teams': [
      for (final d in docs['teams'])
        out(Team.fromFirestore(fields(d), id: id(d)).toFirestore(encoder)),
    ],
  }));
}
''';
