# firespec example

[`firestore.yaml`](firestore.yaml) is a small spec (users, posts, teams).
The other folders are what firespec generates from it:

```sh
firespec check firestore.yaml
firespec gen dart  firestore.yaml -o dart/lib
firespec gen ts    firestore.yaml -o ts/src
firespec gen rules firestore.yaml -o firestore.rules
```

- [`dart/lib`](dart/lib): Dart models and Firestore converters
- [`ts/src`](ts/src): TypeScript types and converters
- [`firestore.rules`](firestore.rules): type-checking security rules
