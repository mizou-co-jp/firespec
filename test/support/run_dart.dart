import 'dart:io';

import 'package:firespec/src/gen_dart.dart';

/// Writes [files] plus a `main.dart` containing [program] to a temporary
/// directory, runs it with the current Dart SDK and returns its stdout.
Future<String> runGeneratedDart(
  List<GeneratedFile> files,
  String program,
) async {
  final dir = await Directory.systemTemp.createTemp('firespec_dart_');
  try {
    for (final f in files) {
      File('${dir.path}/lib/${f.path}')
        ..createSync(recursive: true)
        ..writeAsStringSync(f.contents);
    }
    File('${dir.path}/main.dart').writeAsStringSync(program);
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'main.dart',
    ], workingDirectory: dir.path);
    if (result.exitCode != 0) {
      throw StateError('dart run failed:\n${result.stdout}\n${result.stderr}');
    }
    return (result.stdout as String).trim();
  } finally {
    dir.deleteSync(recursive: true);
  }
}
