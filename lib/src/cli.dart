// Command-line entry point, kept in lib/ so tests can call [runCli] in
// process.

import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';

import 'check.dart';
import 'gen_dart.dart';
import 'gen_rules.dart';
import 'gen_ts.dart';
import 'pull.dart';
import 'spec.dart';
import 'spec_io.dart';

const _usage = '''
Usage:
  firespec check <spec.yaml>
  firespec gen dart <spec.yaml> -o <dir>
  firespec gen ts <spec.yaml> -o <dir>
  firespec gen rules <spec.yaml> -o firestore.rules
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
Future<int> runCli(List<String> args, {CliIO? io, HttpSend? send}) async {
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
      case 'pull':
        return await _pull(rest, io, send);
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
  final SpecModel model;
  try {
    model = buildModel(doc);
  } on FormatException catch (e) {
    io.err.writeln('$path: ${e.message}');
    return 1;
  }
  io.out.writeln(
    '$path: OK (${model.collections.length} collections, '
    '${model.objects.length} classes, ${model.enums.length} enums).',
  );
  return 0;
}

int _gen(List<String> args, CliIO io) {
  const usage =
      'Usage: firespec gen <dart|ts> <spec.yaml> -o <dir>\n'
      '       firespec gen rules <spec.yaml> -o <file>';
  final parser = ArgParser()
    ..addOption(
      'out',
      abbr: 'o',
      help:
          'Output directory (default: lib/firespec for dart, '
          'src/firespec for ts). For rules, the output file '
          '(default: firestore.rules).',
    )
    ..addOption(
      'update',
      allowed: ['full', 'changed'],
      defaultsTo: 'full',
      help:
          'rules: what an update must pass. full checks the whole new '
          'document; changed checks only the top-level fields the write '
          'changes (diff().affectedKeys()) plus the key set.',
    )
    ..addFlag(
      'force',
      negatable: false,
      help:
          'rules: overwrite the output file even if firespec did not '
          'write it.',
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
  if (lang != 'dart' && lang != 'ts' && lang != 'rules') {
    throw UsageException(
      'Unknown target "$lang" (expected dart, ts or rules).',
      usage,
    );
  }
  final doc = _loadChecked(path, io, quiet: true);
  if (doc == null) {
    io.err.writeln('$path: fix the errors above (see `firespec check`).');
    return 1;
  }
  final SpecModel model;
  try {
    model = buildModel(doc);
  } on FormatException catch (e) {
    io.err.writeln('$path: ${e.message}');
    return 1;
  }
  final source = path.split(Platform.pathSeparator).last;
  if (lang == 'rules') {
    return _writeRules(model, source, opts, io);
  }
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
  // Files from an earlier run that this run no longer produces (a
  // collection was removed or renamed). Only our own files of this
  // language are touched.
  final current = {for (final f in files) f.path};
  final extension = lang == 'dart' ? '.dart' : '.ts';
  for (final entity in outDir.listSync()) {
    if (entity is! File) continue;
    final name = entity.uri.pathSegments.last;
    if (!name.endsWith(extension) || current.contains(name)) continue;
    if (_isGeneratedByFirespec(entity)) {
      entity.deleteSync();
      io.out.writeln('Removed ${entity.path}');
    }
  }
  io.out.writeln(
    'Generated ${files.length} files in ${outDir.path} '
    '(${model.collections.length} collections).',
  );
  return 0;
}

Future<int> _pull(List<String> args, CliIO io, HttpSend? send) async {
  const usage = 'Usage: firespec pull -p <PROJECT_ID> -o <spec.yaml>';
  final parser = ArgParser()
    ..addOption('project', abbr: 'p', help: 'GCP project id.')
    ..addOption(
      'database',
      abbr: 'd',
      defaultsTo: '(default)',
      help: 'Firestore database id.',
    )
    ..addOption('out', abbr: 'o', help: 'Spec file to write (default: stdout).')
    ..addMultiOption(
      'collection',
      abbr: 'c',
      help:
          'Collection to sample (repeatable). Default: every root '
          'collection. Subcollections: users/u1/posts.',
    )
    ..addOption(
      'max-docs',
      defaultsTo: '500',
      help: 'Maximum documents sampled per collection.',
    )
    ..addFlag(
      'enum',
      negatable: false,
      help: 'Turn strings with few repeating values into enums.',
    )
    ..addOption(
      'enum-threshold',
      defaultsTo: '20',
      help: 'Max distinct values for an enum.',
    )
    ..addOption(
      'service-account',
      help:
          'Service account JSON passed to gcloud as '
          'GOOGLE_APPLICATION_CREDENTIALS.',
    )
    ..addOption(
      'from-json',
      help:
          'Read REST documents from a JSON file shaped like '
          '{"users": [<document>, ...]} instead of calling Firestore.',
    );
  final opts = _parse(parser, args, usage);
  if (opts.flag('help')) {
    io.out
      ..writeln(usage)
      ..writeln(parser.usage);
    return 0;
  }
  if (opts.rest.isNotEmpty) {
    throw UsageException('Unexpected arguments: ${opts.rest.join(' ')}', usage);
  }
  final maxDocs = int.tryParse(opts.option('max-docs')!);
  final threshold = int.tryParse(opts.option('enum-threshold')!);
  if (maxDocs == null || maxDocs < 1 || threshold == null) {
    throw UsageException(
      '--max-docs and --enum-threshold take numbers.',
      usage,
    );
  }
  final collections = opts.multiOption('collection');

  final Map<String, Object?> spec;
  final fromJson = opts.option('from-json');
  if (fromJson != null) {
    Object? parsed;
    try {
      parsed = jsonDecode(File(fromJson).readAsStringSync());
    } on FileSystemException catch (e) {
      io.err.writeln(
        'Cannot read $fromJson: ${e.osError?.message ?? e.message}',
      );
      return 66;
    } on FormatException catch (e) {
      io.err.writeln('$fromJson is not valid JSON: ${e.message}');
      return 65;
    }
    if (parsed is! Map<String, Object?> ||
        parsed.values.any((v) => v is! List)) {
      io.err.writeln(
        '--from-json must contain an object of collection -> '
        'array of documents.',
      );
      return 65;
    }
    spec = inferSpec(
      {
        for (final e in parsed.entries)
          if (collections.isEmpty || collections.contains(e.key))
            e.key: (e.value as List).cast<Map<String, Object?>>(),
      },
      title: opts.option('project') ?? 'Firestore',
      enums: opts.flag('enum'),
      enumThreshold: threshold,
    );
  } else {
    final project = opts.option('project');
    if (project == null) {
      throw UsageException('--project is required.', usage);
    }
    if (send == null) {
      final token = await gcloudAccessToken(
        serviceAccount: opts.option('service-account'),
      );
      if (token == null) {
        io.err.writeln(
          'Failed to get an access token via gcloud. Install the Google '
          'Cloud CLI and run `gcloud auth application-default login`.',
        );
        return 1;
      }
      send = httpSend(token);
    }
    try {
      spec = await pullSpec(
        FirestoreRest(
          project: project,
          database: opts.option('database')!,
          send: send,
        ),
        collections: collections.isEmpty ? null : collections,
        maxDocuments: maxDocs,
        enums: opts.flag('enum'),
        enumThreshold: threshold,
        log: io.err.writeln,
      );
    } on HttpException catch (e) {
      io.err.writeln(e.message);
      return 1;
    }
  }

  final schemas = (spec['components'] as Map)['schemas'] as Map;
  if (schemas.isEmpty) {
    io.err.writeln('No documents found.');
    return 1;
  }
  final yaml = toYaml(spec);
  final out = opts.option('out');
  if (out == null) {
    io.out.write(yaml);
  } else {
    File(out)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(yaml);
    io.err.writeln('Wrote $out (${schemas.length} collections).');
  }
  return 0;
}

int _writeRules(SpecModel model, String source, ArgResults opts, CliIO io) {
  final out = File(opts.option('out') ?? 'firestore.rules');
  if (out.existsSync() && !opts.flag('force') && !_isGeneratedByFirespec(out)) {
    io.err.writeln(
      '${out.path} exists and was not generated by firespec; '
      'use --force to overwrite it, or -o to write elsewhere.',
    );
    return 1;
  }
  final result = generateRules(
    model,
    source: source,
    update: UpdateCheck.values.byName(opts.option('update')!),
  );
  for (final n in result.notes) {
    io.out.writeln('warning: #/components/schemas/${n.schema}: ${n.message}');
  }
  if (result.encoderKinds.isNotEmpty) {
    io.out.writeln(
      'note: the rules require real ${result.encoderKinds.join(' / ')} '
      'values; pass a FirespecEncoder to toFirestore() or those writes are '
      'denied (see README, gen rules).',
    );
  }
  out
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(result.text);
  io.out.writeln(
    'Generated ${out.path} (${model.collections.length} collections, '
    'update check: ${opts.option('update')}).',
  );
  return 0;
}

bool _isGeneratedByFirespec(File file) {
  final raf = file.openSync();
  try {
    final head = utf8.decode(raf.readSync(64), allowMalformed: true);
    return head.startsWith('// GENERATED by firespec');
  } finally {
    raf.closeSync();
  }
}
