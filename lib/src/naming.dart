// Identifier helpers. `dartIdentifier`, `pascalCase` and
// `singularPascalCase` are copied from firestore_entity_gen
// (lib/src/cli/entity_from_documents.dart) so both tools name things the
// same way.

const dartReservedWords = {
  'abstract', 'as', 'assert', 'async', 'await', 'break', 'case', 'catch', //
  'class', 'const', 'continue', 'default', 'deferred', 'do', 'dynamic',
  'else', 'enum', 'export', 'extends', 'extension', 'external', 'factory',
  'false', 'final', 'finally', 'for', 'get', 'if', 'implements', 'import',
  'in', 'interface', 'is', 'late', 'library', 'mixin', 'new', 'null', 'on',
  'operator', 'part', 'required', 'rethrow', 'return', 'set', 'static',
  'super', 'switch', 'sync', 'this', 'throw', 'true', 'try', 'typedef', 'var',
  'void', 'while', 'with', 'yield',
};

// Names an enum value cannot take: they clash with members every enum has
// (and with the `value` / `fromValue` members firespec adds).
const dartEnumMemberNames = {
  'values', 'name', 'index', 'hashCode', 'toString', 'runtimeType', //
  'noSuchMethod', 'value', 'fromValue',
};

final identifierPattern = RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]*$');

/// Converts an arbitrary Firestore field key into a valid, public Dart
/// identifier (lowerCamelCase for keys that need rewriting).
String dartIdentifier(String key) {
  var name = key;
  // snake_case keys become lowerCamelCase too (`created_at` -> `createdAt`).
  if (!identifierPattern.hasMatch(name) ||
      key.replaceFirst(RegExp('^_+'), '').contains('_')) {
    final parts = key
        .split(RegExp(r'[^A-Za-z0-9]+'))
        .where((p) => p.isNotEmpty);
    name = parts.indexed.map((e) => e.$1 == 0 ? e.$2 : capitalize(e.$2)).join();
    if (name.isEmpty) name = 'field';
    if (RegExp(r'^[0-9]').hasMatch(name)) name = 'f$name';
  }
  while (name.startsWith('_')) {
    name = name.substring(1);
  }
  if (name.isEmpty) name = 'field';
  if (dartReservedWords.contains(name)) name = '${name}_';
  return name;
}

String capitalize(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

String lowerFirst(String s) =>
    s.isEmpty ? s : s[0].toLowerCase() + s.substring(1);

/// `android_apps` / `android-apps` / `AndroidApps` -> `AndroidApps`.
String pascalCase(String s) =>
    s.split(RegExp(r'[^A-Za-z0-9]+')).map(capitalize).join();

/// Naive singular form: drops one trailing `s` (`Users` -> `User`).
String singularPascalCase(String s) {
  final base = pascalCase(s);
  return base.length > 1 && base.endsWith('s')
      ? base.substring(0, base.length - 1)
      : base;
}

/// Escapes [s] for a single-quoted Dart or TypeScript string literal.
String quoteSingle(String s) =>
    "'${s.replaceAll(r'\', r'\\').replaceAll("'", r"\'").replaceAll(r'$', r'\$').replaceAll('\n', r'\n')}'";
