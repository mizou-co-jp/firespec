import 'dart:convert';
import 'dart:io';

import 'package:firespec/src/cli.dart';
import 'package:test/test.dart';

/// Path to TypeScript's `tsc` (the JS file run with node). Set
/// FIRESPEC_TSC to enable the compile-and-run test.
final _tsc = Platform.environment['FIRESPEC_TSC'];

void main() {
  test(
    'gen ts emits types and converters that import no Firebase SDK',
    () async {
      final dir = await Directory.systemTemp.createTemp('firespec_ts_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final out = StringBuffer();
      final code = await runCli([
        'gen',
        'ts',
        'example/firestore.yaml',
        '-o',
        '${dir.path}/src',
      ], io: CliIO(out: out, err: out));
      expect(code, 0, reason: '$out');
      final users = File('${dir.path}/src/users.ts').readAsStringSync();
      expect(users, contains('export interface User {'));
      expect(users, contains('  lastLogin?: Date | null;'));
      expect(
        users,
        contains("export type UserRole = 'admin' | 'member' | 'guest';"),
      );
      expect(users, contains('export function userFromFirestore('));
      for (final f in Directory('${dir.path}/src').listSync()) {
        final text = File(f.path).readAsStringSync();
        final imports = RegExp(r"from '([^']+)'").allMatches(text);
        expect(
          imports.map((m) => m[1]).where((m) => !m!.startsWith('./')),
          isEmpty,
          reason: f.path,
        );
      }

      if (_tsc == null) {
        markTestSkipped('FIRESPEC_TSC not set: skipped compiling with tsc');
        return;
      }
      File('${dir.path}/package.json').writeAsStringSync('{"type":"module"}');
      File(
        '${dir.path}/tsconfig.json',
      ).writeAsStringSync(File('example/ts/tsconfig.json').readAsStringSync());
      final tsc = await Process.run('node', [
        _tsc!,
        '-p',
        '.',
      ], workingDirectory: dir.path);
      expect(tsc.exitCode, 0, reason: '${tsc.stdout}${tsc.stderr}');
      File('${dir.path}/run.mjs').writeAsStringSync(r'''
import { userFromFirestore, userToFirestore, teamFromFirestore, teamToFirestore } from './dist/index.js';
const ts = { toDate: () => new Date(Date.UTC(2026, 0, 2)) };
const user = userFromFirestore({
  displayName: 'Ada', role: 'admin', createdAt: ts, team: { path: 'teams/t1' },
  tags: ['a'], email: null, avatar: 'AQI=', settings: { notifications: true },
}, 'u1');
const team = teamFromFirestore({
  name: 'Core', members: ['projects/p/databases/(default)/documents/users/u1'],
  location: { latitude: 35.5, longitude: 139.7 }, scores: { q1: 3 },
}, 't1');
const encoder = { timestamp: (d) => d.getTime(), bytes: (b) => Array.from(b) };
console.log(JSON.stringify({ user: userToFirestore(user, encoder), team: teamToFirestore(team), id: user.id }));
let error = '';
try { userFromFirestore({ ...user, role: 'owner' }); } catch (e) { error = e.message; }
console.log(error);
''');
      final run = await Process.run('node', [
        'run.mjs',
      ], workingDirectory: dir.path);
      expect(run.exitCode, 0, reason: '${run.stderr}');
      final lines = (run.stdout as String).trim().split('\n');
      expect(jsonDecode(lines[0]), {
        'user': {
          'displayName': 'Ada',
          'role': 'admin',
          'createdAt': DateTime.utc(2026, 1, 2).millisecondsSinceEpoch,
          'team': 'teams/t1',
          'tags': ['a'],
          'email': null,
          'avatar': [1, 2],
          'settings': {'notifications': true},
        },
        'team': {
          'name': 'Core',
          'members': ['users/u1'],
          'location': {'latitude': 35.5, 'longitude': 139.7},
          'scores': {'q1': 3},
        },
        'id': 'u1',
      });
      expect(lines[1], contains('Expected one of admin, member, guest'));
    },
  );
}
