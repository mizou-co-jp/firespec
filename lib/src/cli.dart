// Command-line entry point, kept in lib/ so tests can call [runCli] in
// process.

import 'dart:io';

import 'package:args/args.dart';

import 'check.dart';
import 'spec.dart';

const _usage = '''
Usage:
  firespec check <spec.yaml>
  firespec gen dart <spec.yaml> -o <dir>
  firespec gen ts <spec.yaml> -o <dir>
  firespec pull -p <PROJECT_ID> -o <spec.yaml>

Shortcuts:
  firespec -dart <spec.yaml> [-o <dir>]   same as `gen dart`
  firespec -ts <spec.yaml> [-o <dir>]     same as `gen ts`

Run `firespec <command> --help` for the options of a command.''';

/// Where the CLI writes. Tests pass buffers.
class CliIO {
  CliIO({StringSink? out, StringSink? err})
    : out = out ?? stdout,
      err = err ?? stderr;
  final StringSink out;
  final StringSink err;
}

/// Runs the CLI and returns the process exit code.
Future<int> runCli(List<String> args, {CliIO? io}) async {
  io ??= CliIO();
  final rewritten = _expandShortcuts(args);
  if (rewritten.isEmpty ||
      rewritten.first == '-h' ||
      rewritten.first == '--help' ||
      rewritten.first == 'help') {
    io.out.writeln(_usage);
    return rewritten.isEmpty ? 64 : 0;
  }
  final command = rewritten.first;
  final rest = rewritten.sublist(1);
  try {
    switch (command) {
      case 'check':
        return _check(rest, io);
      default:
        io.err
          ..writeln('Unknown command "$command".')
          ..writeln(_usage);
        return 64;
    }
  } on UsageException catch (e) {
    io.err
      ..writeln(e.message)
      ..writeln(e.usage);
    return 64;
  }
}

/// `-dart x.yaml` / `--dart` / `-ts` become `gen dart x.yaml` / `gen ts`.
List<String> _expandShortcuts(List<String> args) {
  if (args.isEmpty) return args;
  final lang = switch (args.first) {
    '-dart' || '--dart' => 'dart',
    '-ts' || '--ts' => 'ts',
    _ => null,
  };
  return lang == null ? args : ['gen', lang, ...args.sublist(1)];
}

class UsageException implements Exception {
  UsageException(this.message, this.usage);
  final String message;
  final String usage;
}

ArgResults _parse(ArgParser parser, List<String> args, String usage) {
  parser.addFlag('help', abbr: 'h', negatable: false, help: 'Show help.');
  try {
    return parser.parse(args);
  } on FormatException catch (e) {
    throw UsageException(e.message, '$usage\n${parser.usage}');
  }
}

/// Loads a spec and prints check results. Returns null when it has errors.
Map<String, Object?>? _loadChecked(
  String path,
  CliIO io, {
  bool quiet = false,
}) {
  final Map<String, Object?> doc;
  try {
    doc = loadDocument(path);
  } on FileSystemException catch (e) {
    io.err.writeln('Cannot read $path: ${e.osError?.message ?? e.message}');
    return null;
  } on FormatException catch (e) {
    io.err.writeln('$path is not valid YAML: ${e.message}');
    return null;
  }
  final issues = checkDocument(doc);
  for (final issue in issues) {
    if (quiet && issue.severity == Severity.warning) continue;
    (issue.severity == Severity.error ? io.err : io.out).writeln(issue);
  }
  if (issues.any((i) => i.severity == Severity.error)) return null;
  return doc;
}

int _check(List<String> args, CliIO io) {
  const usage = 'Usage: firespec check <spec.yaml>';
  final opts = _parse(ArgParser(), args, usage);
  if (opts.flag('help')) {
    io.out.writeln(usage);
    return 0;
  }
  if (opts.rest.length != 1) {
    throw UsageException('Expected one spec file.', usage);
  }
  final path = opts.rest.single;
  final doc = _loadChecked(path, io);
  if (doc == null) {
    io.err.writeln('$path: check failed.');
    return 1;
  }
  final model = buildModel(doc);
  io.out.writeln(
    '$path: OK (${model.collections.length} collections, '
    '${model.objects.length} classes, ${model.enums.length} enums).',
  );
  return 0;
}
