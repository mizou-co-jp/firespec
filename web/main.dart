// Entry point of the browser playground. Compiled to JavaScript by
// tool/build_web.sh; index.html calls `firespecRun(yaml, update)` and gets
// a JSON string back (see lib/src/playground.dart).

import 'dart:convert';
import 'dart:js_interop';

import 'package:firespec/src/gen_rules.dart';
import 'package:firespec/src/playground.dart';

@JS('firespecRun')
external set _firespecRun(JSFunction f);

@JS('firespecReady')
external JSFunction? get _firespecReady;

void main() {
  _firespecRun = ((JSString yaml, JSString? update) {
    try {
      final mode = update?.toDart == 'changed'
          ? UpdateCheck.changed
          : UpdateCheck.full;
      return jsonEncode(runPlayground(yaml.toDart, update: mode)).toJS;
    } catch (e) {
      return jsonEncode({
        'ok': false,
        'summary': 'internal error',
        'issues': [
          {'severity': 'error', 'path': '#', 'message': '$e'},
        ],
        'dart': [],
        'ts': [],
        'rules': [],
        'notes': [],
      }).toJS;
    }
  }).toJS;
  _firespecReady?.callAsFunction();
}
