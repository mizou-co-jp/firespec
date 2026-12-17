// Everything the browser playground (web/) shows for one spec, computed with
// the same code the CLI uses. No dart:io, so it compiles to JavaScript.

import 'package:yaml/yaml.dart';

import 'check.dart';
import 'gen_dart.dart';
import 'gen_rules.dart';
import 'gen_ts.dart';
import 'spec.dart';

/// Checks [text] and, when it has no errors, generates Dart, TypeScript and
/// rules. Returns JSON-ready data:
///
/// ```
/// {ok, summary, issues: [{severity, path, message}],
///  dart: [{path, contents}], ts: [...], rules: [{path, contents}],
///  notes: [string]}
/// ```
Map<String, Object?> runPlayground(
  String text, {
  String source = 'firestore.yaml',
  UpdateCheck update = UpdateCheck.full,
}) {
  List<Map<String, Object?>> files(List<GeneratedFile> fs) => [
    for (final f in fs) {'path': f.path, 'contents': f.contents},
  ];
  Map<String, Object?> failed(List<Map<String, Object?>> issues) => {
    'ok': false,
    'summary': 'check failed',
    'issues': issues,
    'dart': const [],
    'ts': const [],
    'rules': const [],
    'notes': const [],
  };

  final Map<String, Object?> doc;
  try {
    doc = parseDocument(text, sourceUrl: source);
  } on YamlException catch (e) {
    return failed([
      {'severity': 'error', 'path': '#', 'message': 'not valid YAML: $e'},
    ]);
  } on FormatException catch (e) {
    return failed([
      {'severity': 'error', 'path': '#', 'message': e.message},
    ]);
  }
  final issues = [
    for (final i in checkDocument(doc))
      {'severity': i.severity.name, 'path': i.path, 'message': i.message},
  ];
  if (issues.any((i) => i['severity'] == 'error')) return failed(issues);
  final SpecModel model;
  try {
    model = buildModel(doc);
  } on FormatException catch (e) {
    return failed([
      ...issues,
      {'severity': 'error', 'path': '#', 'message': e.message},
    ]);
  }
  final rules = generateRules(model, source: source, update: update);
  return {
    'ok': true,
    'summary':
        'OK (${model.collections.length} collections, '
        '${model.objects.length} classes, ${model.enums.length} enums)',
    'issues': issues,
    'dart': files(generateDart(model, source: source)),
    'ts': files(generateTs(model, source: source)),
    'rules': [
      {'path': 'firestore.rules', 'contents': rules.text},
    ],
    'notes': [
      for (final n in rules.notes)
        '#/components/schemas/${n.schema}: ${n.message}',
      if (rules.encoderKinds.isNotEmpty)
        'the rules require real ${rules.encoderKinds.join(' / ')} values; '
            'pass a FirespecEncoder to toFirestore() or those writes are '
            'denied',
    ],
  };
}
