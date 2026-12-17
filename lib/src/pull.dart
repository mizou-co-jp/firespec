// `firespec pull`: samples documents through the Firestore REST API and
// infers an OpenAPI 3.1 spec. The token handling and paging follow
// firestore_entity_gen's `gen_from_firestore`.

import 'dart:convert';
import 'dart:io';

import 'naming.dart';

/// Sends one REST request and returns the decoded JSON body. Tests pass a
/// fake; [httpSend] is the real one.
typedef HttpSend =
    Future<Map<String, Object?>> Function(
      String method,
      Uri url, {
      Map<String, Object?>? body,
    });

/// Gets an access token from gcloud's Application Default Credentials
/// (`gcloud auth application-default login`). Returns null when gcloud is
/// missing or not logged in.
Future<String?> gcloudAccessToken({String? serviceAccount}) async {
  final env = <String, String>{
    'GOOGLE_APPLICATION_CREDENTIALS': ?serviceAccount,
  };
  try {
    final result = await Process.run('gcloud', [
      'auth',
      'application-default',
      'print-access-token',
    ], environment: env);
    if (result.exitCode != 0) return null;
    final token = (result.stdout as String).trim();
    return token.isEmpty ? null : token;
  } on ProcessException {
    return null;
  }
}

/// A [HttpSend] that calls the network with a bearer [token].
HttpSend httpSend(String token) =>
    (String method, Uri url, {Map<String, Object?>? body}) async {
      final client = HttpClient();
      try {
        final request = await client.openUrl(method, url);
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        final text = await response.transform(utf8.decoder).join();
        if (response.statusCode != 200) {
          throw HttpException(
            'Firestore returned ${response.statusCode}: $text',
            uri: url,
          );
        }
        return text.isEmpty
            ? const {}
            : jsonDecode(text) as Map<String, Object?>;
      } finally {
        client.close();
      }
    };

/// The parts of the Firestore REST API that `pull` needs.
class FirestoreRest {
  FirestoreRest({
    required this.project,
    this.database = '(default)',
    required this.send,
  });

  final String project;
  final String database;
  final HttpSend send;

  String get _documents =>
      '/v1/projects/$project/databases/$database/documents';

  /// Root collection IDs.
  Future<List<String>> listCollectionIds() async {
    final ids = <String>[];
    String? pageToken;
    do {
      final json = await send(
        'POST',
        Uri.https('firestore.googleapis.com', '$_documents:listCollectionIds'),
        body: {'pageSize': 300, 'pageToken': ?pageToken},
      );
      ids.addAll((json['collectionIds'] as List? ?? const []).cast<String>());
      pageToken = json['nextPageToken'] as String?;
    } while (pageToken != null && pageToken.isNotEmpty);
    return ids;
  }

  /// Up to [maxDocuments] documents of [collection].
  Future<List<Map<String, Object?>>> listDocuments(
    String collection, {
    int maxDocuments = 500,
  }) async {
    final docs = <Map<String, Object?>>[];
    String? pageToken;
    do {
      final pageSize = (maxDocuments - docs.length).clamp(1, 300);
      final json = await send(
        'GET',
        Uri.https('firestore.googleapis.com', '$_documents/$collection', {
          'pageSize': '$pageSize',
          'pageToken': ?pageToken,
        }),
      );
      docs.addAll(
        (json['documents'] as List? ?? const []).cast<Map<String, Object?>>(),
      );
      pageToken = json['nextPageToken'] as String?;
    } while (pageToken != null &&
        pageToken.isNotEmpty &&
        docs.length < maxDocuments);
    return docs;
  }
}

/// Samples [collections] (or every root collection) and returns the
/// inferred spec.
Future<Map<String, Object?>> pullSpec(
  FirestoreRest rest, {
  List<String>? collections,
  int maxDocuments = 500,
  bool enums = false,
  int enumThreshold = 20,
  void Function(String message)? log,
}) async {
  final ids = collections ?? await rest.listCollectionIds();
  final byCollection = <String, List<Map<String, Object?>>>{};
  for (final id in ids) {
    final docs = await rest.listDocuments(id, maxDocuments: maxDocuments);
    log?.call('$id: ${docs.length} documents');
    if (docs.isNotEmpty) byCollection[id] = docs;
  }
  return inferSpec(
    byCollection,
    title: rest.project,
    enums: enums,
    enumThreshold: enumThreshold,
  );
}

/// Infers an OpenAPI 3.1 document from REST documents grouped by
/// collection path.
///
/// * A field present in every document is `required`.
/// * A field that was ever `null` gets `type: [<type>, "null"]`.
/// * Values of different kinds (other than integer + double, which become
///   `number`) become `x-firestore-type: any`.
/// * Maps with more than [mapThreshold] distinct keys become
///   `additionalProperties` instead of fixed properties.
/// * With [enums], strings that repeat and have at most [enumThreshold]
///   distinct values become an `enum`.
Map<String, Object?> inferSpec(
  Map<String, List<Map<String, Object?>>> byCollection, {
  String title = 'Firestore',
  bool enums = false,
  int enumThreshold = 20,
  int mapThreshold = 20,
}) {
  final known = byCollection.keys.map(_normalize).toSet();
  final ctx = _Context(
    enums: enums,
    enumThreshold: enumThreshold,
    mapThreshold: mapThreshold,
    knownCollections: known,
  );
  final schemas = <String, Object?>{};
  // `users/u1/posts` and `users/u2/posts` are the same collection.
  final grouped = <String, (String, List<Map<String, Object?>>)>{};
  for (final MapEntry(:key, :value) in byCollection.entries) {
    final entry = grouped.putIfAbsent(_normalize(key), () => (key, []));
    entry.$2.addAll(value);
  }
  for (final (key, value) in grouped.values) {
    final shape = _Shape();
    for (final doc in value) {
      shape.add({
        'mapValue': {'fields': doc['fields'] ?? const {}},
      });
    }
    var name = singularPascalCase(key.split('/').last);
    if (name.isEmpty) name = 'Document';
    var unique = name;
    var n = 2;
    while (schemas.containsKey(unique)) {
      unique = '$name${n++}';
    }
    final schema = ctx._map(shape, forceProperties: true);
    schemas[unique] = {
      'type': 'object',
      'description': 'Inferred from ${value.length} documents.',
      'x-firestore-collection': _wildcards(key),
      ...schema..remove('type'),
    };
  }
  return {
    'openapi': '3.1.0',
    'info': {
      'title': title,
      'version': '0.1.0',
      'description': 'Generated by firespec pull. Review before use.',
    },
    'paths': <String, Object?>{},
    'components': {'schemas': schemas},
  };
}

/// `users/u1/posts` -> `users/{userId}/posts`.
String _wildcards(String path) {
  final segs = path.split('/');
  return [
    for (final (i, s) in segs.indexed)
      i.isOdd ? '{${lowerFirst(singularPascalCase(segs[i - 1]))}Id}' : s,
  ].join('/');
}

String _normalize(String path) => [
  for (final (i, s) in path.split('/').indexed) i.isOdd ? '{}' : s,
].join('/');

class _Context {
  _Context({
    required this.enums,
    required this.enumThreshold,
    required this.mapThreshold,
    required this.knownCollections,
  });
  final bool enums;
  final int enumThreshold;
  final int mapThreshold;
  final Set<String> knownCollections;

  Map<String, Object?> toSchema(_Shape s) {
    final kinds = {...s.kinds};
    if (kinds.containsAll(['integer', 'number'])) kinds.remove('integer');
    if (kinds.isEmpty) {
      return {'x-firestore-type': 'any', 'description': 'Only null was seen.'};
    }
    if (kinds.length > 1) {
      return {
        'x-firestore-type': 'any',
        'description': 'Mixed types: ${(kinds.toList()..sort()).join(', ')}.',
      };
    }
    final Map<String, Object?> schema = switch (kinds.single) {
      'string' => _string(s),
      'integer' => {'type': 'integer', 'format': 'int64'},
      'number' => {'type': 'number', 'format': 'double'},
      'boolean' => {'type': 'boolean'},
      'timestamp' => {
        'type': 'string',
        'format': 'date-time',
        'x-firestore-type': 'timestamp',
      },
      'reference' => {
        'type': 'string',
        'x-firestore-type': 'reference',
        if (s.refTargets.length == 1 &&
            knownCollections.contains(s.refTargets.single))
          'x-firestore-reference': s.refTargets.single,
      },
      'geopoint' => {
        'type': 'object',
        'x-firestore-type': 'geopoint',
        'required': ['latitude', 'longitude'],
        'properties': {
          'latitude': {'type': 'number'},
          'longitude': {'type': 'number'},
        },
      },
      'bytes' => {
        'type': 'string',
        'contentEncoding': 'base64',
        'x-firestore-type': 'bytes',
      },
      'map' => _map(s),
      'array' => {
        'type': 'array',
        'items': s.items == null || s.items!.kinds.isEmpty && !s.items!.sawNull
            ? {'x-firestore-type': 'any'}
            : toSchema(s.items!),
      },
      _ => {'x-firestore-type': 'any'},
    };
    if (s.sawNull && schema['type'] is String) {
      schema['type'] = [schema['type'], 'null'];
    }
    return schema;
  }

  Map<String, Object?> _string(_Shape s) {
    final distinct = s.strings.length;
    final isEnum =
        enums &&
        distinct > 0 &&
        distinct <= enumThreshold &&
        distinct < s.stringCount;
    return {
      'type': 'string',
      // JSON Schema checks enum on its own, so a nullable enum lists null.
      if (isEnum)
        'enum': <Object?>[...s.strings.toList()..sort(), if (s.sawNull) null],
    };
  }

  Map<String, Object?> _map(_Shape s, {bool forceProperties = false}) {
    if (!forceProperties &&
        (s.props.isEmpty || s.props.length > mapThreshold)) {
      return {
        'type': 'object',
        'additionalProperties': s.values == null
            ? {'x-firestore-type': 'any'}
            : toSchema(s.values!),
      };
    }
    final keys = s.props.keys.toList()..sort();
    final required = [
      for (final k in keys)
        if (s.props[k]!.seen == s.mapCount) k,
    ];
    return {
      'type': 'object',
      if (required.isNotEmpty) 'required': required,
      'properties': {for (final k in keys) k: toSchema(s.props[k]!)},
    };
  }
}

/// Everything seen at one position (a field, array items, map values).
class _Shape {
  int seen = 0;
  bool sawNull = false;
  final Set<String> kinds = {};
  final Set<String> strings = {};
  int stringCount = 0;
  final Set<String> refTargets = {};
  int mapCount = 0;
  final Map<String, _Shape> props = {};
  _Shape? values;
  _Shape? items;

  /// Records one REST `Value`.
  void add(Object? value) {
    seen++;
    if (value is! Map) return;
    if (value.containsKey('nullValue')) {
      sawNull = true;
    } else if (value.containsKey('stringValue')) {
      kinds.add('string');
      strings.add(value['stringValue'] as String);
      stringCount++;
    } else if (value.containsKey('integerValue')) {
      kinds.add('integer');
    } else if (value.containsKey('doubleValue')) {
      kinds.add('number');
    } else if (value.containsKey('booleanValue')) {
      kinds.add('boolean');
    } else if (value.containsKey('timestampValue')) {
      kinds.add('timestamp');
    } else if (value.containsKey('referenceValue')) {
      kinds.add('reference');
      refTargets.add(_referenceCollection(value['referenceValue'] as String));
    } else if (value.containsKey('geoPointValue')) {
      kinds.add('geopoint');
    } else if (value.containsKey('bytesValue')) {
      kinds.add('bytes');
    } else if (value.containsKey('mapValue')) {
      kinds.add('map');
      mapCount++;
      final fields = (value['mapValue'] as Map)['fields'] as Map? ?? const {};
      for (final MapEntry(:key, :value) in fields.entries) {
        props.putIfAbsent(key as String, _Shape.new).add(value);
        (values ??= _Shape()).add(value);
      }
    } else if (value.containsKey('arrayValue')) {
      kinds.add('array');
      items ??= _Shape();
      final list = (value['arrayValue'] as Map)['values'] as List? ?? const [];
      list.forEach(items!.add);
    }
  }
}

/// `projects/p/databases/d/documents/users/u1/posts/p1` -> `users/{}/posts`.
String _referenceCollection(String name) {
  const marker = '/documents/';
  final i = name.indexOf(marker);
  final path = i >= 0 ? name.substring(i + marker.length) : name;
  final segs = path.split('/');
  return _normalize(segs.sublist(0, segs.length - 1).join('/'));
}

// ---------------------------------------------------------------------------
// YAML output

final _plainString = RegExp(r'^[A-Za-z_][A-Za-z0-9_ .\-]*$');
const _yamlWords = {
  'true', 'false', 'null', 'yes', 'no', 'on', 'off', 'y', 'n', '~', //
};

String _scalar(Object? v) {
  if (v == null) return 'null';
  if (v is bool || v is num) return '$v';
  final s = '$v';
  if (_plainString.hasMatch(s) &&
      !s.endsWith(' ') &&
      !_yamlWords.contains(s.toLowerCase())) {
    return s;
  }
  return jsonEncode(s);
}

bool _isScalar(Object? v) => v is! Map && v is! List;

/// Writes JSON-like data as block-style YAML.
String toYaml(Object? data) {
  final b = StringBuffer();
  void write(Object? node, int indent) {
    final pad = ' ' * indent;
    if (node is Map) {
      for (final MapEntry(:key, :value) in node.entries) {
        final k = _scalar('$key');
        if (_isScalar(value)) {
          b.writeln('$pad$k: ${_scalar(value)}');
        } else if (value is Map && value.isEmpty) {
          b.writeln('$pad$k: {}');
        } else if (value is List && value.every(_isScalar)) {
          b.writeln('$pad$k: [${value.map(_scalar).join(', ')}]');
        } else {
          b.writeln('$pad$k:');
          write(value, indent + 2);
        }
      }
    } else if (node is List) {
      for (final item in node) {
        if (_isScalar(item)) {
          b.writeln('$pad- ${_scalar(item)}');
        } else {
          b.writeln('$pad-');
          write(item, indent + 2);
        }
      }
    }
  }

  write(data, 0);
  return b.toString();
}
