# firespec 申し送り

仕様は mizou-co-jp/tasks#466。リポジトリは mizou-co-jp/firespec（非公開）、作業枝は `dev`。
**公開（pub.dev / npm / Homebrew）とタグ打ちはしていない。利用者の判断待ち。**

## いまの状態（2026-12-17 初版）

- コマンド：`check` / `gen dart` / `gen ts` / `pull`、近道 `-dart` / `-ts`
- テスト 8 本（`dart test`）。TS をコンパイルして動かすテストは
  `FIRESPEC_TSC=<typescript の bin/tsc>` を渡したときだけ走る（渡さないと型の出力だけ見て飛ばす）
- `dart analyze` 0 件、`dart compile exe bin/firespec.dart` で 10MB の実行ファイル
- 手元の Dart は `fvm` の `~/fvm/versions/3.47.1/bin/cache/dart-sdk/bin`（PATH に無い）
- 手元の tsc は npx のキャッシュ `~/.npm/_npx/2db181330ea4b15b/node_modules/typescript/bin/tsc`（6.0.3）。
  7.0.2 でもサンプルの型検査が通るのを確認済み

### 実物で未確認

- **pull は実データでは試せていない。**gcloud の ADC（手元に保存された認証）でトークンは取れ、
  REST の呼び出しまでは届いた（自社の `in-house-78eea` と `sogablog-popular` はどちらも
  Firestore API が無効で 403）。他は客先のプロジェクトなので触っていない。
  型の推定と往復は、REST の応答を模したテスト（`test/support/rest_fixture.dart`）で確かめている
- 生成した Dart を cloud_firestore に、TS を firebase / firebase-admin に実際に繋いだことはない。
  SDK の型（Timestamp・DocumentReference・GeoPoint・Blob/Bytes）は「同じ名前のメンバーを持つ物」として
  読む作りで、テストでは偽物のクラスで確かめた
- YAML が Swagger UI などで読めるかは外部の検証器で確かめていない（ダウンロードが要るため）。
  `check` は自前の構造検査

## 決めたこと

- **流用はコピー。**firestore_entity_gen には依存しない。
  理由：①あちらは build_runner 用に analyzer / build / source_gen を抱えていて重い
  ②型の推定は Dart の型ではなく OpenAPI のスキーマを出す必要があり、どのみち書き直しになる
  ③生成コードが `package:firestore_entity_gen` を import する形だと、利用者に依存が 1 つ増える。
  コピーしたのは `dartIdentifier` などの名前の規則（`lib/src/naming.dart`）、gcloud のトークン取得、
  REST の一覧取得とページ送り（`lib/src/pull.dart`）
- **生成した Dart も TS も、SDK に依存しない。**ランタイムの補助を `firespec_runtime.dart` /
  `firespec-runtime.ts` として一緒に生成する。SDK の型への変換は `FirespecEncoder` で差し込む
  （既定：DateTime/Date はそのまま、参照はパスの文字列、geopoint は `{latitude, longitude}`、bytes は Uint8List/Uint8Array）
- Dart の形は firestore_entity_gen と同じ：`<集合>.dart` ＋ part `<集合>.firestore.dart`、
  `X.fromFirestore(map, {String? id})`、拡張 `toFirestore()`、`id` は文書 ID、項目名 `id` は `idField`
- **ただし `toFirestore()` は `id` を書かない**（firestore_entity_gen は書く）。
  スキーマに無い `id` 項目を毎回書き込むと、次の gen rules で「スキーマに無い項目は拒む」規則と衝突するため
- 必須（`required`）と null 可（`type: [T, "null"]`）は別物として扱う。
  TS は「無い」と「null」を区別して往復する。Dart は区別できないので、任意かつ null の項目は書き出さない
- `x-firestore-type` は timestamp / reference / geopoint / bytes / any の 5 つ。
  それぞれ OpenAPI でいちばん近い型（string + date-time など）と一緒に書く決まりにし、`check` で照合する
- `x-firestore-reference` は参照先のコレクション。`check` で実在を見る。
  サブコレクションは `users/{userId}/posts`（`{}` の中の名前は比較のとき無視）
- 型が書かれていないスキーマは `check` のエラー。「何でもよい」は `x-firestore-type: any` と明示させる
- TS の import は `.js` 付き（NodeNext / Bundler 向け）。`--no-converters` で型だけ出せる
- pull の推定：全文書にある項目は required、null を見たら nullable、整数＋小数は number、
  種類が混ざれば any、キーが 20 種を超える map は additionalProperties、
  参照がすべて同じ取得済みコレクションを指すときだけ `x-firestore-reference` を付ける。`--enum` は firestore_entity_gen と同じ条件
- 未対応：`anyOf` / `oneOf` / `allOf` は「[スキーマ, null]」の形だけ理解し、他は any 扱い（警告）。
  string 以外の enum は普通の型にする（警告）

## 迷った点（利用者に確かめたい）

- `toFirestore()` に `id` を入れない判断（上記）。firestore_entity_gen と挙動がずれる
- pull は既定で最上位のコレクションだけ。サブコレクションは `-c users/u1/posts` のように 1 つずつ指定する。
  自動でたどる（`listCollectionIds` を文書ごとに呼ぶ）と呼び出し回数が文書数に比例するので見送った
- 生成ファイル名は「コレクション ID の小文字」（`users.dart`）。同じ ID が 2 つあるとパス全体から付ける

## 次の単位：gen rules への申し送り

- 入口は `lib/src/cli.dart` の `_gen`。今は `dart` / `ts` 以外を「`gen rules` は未実装」で弾いている
- 型の模型は `lib/src/spec.dart` の `buildModel` → `SpecModel`（collections / objects / enums）。
  rules もこれを読めばよい。項目ごとに `Property.required` と `FType.nullable`、
  `FirestoreType.kind`（timestamp → `is timestamp`、reference → `is path`、geopoint → `is latlng`、bytes → `is bytes`）が取れる
- 規則で使う型名との対応：string / int（integer）/ float と int（number。Firestore は整数も number に通す）/
  bool / map / list。enum は `in [...]`
- コレクションのパスの `{userId}` はそのまま `match /users/{userId}/posts/{postId}` に使える
  （文書 ID の名前は今は決めていないので、生成側で `{docId}` などを足す）
- **`toFirestore()` が `id` を書かない前提で `keys().hasOnly([...])` を作れる**
- 利用者の方針：Firestore エミュレータで検査を厚くしてから出す（#466 の「順番」の 2）
- 試し場（ブラウザ内変換）は 3 番目。Dart で書いた変換を JS にするなら `dart compile js` が使える見込み

## 構成

- `bin/firespec.dart` … 入口（`lib/src/cli.dart` の `runCli` を呼ぶだけ）
- `lib/src/check.dart` … 検査
- `lib/src/spec.dart` … YAML の読み込みと型の模型
- `lib/src/gen_dart.dart` / `gen_ts.dart` … 生成（ランタイムの補助も中に文字列で持つ）
- `lib/src/pull.dart` … REST、型の推定、YAML の書き出し
- `example/firestore.yaml` … ユーザー・チーム・投稿の例。`example/dart/lib` と `example/ts/src` は
  `firespec` で生成した物（作り直すときは同じコマンドで上書き）
- `test/pull_test.dart` の 2 本目が pull → gen dart の往復テスト（取得した文書を読み直して書き戻し、元の REST の値と一致するか）
