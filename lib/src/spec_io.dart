// File access for specs, kept apart from spec.dart so the generators also
// compile for the web (the playground in web/).

import 'dart:io';

import 'spec.dart';

/// Reads and parses a YAML (or JSON) document.
Map<String, Object?> loadDocument(String path) {
  final text = File(path).readAsStringSync();
  return parseDocument(text, sourceUrl: path);
}
