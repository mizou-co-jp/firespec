// Loading an OpenAPI 3.1 document and turning its schemas into a small type
// model that the generators share.

import 'dart:io';

import 'package:yaml/yaml.dart';

import 'naming.dart';

/// Firestore value kinds that OpenAPI cannot express on its own, written as
/// `x-firestore-type`.
const firestoreTypes = {'timestamp', 'reference', 'geopoint', 'bytes', 'any'};

/// Prefix of local schema references.
const schemaRefPrefix = '#/components/schemas/';

/// Converts parsed YAML into plain Dart maps and lists.
Object? plain(Object? node) {
  if (node is YamlMap || node is Map) {
    return <String, Object?>{
      for (final e in (node as Map).entries) '${e.key}': plain(e.value),
    };
  }
  if (node is YamlList || node is List) {
    return [for (final e in node as List) plain(e)];
  }
  return node;
}

/// Reads and parses a YAML (or JSON) document.
Map<String, Object?> loadDocument(String path) {
  final text = File(path).readAsStringSync();
  return parseDocument(text, sourceUrl: path);
}

/// Parses YAML (or JSON) [text].
Map<String, Object?> parseDocument(String text, {String? sourceUrl}) {
  final node = plain(loadYaml(text, sourceUrl: Uri.tryParse(sourceUrl ?? '')));
  if (node is! Map<String, Object?>) {
    throw const FormatException('The document root must be a mapping.');
  }
  return node;
}

/// Returns the non-null types listed in `type` (a string or a list).
List<String> typeNames(Map<String, Object?> schema) {
  final t = schema['type'];
  if (t is String) return [t];
  if (t is List) return [for (final e in t) '$e'];
  return const [];
}

/// Whether [schema] allows `null`.
bool allowsNull(Map<String, Object?> schema) {
  if (typeNames(schema).contains('null')) return true;
  final e = schema['enum'];
  return e is List && e.contains(null);
}

/// If [schema] is `anyOf`/`oneOf` of exactly one schema plus `{type: null}`
/// (the OpenAPI 3.1 way to make a `$ref` nullable), returns that schema.
Map<String, Object?>? nullableWrapperTarget(Map<String, Object?> schema) {
  for (final key in const ['anyOf', 'oneOf']) {
    final list = schema[key];
    if (list is! List || list.length != 2) continue;
    final nonNull = [
      for (final s in list)
        if (!(s is Map && s['type'] == 'null' && s.length == 1)) s,
    ];
    if (nonNull.length == 1 && nonNull.single is Map<String, Object?>) {
      return nonNull.single as Map<String, Object?>;
    }
  }
  return null;
}

/// Whether a schema under `components.schemas` becomes a generated class
/// (a collection document, or an object with properties).
bool isClassSchema(Map<String, Object?> s) =>
    s['x-firestore-collection'] != null ||
    (typeNames(s).contains('object') &&
        s['x-firestore-type'] == null &&
        (s['properties'] as Map?)?.isNotEmpty == true);

/// Every local schema name referenced anywhere inside [node].
Set<String> referencedSchemas(Object? node) {
  final found = <String>{};
  void walk(Object? n) {
    if (n is Map) {
      final ref = n[r'$ref'];
      if (ref is String && ref.startsWith(schemaRefPrefix)) {
        found.add(ref.substring(schemaRefPrefix.length));
      }
      n.values.forEach(walk);
    } else if (n is List) {
      n.forEach(walk);
    }
  }

  walk(node);
  return found;
}

// ---------------------------------------------------------------------------
// Type model

/// A field type, already resolved from the OpenAPI schema.
sealed class FType {
  const FType({this.nullable = false});

  /// Whether the value may be `null`.
  final bool nullable;
}

/// Value limits from the schema (`minLength` and friends). Only the gen
/// rules generator uses them.
class Limits {
  const Limits({
    this.minLength,
    this.maxLength,
    this.minimum,
    this.maximum,
    this.exclusiveMinimum,
    this.exclusiveMaximum,
  });

  /// Reads the limits a schema declares (non-numeric values are ignored;
  /// `check` reports them).
  factory Limits.of(Map<String, Object?> s) {
    int? i(String k) => s[k] is int ? s[k] as int : null;
    num? n(String k) => s[k] is num ? s[k] as num : null;
    return Limits(
      minLength: i('minLength'),
      maxLength: i('maxLength'),
      minimum: n('minimum'),
      maximum: n('maximum'),
      exclusiveMinimum: n('exclusiveMinimum'),
      exclusiveMaximum: n('exclusiveMaximum'),
    );
  }

  final int? minLength;
  final int? maxLength;
  final num? minimum;
  final num? maximum;
  final num? exclusiveMinimum;
  final num? exclusiveMaximum;

  static const none = Limits();
}

/// `string` / `integer` / `number` / `boolean`.
class PrimitiveType extends FType {
  const PrimitiveType(this.kind, {super.nullable, this.limits = Limits.none});
  final String kind;
  final Limits limits;
}

/// A string enum. [name] is the generated type name.
class EnumType extends FType {
  const EnumType(this.name, this.values, {super.nullable});
  final String name;
  final List<String> values;
}

/// timestamp / reference / geopoint / bytes / any.
class FirestoreType extends FType {
  const FirestoreType(this.kind, {this.target, super.nullable});
  final String kind;

  /// Collection path a reference points to, if declared.
  final String? target;
}

class ArrayType extends FType {
  const ArrayType(this.items, {super.nullable});
  final FType items;
}

/// A map with arbitrary keys (`additionalProperties`).
class MapType extends FType {
  const MapType(this.values, {super.nullable});
  final FType values;
}

/// A reference to a named object class.
class ObjectRefType extends FType {
  const ObjectRefType(this.model, {super.nullable});
  final ObjectModel model;
}

/// A property of an object.
class Property {
  Property(this.key, this.type, {required this.required});
  final String key;
  final FType type;

  /// Listed in `required`. Optional properties may be absent.
  final bool required;
}

/// A generated class (a collection document or an embedded object).
class ObjectModel {
  ObjectModel(this.name, {this.schemaName, this.collection, this.description});

  /// Generated type name.
  final String name;

  /// Name under `components.schemas`, or null for inline objects.
  final String? schemaName;

  /// `x-firestore-collection`, for documents.
  final String? collection;

  /// `x-firestore-rules` on a collection: the access conditions gen rules
  /// writes into the `allow` statements (read / write / create / update /
  /// delete -> condition).
  Map<String, String> accessRules = const {};
  final String? description;
  final List<Property> properties = [];

  /// The file this type is emitted to: the collection it was found in, or
  /// null for shared schemas.
  String? ownerCollection;

  bool get isCollection => collection != null;
}

/// The whole spec as the generators see it.
class SpecModel {
  SpecModel(this.title);
  final String title;

  /// Every object model, collections first in document order.
  final List<ObjectModel> objects = [];
  final List<EnumType> enums = [];

  /// Which file an enum belongs to (owner collection or null = shared).
  final Map<String, String?> enumOwners = {};

  Iterable<ObjectModel> get collections => objects.where((o) => o.isCollection);

  /// Type names changed because they were already taken.
  final List<({String schema, String wanted, String used})> renames = [];
}

/// Names the generated runtime defines; specs cannot use them for types.
const runtimeTypeNames = {'FirespecGeoPoint', 'FirespecEncoder'};

bool _isEnumSchema(Map<String, Object?> s) =>
    s[r'$ref'] == null &&
    s['x-firestore-type'] == null &&
    typeNames(s).where((t) => t != 'null').singleOrNull == 'string' &&
    s['enum'] is List;

/// Builds a [SpecModel]. The document must have passed `check` without
/// errors; anything unexpected throws [FormatException].
SpecModel buildModel(Map<String, Object?> doc) {
  final info = doc['info'] as Map<String, Object?>? ?? const {};
  final model = SpecModel('${info['title'] ?? 'Firestore'}');
  final schemas =
      ((doc['components'] as Map?)?['schemas'] as Map<String, Object?>?) ??
      const {};
  final named = <String, Object>{}; // schema name -> ObjectModel | EnumType

  // Collections first, so embedded objects can be attributed to them.
  final order = [
    ...schemas.keys.where(
      (k) => (schemas[k] as Map).containsKey('x-firestore-collection'),
    ),
    ...schemas.keys.where(
      (k) => !(schemas[k] as Map).containsKey('x-firestore-collection'),
    ),
  ];

  late final Object Function(String name) declare;
  final resolving = <String>{};

  // Every generated type name (classes and enums share one namespace in
  // both Dart and TypeScript). Named schemas claim theirs first; inline
  // schemas get a number when theirs is taken.
  final used = <String>{...runtimeTypeNames};
  var current = ''; // the component schema being resolved, for warnings
  String claim(String wanted) {
    var name = wanted;
    var n = 2;
    while (!used.add(name)) {
      name = '$wanted${n++}';
    }
    if (name != wanted) {
      model.renames.add((schema: current, wanted: wanted, used: name));
    }
    return name;
  }

  final typeNameOf = <String, String>{};
  for (final name in schemas.keys) {
    final s = schemas[name];
    if (s is Map<String, Object?> && (isClassSchema(s) || _isEnumSchema(s))) {
      current = name;
      typeNameOf[name] = claim(pascalCase(name));
    }
  }

  FType resolve(
    Map<String, Object?> s,
    String suggestedName,
    String? owner, {
    bool nullable = false,
    bool claimed = false,
  }) {
    final wrapped = nullableWrapperTarget(s);
    if (wrapped != null) {
      return resolve(
        wrapped,
        suggestedName,
        owner,
        nullable: true,
        claimed: claimed,
      );
    }
    nullable = nullable || allowsNull(s);
    final ref = s[r'$ref'];
    if (ref is String) {
      final name = ref.substring(schemaRefPrefix.length);
      final target = named[name] ?? declare(name);
      return switch (target) {
        ObjectModel m => ObjectRefType(m, nullable: nullable),
        EnumType e => EnumType(e.name, e.values, nullable: nullable),
        FType t => _withNullable(t, nullable || t.nullable),
        _ => throw FormatException('Cannot resolve $ref'),
      };
    }
    final xt = s['x-firestore-type'];
    if (xt is String) {
      return FirestoreType(
        xt,
        target: s['x-firestore-reference'] as String?,
        nullable: nullable || xt == 'any',
      );
    }
    final types = typeNames(s).where((t) => t != 'null').toList();
    if (types.length != 1) {
      return const FirestoreType('any', nullable: true);
    }
    switch (types.single) {
      case 'string':
        final e = s['enum'];
        if (e is List) {
          final en = EnumType(claimed ? suggestedName : claim(suggestedName), [
            for (final v in e)
              if (v != null) '$v',
          ], nullable: nullable);
          model.enums.add(en);
          model.enumOwners[en.name] = owner;
          return en;
        }
        return PrimitiveType(
          'string',
          nullable: nullable,
          limits: Limits.of(s),
        );
      case 'integer' || 'number' || 'boolean':
        return PrimitiveType(
          types.single,
          nullable: nullable,
          limits: Limits.of(s),
        );
      case 'array':
        final items = s['items'] as Map<String, Object?>? ?? const {};
        return ArrayType(
          items.isEmpty
              ? const FirestoreType('any', nullable: true)
              : resolve(items, '${suggestedName}Item', owner),
          nullable: nullable,
        );
      case 'object':
        final props = s['properties'] as Map<String, Object?>?;
        final ap = s['additionalProperties'];
        if (props == null || props.isEmpty) {
          if (ap is Map<String, Object?> && ap.isNotEmpty) {
            return MapType(
              resolve(ap, '${suggestedName}Value', owner),
              nullable: nullable,
            );
          }
          return MapType(
            const FirestoreType('any', nullable: true),
            nullable: nullable,
          );
        }
        final m = ObjectModel(
          claimed ? suggestedName : claim(suggestedName),
          description: s['description'] as String?,
        )..ownerCollection = owner;
        model.objects.add(m);
        _fillProperties(m, s, resolve);
        return ObjectRefType(m, nullable: nullable);
    }
    return const FirestoreType('any', nullable: true);
  }

  declare = (String name) {
    final s = schemas[name];
    if (s is! Map<String, Object?>) {
      throw FormatException('Unknown schema $name');
    }
    final collection = s['x-firestore-collection'] as String?;
    if (isClassSchema(s)) {
      final m = ObjectModel(
        typeNameOf[name]!,
        schemaName: name,
        collection: collection,
        description: s['description'] as String?,
      )..ownerCollection = collection;
      final access = s['x-firestore-rules'];
      if (access is Map) {
        m.accessRules = {
          for (final e in access.entries)
            if (e.value is String) '${e.key}': e.value as String,
        };
      }
      named[name] = m;
      model.objects.add(m);
      final outer = current;
      current = name;
      _fillProperties(
        m,
        s,
        (sub, n, _, {nullable = false}) =>
            resolve(sub, n, collection, nullable: nullable),
      );
      current = outer;
      return m;
    }
    // Enums, aliases, maps, Firestore types: resolve in place. Only class
    // schemas are registered before their contents are resolved, so a
    // chain of these that leads back to itself would never end.
    if (!resolving.add(name)) {
      throw FormatException('Circular \$ref through schema "$name"');
    }
    final outer = current;
    current = name;
    final t = resolve(
      s,
      typeNameOf[name] ?? pascalCase(name),
      null,
      claimed: typeNameOf.containsKey(name),
    );
    current = outer;
    resolving.remove(name);
    named[name] = t;
    return t;
  };

  for (final name in order) {
    named[name] ?? declare(name);
  }
  return model;
}

FType _withNullable(FType t, bool nullable) => switch (t) {
  PrimitiveType p => PrimitiveType(
    p.kind,
    nullable: nullable,
    limits: p.limits,
  ),
  EnumType e => EnumType(e.name, e.values, nullable: nullable),
  FirestoreType f => FirestoreType(
    f.kind,
    target: f.target,
    nullable: nullable,
  ),
  ArrayType a => ArrayType(a.items, nullable: nullable),
  MapType m => MapType(m.values, nullable: nullable),
  ObjectRefType o => ObjectRefType(o.model, nullable: nullable),
};

void _fillProperties(
  ObjectModel m,
  Map<String, Object?> s,
  FType Function(Map<String, Object?>, String, String?, {bool nullable})
  resolve,
) {
  final props = s['properties'] as Map<String, Object?>? ?? const {};
  final required = {...(s['required'] as List? ?? const [])};
  for (final e in props.entries) {
    final sub = e.value as Map<String, Object?>;
    m.properties.add(
      Property(
        e.key,
        resolve(sub, '${m.name}${pascalCase(e.key)}', m.ownerCollection),
        required: required.contains(e.key),
      ),
    );
  }
}

/// The last segment of a collection path (`users/{uid}/posts` -> `posts`).
String collectionId(String path) =>
    path.split('/').lastWhere((s) => s.isNotEmpty, orElse: () => path);
