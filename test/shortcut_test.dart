import 'dart:io';

import 'package:firespec/src/cli.dart';
import 'package:test/test.dart';

void main() {
  test('-dart and -ts are shortcuts for gen dart / gen ts', () async {
    final dir = await Directory.systemTemp.createTemp('firespec_short_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final out = StringBuffer();
    for (final flag in ['-dart', '-ts']) {
      final code = await runCli([
        flag,
        'example/firestore.yaml',
        '-o',
        '${dir.path}/$flag',
      ], io: CliIO(out: out, err: out));
      expect(code, 0, reason: '$out');
    }
    expect(File('${dir.path}/-dart/users.dart').existsSync(), isTrue);
    expect(File('${dir.path}/-ts/users.ts').existsSync(), isTrue);
    // A spec that fails check generates nothing.
    File('${dir.path}/bad.yaml').writeAsStringSync('openapi: 3.0.0\n');
    expect(
      await runCli([
        '-dart',
        '${dir.path}/bad.yaml',
        '-o',
        '${dir.path}/bad',
      ], io: CliIO(out: out, err: out)),
      1,
    );
    expect(Directory('${dir.path}/bad').existsSync(), isFalse);
  });
}
