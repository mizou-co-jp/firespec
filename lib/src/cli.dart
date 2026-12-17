// Command-line entry point, kept in lib/ so tests can call [runCli] in
// process.

import 'dart:io';

import 'package:args/args.dart';

import 'check.dart';
import 'gen_dart.dart';
import 'gen_ts.dart';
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
      case 'gen':
        return _gen(rest, io);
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

int _gen(List<String> args, CliIO io) {
  const usage = 'Usage: firespec gen <dart|ts> <spec.yaml> -o <dir>';
  final parser = ArgParser()
    ..addOption(
      'out',
      abbr: 'o',
      help:
          'Output directory (default: lib/firespec for dart, '
          'src/firespec for ts).',
    )
    ..addFlag(
      'converters',
      defaultsTo: true,
      help:
          'ts: also emit fromFirestore / toFirestore functions. '
          'Use --no-converters for types only.',
    );
  final opts = _parse(parser, args, usage);
  if (opts.flag('help')) {
    io.out
      ..writeln(usage)
      ..writeln(parser.usage);
    return 0;
  }
  if (opts.rest.length != 2) {
    throw UsageException('Expected a language and one spec file.', usage);
  }
  final [lang, path] = opts.rest;
  if (lang != 'dart' && lang != 'ts') {
    throw UsageException(
      'Unknown language "$lang" (expected dart or ts). '
      '`gen rules` is not available yet.',
      usage,
    );
  }
  final doc = _loadChecked(path, io, quiet: true);
  if (doc == null) {
    io.err.writeln('$path: fix the errors above (see `firespec check`).');
    return 1;
  }
  final model = buildModel(doc);
  final source = path.split(Platform.pathSeparator).last;
  final files = switch (lang) {
    'dart' => generateDart(model, source: source),
    _ => generateTs(model, source: source, converters: opts.flag('converters')),
  };
  final outDir = Directory(
    opts.option('out') ?? (lang == 'dart' ? 'lib/firespec' : 'src/firespec'),
  )..createSync(recursive: true);
  for (final f in files) {
    File('${outDir.path}/${f.path}').writeAsStringSync(f.contents);
  }
  io.out.writeln(
    'Generated ${files.length} files in ${outDir.path} '
    '(${model.collections.length} collections).',
  );
  return 0;
}
