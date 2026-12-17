# firespec

Describe your Firestore collections in **OpenAPI 3.1 YAML**, check the spec,
and generate Dart and TypeScript models from it — or pull a first draft of
the spec from a live database.

```sh
firespec check firestore.yaml
firespec gen dart firestore.yaml -o lib/firestore
firespec gen ts   firestore.yaml -o src/firestore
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
- collection paths are well formed (`users/{userId}/posts`) and unique.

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
