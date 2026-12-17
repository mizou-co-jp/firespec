// `firespec check`: validates the OpenAPI 3.1 document and the
// `x-firestore-*` extensions.

import 'gen_rules.dart';
import 'spec.dart';

enum Severity { error, warning }

/// One problem found by [checkDocument].
class Issue {
  const Issue(this.severity, this.path, this.message);
  final Severity severity;

  /// JSON-pointer-like location, e.g. `#/components/schemas/User/properties/age`.
  final String path;
  final String message;

  @override
  String toString() => '${severity.name}: $path: $message';
}

const _jsonTypes = {
  'string',
  'integer',
  'number',
  'boolean',
  'object',
  'array',
  'null',
};

const _knownExtensions = {
  'x-firestore-collection',
  'x-firestore-type',
  'x-firestore-reference',
  'x-firestore-rules',
};

/// Keywords that make a schema's type known even without `type`.
const _typedKeywords = {r'$ref', 'enum', 'const', 'anyOf', 'oneOf', 'allOf'};

final _collectionSegment = RegExp(r'^[^/{}]+$');
final _wildcardSegment = RegExp(r'^\{[A-Za-z_][A-Za-z0-9_]*\}$');

/// Checks [doc] and returns every problem found (empty when valid).
List<Issue> checkDocument(Map<String, Object?> doc) {
  final issues = <Issue>[];
  void error(String path, String msg) =>
      issues.add(Issue(Severity.error, path, msg));
  void warn(String path, String msg) =>
      issues.add(Issue(Severity.warning, path, msg));

  final version = doc['openapi'];
  if (version is! String || !RegExp(r'^3\.1\.\d+$').hasMatch(version)) {
    error(
      '#/openapi',
      'must be an OpenAPI 3.1 version such as "3.1.0" '
          '(got ${version ?? 'nothing'})',
    );
  }
  final info = doc['info'];
  if (info is! Map) {
    error('#/info', 'is required');
  } else {
    if (info['title'] is! String) error('#/info/title', 'must be a string');
    if (info['version'] is! String) {
      error('#/info/version', 'must be a string (quote numbers like "1.0")');
    }
  }
  if (!doc.containsKey('paths') &&
      !doc.containsKey('components') &&
      !doc.containsKey('webhooks')) {
    error(
      '#',
      'OpenAPI 3.1 requires at least one of paths, components or '
          'webhooks',
    );
  }
  if (doc.containsKey('paths') && doc['paths'] is! Map) {
    error('#/paths', 'must be a mapping');
  }

  final components = doc['components'];
  if (components != null && components is! Map) {
    error('#/components', 'must be a mapping');
    return issues;
  }
  final schemasNode = (components as Map?)?['schemas'];
  if (schemasNode != null && schemasNode is! Map) {
    error('#/components/schemas', 'must be a mapping');
    return issues;
  }
  final schemas = (schemasNode as Map<String, Object?>?) ?? const {};

  // Collections, for uniqueness and for reference targets.
  final collections = <String, String>{}; // path -> schema name
  for (final MapEntry(:key, :value) in schemas.entries) {
    if (value is! Map) continue;
    final c = value['x-firestore-collection'];
    if (c == null) continue;
    final path = '#/components/schemas/$key/x-firestore-collection';
    if (c is! String || c.isEmpty) {
      error(path, 'must be a non-empty string');
      continue;
    }
    final problem = _collectionPathProblem(c);
    if (problem != null) error(path, problem);
    final other = collections[_normalizeCollection(c)];
    if (other != null) {
      error(path, 'collection "$c" is already used by schema "$other"');
    }
    collections[_normalizeCollection(c)] = key;
    if (!typeNames(value.cast<String, Object?>()).contains('object')) {
      error(
        '#/components/schemas/$key/type',
        'a collection document schema must have type: object',
      );
    }
  }
  if (collections.isEmpty) {
    warn(
      '#/components/schemas',
      'no schema has x-firestore-collection; nothing will be generated',
    );
  }

  void checkSchema(Object? node, String path, {bool topLevel = false}) {
    if (node is! Map) {
      error(path, 'a schema must be a mapping');
      return;
    }
    final s = node.cast<String, Object?>();

    for (final key in s.keys) {
      if (key.startsWith('x-firestore-') && !_knownExtensions.contains(key)) {
        warn(
          '$path/$key',
          'unknown Firestore extension (known: '
              '${_knownExtensions.join(', ')})',
        );
      }
    }
    if (!topLevel && s.containsKey('x-firestore-collection')) {
      error(
        '$path/x-firestore-collection',
        'only allowed on schemas directly under components.schemas',
      );
    }

    final ref = s[r'$ref'];
    if (ref != null) {
      if (ref is! String) {
        error('$path/\$ref', 'must be a string');
      } else if (!ref.startsWith(schemaRefPrefix)) {
        error(
          '$path/\$ref',
          'only local references to '
              '$schemaRefPrefix... are supported (got "$ref")',
        );
      } else if (!schemas.containsKey(ref.substring(schemaRefPrefix.length))) {
        error('$path/\$ref', 'points to a schema that does not exist: $ref');
      } else {
        final target = schemas[ref.substring(schemaRefPrefix.length)];
        final collection = target is Map
            ? target['x-firestore-collection']
            : null;
        if (collection != null) {
          error(
            '$path/\$ref',
            '$ref is the document schema of collection "$collection" and '
                'cannot be embedded. To point to a document, use '
                '`type: string, x-firestore-type: reference, '
                'x-firestore-reference: $collection`',
          );
        }
      }
    }

    final rawType = s['type'];
    final types = typeNames(s);
    if (rawType != null && rawType is! String && rawType is! List) {
      error('$path/type', 'must be a string or a list of strings');
    }
    for (final t in types) {
      if (!_jsonTypes.contains(t)) error('$path/type', 'unknown type "$t"');
    }
    final nonNull = types.where((t) => t != 'null').toList();

    final xt = s['x-firestore-type'];
    final hasTypeInfo =
        types.isNotEmpty || xt != null || s.keys.any(_typedKeywords.contains);
    if (!hasTypeInfo) {
      error(
        path,
        'the type is unknown: add `type`, `\$ref`, or '
        '`x-firestore-type: any` for values of any type',
      );
    }

    for (final key in const ['anyOf', 'oneOf', 'allOf']) {
      final list = s[key];
      if (list == null) continue;
      if (list is! List || list.isEmpty) {
        error('$path/$key', 'must be a non-empty list');
        continue;
      }
      if (key != 'allOf' && nullableWrapperTarget(s) != null) {
        // `anyOf: [{$ref: X}, {type: 'null'}]` is the supported form.
      } else {
        warn(
          '$path/$key',
          'generators treat $key as a value of any type; '
              'only [<schema>, {type: "null"}] is understood',
        );
      }
      for (final (i, sub) in list.indexed) {
        checkSchema(sub, '$path/$key/$i');
      }
    }

    if (xt != null) {
      if (xt is! String || !firestoreTypes.contains(xt)) {
        error(
          '$path/x-firestore-type',
          'unknown Firestore type "$xt" '
              '(expected one of ${firestoreTypes.join(', ')})',
        );
      } else {
        final expected = switch (xt) {
          'timestamp' || 'reference' || 'bytes' => 'string',
          'geopoint' => 'object',
          _ => null,
        };
        if (expected != null &&
            (nonNull.length != 1 || nonNull.single != expected)) {
          error(
            '$path/type',
            'x-firestore-type: $xt must be written as '
                'type: $expected (optionally with "null")',
          );
        }
        if (xt == 'timestamp' && s['format'] != 'date-time') {
          warn(
            '$path/format',
            'timestamps should have format: date-time so '
                'other OpenAPI tools see a date',
          );
        }
        if (xt == 'geopoint') {
          final props = s['properties'];
          final ok =
              props is Map &&
              props.keys.toSet().containsAll(['latitude', 'longitude']);
          if (!ok) {
            error(
              '$path/properties',
              'a geopoint must declare latitude and longitude properties',
            );
          }
        }
      }
    }

    final access = s['x-firestore-rules'];
    if (access != null) {
      final rp = '$path/x-firestore-rules';
      if (!topLevel || !s.containsKey('x-firestore-collection')) {
        warn(rp, 'only used on a collection document schema; ignored');
      }
      if (access is! Map || access.isEmpty) {
        error(
          rp,
          'must be a mapping such as '
          '{read: "request.auth != null", write: "..."}',
        );
      } else {
        for (final e in access.entries) {
          if (!accessRuleKeys.contains(e.key)) {
            error(
              '$rp/${e.key}',
              'unknown key (expected ${accessRuleKeys.join(', ')})',
            );
          } else if (e.value is! String || (e.value as String).trim().isEmpty) {
            error(
              '$rp/${e.key}',
              'must be a rules condition as a string, such as '
                  '"request.auth != null"',
            );
          }
        }
      }
    }

    for (final key in const ['minLength', 'maxLength']) {
      final v = s[key];
      if (v == null) continue;
      if (v is! int || v < 0) {
        error('$path/$key', 'must be a non-negative integer');
      } else if (!nonNull.contains('string') || s.containsKey('enum')) {
        warn('$path/$key', 'only checked on strings without enum; ignored');
      }
    }
    for (final key in const [
      'minimum',
      'maximum',
      'exclusiveMinimum',
      'exclusiveMaximum',
    ]) {
      final v = s[key];
      if (v == null) continue;
      if (v is! num) {
        error('$path/$key', 'must be a number');
      } else if (!nonNull.contains('integer') && !nonNull.contains('number')) {
        warn('$path/$key', 'only checked on integer and number; ignored');
      }
    }

    final target = s['x-firestore-reference'];
    if (target != null) {
      if (xt != 'reference') {
        error(
          '$path/x-firestore-reference',
          'only allowed together with x-firestore-type: reference',
        );
      }
      if (target is! String) {
        error('$path/x-firestore-reference', 'must be a collection path');
      } else if (!collections.containsKey(_normalizeCollection(target))) {
        error(
          '$path/x-firestore-reference',
          'refers to collection '
              '"$target", but no schema has that x-firestore-collection',
        );
      }
    }

    final enumValues = s['enum'];
    if (enumValues != null) {
      if (enumValues is! List || enumValues.isEmpty) {
        error('$path/enum', 'must be a non-empty list');
      } else {
        for (final v in enumValues) {
          final ok = switch (v) {
            null => types.contains('null'),
            String() => nonNull.contains('string'),
            int() => nonNull.contains('integer') || nonNull.contains('number'),
            num() => nonNull.contains('number'),
            bool() => nonNull.contains('boolean'),
            _ => false,
          };
          if (!ok) {
            error(
              '$path/enum',
              'value ${v ?? 'null'} does not match type '
                  '${types.isEmpty ? '(none)' : types.join('|')}',
            );
          }
        }
        if (nonNull.length == 1 && nonNull.single != 'string') {
          warn(
            '$path/enum',
            'only string enums become enum types; other '
                'enums are generated as the plain type',
          );
        }
      }
    }

    if (nonNull.contains('array')) {
      if (!s.containsKey('items')) {
        error('$path/items', 'an array must declare items');
      } else {
        checkSchema(s['items'], '$path/items');
      }
    }

    final props = s['properties'];
    if (props != null) {
      if (props is! Map) {
        error('$path/properties', 'must be a mapping');
      } else {
        for (final e in props.entries) {
          checkSchema(e.value, '$path/properties/${e.key}');
        }
        if (topLevel &&
            s.containsKey('x-firestore-collection') &&
            props.containsKey('id')) {
          warn(
            '$path/properties/id',
            'a field named "id" is generated as '
                '`idField`; `id` always holds the document ID',
          );
        }
      }
    }
    final required = s['required'];
    if (required != null) {
      if (required is! List) {
        error('$path/required', 'must be a list of property names');
      } else {
        for (final r in required) {
          if (props is! Map || !props.containsKey(r)) {
            error(
              '$path/required',
              '"$r" is required but not defined in '
                  'properties',
            );
          }
        }
      }
    }
    final ap = s['additionalProperties'];
    if (ap != null && ap is! bool) {
      checkSchema(ap, '$path/additionalProperties');
    }
    if (nonNull.contains('object') &&
        xt == null &&
        props == null &&
        ap == null) {
      warn(
        path,
        'an object without properties or additionalProperties is '
        'generated as a map of any values',
      );
    }
  }

  for (final e in schemas.entries) {
    checkSchema(e.value, '#/components/schemas/${e.key}', topLevel: true);
  }
  _checkCycles(schemas, error);

  // Type names: only meaningful once the document is otherwise valid.
  if (!issues.any((i) => i.severity == Severity.error)) {
    try {
      final model = buildModel(doc);
      for (final n in generateRules(model).notes) {
        warn('#/components/schemas/${n.schema}', 'rules: ${n.message}');
      }
      for (final r in model.renames) {
        warn(
          '#/components/schemas/${r.schema}',
          'type name "${r.wanted}" is already used; generated as '
              '"${r.used}" (rename a schema or property to choose the name)',
        );
      }
    } on FormatException catch (e) {
      error('#/components/schemas', e.message);
    }
  }
  return issues;
}

String? _collectionPathProblem(String path) {
  final segments = path.split('/');
  if (segments.any((s) => s.isEmpty)) {
    return 'collection path must not have empty segments: "$path"';
  }
  if (segments.length.isEven) {
    return 'a collection path has an odd number of segments '
        '(collection/{docId}/subcollection): "$path"';
  }
  for (final (i, seg) in segments.indexed) {
    if (i.isEven && !_collectionSegment.hasMatch(seg)) {
      return 'segment ${i + 1} ("$seg") must be a collection id';
    }
    if (i.isOdd && !_wildcardSegment.hasMatch(seg)) {
      return 'segment ${i + 1} ("$seg") must be a wildcard such as {userId}';
    }
  }
  return null;
}

/// `users/{uid}/posts` and `users/{userId}/posts` name the same collection.
String _normalizeCollection(String path) => [
  for (final (i, seg) in path.split('/').indexed) i.isOdd ? '{}' : seg,
].join('/');

/// Finds `$ref` chains that never reach a class schema (`A: {$ref: B}`,
/// `B: {$ref: A}`, or an array whose items are itself). A class schema
/// breaks a chain, so `Reply.children: [Reply]` is fine.
void _checkCycles(
  Map<String, Object?> schemas,
  void Function(String path, String msg) error,
) {
  final edges = <String, Set<String>>{
    for (final e in schemas.entries)
      if (e.value is Map && !isClassSchema((e.value as Map).cast()))
        e.key: referencedSchemas(e.value).where((t) {
          final target = schemas[t];
          return target is Map && !isClassSchema(target.cast());
        }).toSet(),
  };
  final reported = <String>{};
  for (final start in edges.keys) {
    if (reported.contains(start)) continue;
    // Depth-first search for a path from start back to start.
    List<String>? path;
    final seen = <String>{};
    bool visit(String node, List<String> trail) {
      for (final next in edges[node] ?? const <String>{}) {
        if (next == start) {
          path = [...trail, next];
          return true;
        }
        if (seen.add(next) && visit(next, [...trail, next])) return true;
      }
      return false;
    }

    if (visit(start, [start])) {
      reported.addAll(path!);
      error(
        '#/components/schemas/$start',
        'circular \$ref: ${path!.join(' -> ')} never reaches a type',
      );
    }
  }
}
