# firespec

[![pub package](https://img.shields.io/pub/v/firespec.svg)](https://pub.dev/packages/firespec)
[![CI](https://github.com/mizou-co-jp/firespec/actions/workflows/ci.yml/badge.svg)](https://github.com/mizou-co-jp/firespec/actions/workflows/ci.yml)

Describe your Firestore collections in **OpenAPI 3.1 YAML**, check the spec,
and generate Dart and TypeScript models and type-checking security rules
from it — or pull a first draft of the spec from a live database.

Try it in the browser, nothing is installed or sent anywhere:
https://mizou-co-jp.github.io/firespec/

Install:

```sh
dart pub global activate firespec
```

Use:

```sh
firespec check firestore.yaml
firespec gen dart firestore.yaml -o lib/firestore
firespec gen ts   firestore.yaml -o src/firestore
firespec gen rules firestore.yaml -o firestore.rules
firespec pull -p my-project -o firestore.yaml
```

`firespec -dart firestore.yaml` and `firespec -ts firestore.yaml` are
shortcuts for `gen dart` / `gen ts`.

The spec is plain OpenAPI 3.1, so Swagger UI, Redoc and other OpenAPI tools
can read it. Firestore-only information lives in `x-firestore-*` extensions.

## Writing a spec

```yaml
openapi: 3.1.0
info: {title: My app, version: "1.0.0"}
paths: {}
components:
  schemas:
    User:
      type: object
      x-firestore-collection: users          # this schema is a collection
      required: [displayName, createdAt, team]
      properties:
        displayName: {type: string}
        email: {type: [string, "null"]}      # nullable
        role: {type: string, enum: [admin, member]}
        createdAt:
          type: string
          format: date-time
          x-firestore-type: timestamp
        team:
          type: string
          x-firestore-type: reference
          x-firestore-reference: teams       # must be a declared collection
        tags: {type: array, items: {type: string}}
        scores:                              # map with arbitrary keys
          type: object
          additionalProperties: {type: number}
    Team:
      type: object
      x-firestore-collection: teams
      properties:
        name: {type: string}
    Post:
      type: object
      x-firestore-collection: users/{userId}/posts   # subcollection
      properties:
        title: {type: string}
```

A complete example (users, teams, posts) is in
[`example/firestore.yaml`](example/firestore.yaml), with the generated code in
[`example/dart/lib`](example/dart/lib) and [`example/ts/src`](example/ts/src).

### Extensions

| Extension | Where | Meaning |
|---|---|---|
| `x-firestore-collection` | a schema directly under `components.schemas` | The schema describes documents of this collection. Subcollections use wildcards: `users/{userId}/posts`. |
| `x-firestore-type` | any schema | A Firestore type OpenAPI cannot express: `timestamp`, `reference`, `geopoint`, `bytes`, or `any`. |
| `x-firestore-reference` | with `x-firestore-type: reference` | The collection the reference points to. |
| `x-firestore-rules` | a collection schema | Who may read and write, for `gen rules`: `{read: "request.auth != null", write: "..."}`. Keys: `read`, `write`, `create`, `update`, `delete`. |

Each Firestore type is written as the closest OpenAPI type, so other tools
still understand it:

| Firestore | OpenAPI |
|---|---|
| timestamp | `type: string, format: date-time, x-firestore-type: timestamp` |
| reference | `type: string, x-firestore-type: reference` (the document path) |
| geopoint | `type: object, x-firestore-type: geopoint` with `latitude` / `longitude` number properties |
| bytes | `type: string, contentEncoding: base64, x-firestore-type: bytes` |
| any value | `x-firestore-type: any` |

### Field shapes

| Spec | Dart | TypeScript |
|---|---|---|
| listed in `required` | `required this.x` | `x: T` |
| not in `required` | `T?`, left out of `toFirestore()` when null | `x?: T` |
| `type: [T, "null"]` | `T?` | `T \| null` |
| `type: string` + `enum` | enhanced `enum` with `value` / `fromValue` | string union type + `xValues` array |
| `type: integer` / `number` | `int` / `double` | `number` |
| nested `type: object` with `properties` | a class (`UserSettings`) | an interface |
| `$ref: '#/components/schemas/Address'` | shared class in `schemas.dart` | shared interface in `schemas.ts` |
| `type: array` | `List<T>` | `Array<T>` |
| `additionalProperties: <schema>` | `Map<String, T>` | `Record<string, T>` |
| timestamp | `DateTime` | `Date` |
| reference | `String` (document path, e.g. `teams/t1`) | `string` |
| geopoint | `FirespecGeoPoint` | `FirespecGeoPoint` |
| bytes | `Uint8List` | `Uint8Array` |
| any | `Object?` | `unknown` |

`anyOf: [{$ref: ...}, {type: "null"}]` (OpenAPI 3.1's nullable reference) is
understood. Other `anyOf` / `oneOf` / `allOf` are treated as `any`.

## `firespec check`

Validates the document and prints every problem with its location:

- the document is OpenAPI 3.1 (`openapi: 3.1.x`, `info.title`, `info.version`,
  and one of `paths` / `components` / `webhooks`);
- every `$ref` points to an existing schema;
- every schema has a known type (`type`, `$ref`, or `x-firestore-type: any`);
- arrays have `items`, `required` names exist in `properties`, `enum` values
  match the type;
- `x-firestore-type` is known and matches `type` (a timestamp is a string, a
  geopoint an object with latitude and longitude);
- `x-firestore-reference` names a declared collection;
- collection paths are well formed (`users/{userId}/posts`) and unique;
- `x-firestore-rules` has known keys and string conditions; `minLength` /
  `maxLength` / `minimum` / `maximum` have the right value types;
- the generated rules stay within Firestore's limits (see `gen rules`): it
  warns when a write may evaluate more than 1000 expressions, when an
  object is nested deeper than 10 levels or recurses, and when the ruleset
  exceeds 256 KB.

It exits with 1 when there are errors. Warnings (unknown `x-firestore-*`
keys, a timestamp without `format: date-time`, ...) do not fail. `gen` runs
the same check first and generates nothing if it fails.

## `firespec gen dart`

For each collection, writes `<collection>.dart` and a part file
`<collection>.firestore.dart`, in the same shape as
[firestore_entity_gen](https://pub.dev/packages/firestore_entity_gen):

```dart
final user = User.fromFirestore(snapshot.data()!, id: snapshot.id);
await doc.set(user.toFirestore());
```

- `id` always holds the document ID. It is not written by `toFirestore()`.
  A field that is itself called `id` becomes `idField`.
- Keys that are not Dart identifiers are renamed (`last-login` →
  `lastLogin`); the Firestore key is kept in the map.
- The generated code imports nothing outside the Dart SDK.
  `firespec_runtime.dart` (generated next to it) reads `Timestamp`,
  `DocumentReference`, `GeoPoint` and `Blob` from cloud_firestore by duck
  typing, as well as REST API values.
- How Firestore types are written is decided by a `FirespecEncoder`. The
  default keeps `DateTime` (stored as a timestamp by the SDKs) and writes
  references as paths, geopoints as maps and bytes as `Uint8List`. To write
  real Firestore types:

```dart
final encoder = FirespecEncoder(
  reference: (path) => FirebaseFirestore.instance.doc(path),
  geoPoint: (g) => GeoPoint(g.latitude, g.longitude),
  bytes: Blob.new,
);
await doc.set(user.toFirestore(encoder));
```

Dart cannot tell a missing field from `null`, so an optional nullable field
that is `null` is left out when writing.

## `firespec gen ts`

Writes one module per collection, `schemas.ts` for shared schemas,
`firespec-runtime.ts` and an `index.ts` that re-exports everything. Imports
use `.js` extensions (`moduleResolution` `NodeNext` or `Bundler`).

**The output depends on neither `firebase` nor `firebase-admin`.** Types are
plain interfaces (`Date`, `string` paths, `FirespecGeoPoint`,
`Uint8Array`). Converters are plain functions:

```ts
import { userFromFirestore, userToFirestore, type FirespecEncoder } from './firestore/index.js';

const user = userFromFirestore(snapshot.data(), snapshot.id);
await ref.set(userToFirestore(user));
```

- `xxxFromFirestore(data, id?)` validates every field and throws a
  `TypeError` naming the expected type. It accepts `Timestamp` from either
  SDK (anything with `toDate()`), `DocumentReference` (anything with
  `path`), `GeoPoint`, `Bytes` / `Buffer`, and REST API values.
- `xxxToFirestore(value, encoder?)` returns plain data. Optional fields
  keep the difference between missing (`undefined`, left out) and `null`.
- A `FirespecEncoder` turns paths into references and so on:

```ts
// firebase-admin
const encoder: FirespecEncoder = {
  reference: (path) => db.doc(path),
  geoPoint: (g) => new GeoPoint(g.latitude, g.longitude),
};
// firebase (web)
const encoder: FirespecEncoder = {
  reference: (path) => doc(db, path),
  geoPoint: (g) => new GeoPoint(g.latitude, g.longitude),
  bytes: (b) => Bytes.fromUint8Array(b),
};
```

To use them with `withConverter`, wrap them in your own
`FirestoreDataConverter`. Pass `--no-converters` to emit types only.

## `firespec gen rules`

```sh
firespec gen rules firestore.yaml -o firestore.rules [--update full|changed]
```

Writes a `firestore.rules` that makes Firestore enforce the spec's types.
For each collection it emits a function `isValid<Type>(data)` and a
`match` block (`match /users/{userId}/posts/{docId}`); embedded objects get
their own `isValid<Type>` functions.

Each function checks:

| Spec | Rule |
|---|---|
| the property list | `data.keys().hasOnly([...])` — fields not in the spec are refused |
| `required` | `data.keys().hasAll([...])` |
| optional property | `!('x' in data) \|\| ...` |
| `type: [T, "null"]` | `data.x == null \|\| ...`; without `"null"`, null is refused |
| string / integer / number / boolean | `is string` / `is int` / `is number` (int or float) / `is bool` |
| timestamp / reference / geopoint / bytes | `is timestamp` / `is path` / `is latlng` / `is bytes` |
| `enum` | `data.x in ['a', 'b']`; an array of enums: `hasOnly([...])` |
| `minLength` / `maxLength` | `data.x.size() >= n` / `<= n` (see the note below on emoji) |
| `minimum` / `maximum` / `exclusiveMinimum` / `exclusiveMaximum` | `>=` / `<=` / `>` / `<` |
| nested object | `data.x is map && isValidUserSettings(data.x)` |
| array / `additionalProperties` map | `is list` / `is map` only (rules cannot loop over elements) |
| `x-firestore-type: any` | anything |

**Who may read or write cannot be read from a schema.** By default every
collection is closed:

```
match /users/{docId} {
  allow read, write: if false;
}
```

Either call the functions from your own rules (copy them, or start from the
generated file), or put the conditions in the spec:

```yaml
Post:
  x-firestore-collection: users/{userId}/posts
  x-firestore-rules:
    read: "request.auth != null"
    write: "request.auth != null && request.auth.uid == userId"
```

which becomes

```
allow read: if request.auth != null;
allow create: if (request.auth != null && request.auth.uid == userId) && isValidPost(request.resource.data);
allow update: if (request.auth != null && request.auth.uid == userId) && isValidPost(request.resource.data);
allow delete: if request.auth != null && request.auth.uid == userId;
```

`create` / `update` / `delete` override `write` for that operation. The
conditions are copied as written; the path wildcards (`userId`, and `docId`
for the document) can be used in them.

**Updates.** By default (`--update full`) every update checks the whole new
document. With `--update changed`, `update` calls
`isValid<Type>_update(request.resource.data, resource.data)`, which checks
the key set (`hasOnly` / `hasAll`) and only the top-level fields that the
write changes (`request.resource.data.diff(resource.data).affectedKeys()`).
That evaluates fewer expressions, but a document that is already invalid
(written before the rules, or by the Admin SDK) stays invalid in the fields
nobody touches.

**Firestore's limits.** Rules cannot recurse, allow a call depth of 20, a
chain of about 100 `&&` terms per expression, and 1000 evaluated
expressions per request. So:

- an object that contains itself (`Tree.child: Tree`) is checked as a
  plain map from the point where it would recurse;
- objects nested deeper than 10 levels are checked as plain maps;
- long chains are grouped in parentheses;
- `check` and `gen rules` warn when a collection may evaluate more than
  1000 expressions. The estimate counts every branch and errs on the high
  side; in the emulator, about 36 optional strings with both length limits,
  45 required ones, or 12 nested objects of 4 fields reach the real limit.
  Fields that are absent cost less, so the warning is a worst case.

**Pass a `FirespecEncoder` when the spec has references, geopoints or
bytes.** The rules check `is path`, `is latlng` and `is bytes`, but by
default the generated `toFirestore()` writes a reference as its path string
(`teams/t1`), a geopoint as a `{latitude, longitude}` map and bytes as
`Uint8List` / `Uint8Array`. Those writes are denied with
`PERMISSION_DENIED` and no other hint. Convert them to SDK types:

```dart
final encoder = FirespecEncoder(
  reference: (path) => FirebaseFirestore.instance.doc(path),
  geoPoint: (g) => GeoPoint(g.latitude, g.longitude),
  bytes: (b) => Blob(b),
);
await doc.set(user.toFirestore(encoder));
```

```ts
const encoder: FirespecEncoder = {
  reference: (path) => doc(db, path),
  geoPoint: (g) => new GeoPoint(g.latitude, g.longitude),
  bytes: (b) => Bytes.fromUint8Array(b),
};
await setDoc(ref, userToFirestore(user, encoder));
```

`gen rules` prints a note and writes the same warning at the top of the
generated file when the spec has such fields.

**Length of strings.** `size()` counts UTF-16 code units, JSON Schema counts
code points. Japanese text counts the same in both, but a character outside
the Basic Multilingual Plane (most emoji) counts as 2 in the rules: in the
emulator, `maxLength: 10` accepts 10 kana and refuses 10 emoji.

`gen rules` does not overwrite a file that firespec did not write (pass
`--force`). The generated rules are tested in the Firestore emulator: see
[Testing](#testing).

## `firespec pull`

Samples documents through the Firestore REST API and infers a spec:

```sh
gcloud auth application-default login   # once
firespec pull -p my-project -o firestore.yaml
firespec pull -p my-project -c users -c teams --enum --max-docs 200
```

- The access token comes from `gcloud auth application-default
  print-access-token` (pass `--service-account key.json` to use a service
  account).
- Without `-c`, every root collection is sampled. Subcollections can be
  named with `-c users/u1/posts`.
- A field present in every sampled document is `required`; a field that was
  ever `null` becomes nullable; integer + double becomes `number`; mixed
  types become `x-firestore-type: any`; maps with more than 20 distinct keys
  become `additionalProperties`; references get `x-firestore-reference` when
  they all point to a sampled collection. `--enum` turns repeating strings
  into enums.
- `--from-json docs.json` reads `{"users": [<REST document>, ...]}` instead
  of calling Firestore.

The result is a starting point: review it, then commit it and generate code
from it.

## Building

```sh
dart pub get
dart test
dart compile exe bin/firespec.dart -o firespec
```

Set `FIRESPEC_TSC=/path/to/typescript/bin/tsc` to also compile and run the
generated TypeScript in the tests.

## Testing

`dart test` covers the CLI and the shape of the generated code.
The generated rules are run in the Firestore emulator separately:

```sh
tool/test_rules.sh          # both update modes
tool/test_rules.sh full     # one mode
```

It generates rules from [`test/rules/spec.yaml`](test/rules/spec.yaml) (every
field type, null, limits, enums, nested and recursive objects, a
subcollection, a closed collection, a 100-field collection) and from
`example/firestore.yaml`, then runs
[`test/rules/rules.test.mjs`](test/rules/rules.test.mjs) with
`@firebase/rules-unit-testing` under `firebase emulators:exec --only
firestore`. Valid documents must be accepted; wrong types, missing required
fields, unknown fields, values outside an enum, null where null is not
allowed and values outside the limits must be refused.

It needs Node 22+ and Java 21+ (set `FIRESPEC_JAVA_HOME` to pick a JDK).
`firebase-tools` and the test libraries are installed into
`test/rules/node_modules`, the emulator into `test/rules/.emulators`; nothing
is installed globally. The project id is `demo-firespec`, so the emulator
never connects to a real project and no login is needed.

## Playground

`web/` is a single static page: paste a spec on the left, and the right
side shows the check results, Dart, TypeScript and rules in tabs. It runs
firespec's own Dart code compiled to JavaScript (`web/main.dart` calls
`lib/src/playground.dart`, the same check and generators as the CLI), so
nothing is sent to a server.

```sh
tool/build_web.sh                          # builds build/web
python3 -m http.server -d build/web 8000   # or any static server
```

The example spec is loaded at start. Screenshots of the checked page are in
[`docs/`](docs/).
