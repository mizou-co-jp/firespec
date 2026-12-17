# firespec 申し送り

仕様は mizou-co-jp/tasks#466。リポジトリは mizou-co-jp/firespec（非公開）、作業枝は `dev`。
**公開（pub.dev / npm / Homebrew）とタグ打ちはしていない。利用者の判断待ち。**

## いまの状態（2026-12-17 初版＋gen rules）

- コマンド：`check` / `gen dart` / `gen ts` / `gen rules` / `pull`、近道 `-dart` / `-ts`
- テスト 17 本（`dart test`）。TS をコンパイルして動かすテストは
  `FIRESPEC_TSC=<typescript の bin/tsc>` を渡したときだけ走る（渡さないと型の出力だけ見て飛ばす）
- `dart analyze` 0 件、`dart compile exe bin/firespec.dart` で 10MB の実行ファイル
- 手元の Dart は `fvm` の `~/fvm/versions/3.47.1/bin/cache/dart-sdk/bin`（PATH に無い）
- 手元の tsc は npx のキャッシュ `~/.npm/_npx/2db181330ea4b15b/node_modules/typescript/bin/tsc`（6.0.3）。
  7.0.2 でもサンプルの型検査が通るのを確認済み

### 実物で未確認

- **gen rules はエミュレータ（cloud-firestore-emulator v1.23.0）だけで確かめた。**本番の Firestore へ
  `firebase deploy` したことはない（ログインも実プロジェクトへの接続もしていない）。
  1000 式の数え方と「too complex」の境目はエミュレータの実測で、本番と同じかは未確認
- `minLength` / `maxLength` は規則の `size()` で測る。エミュレータで、かな 10 文字は `maxLength: 10` を通り、
  絵文字 10 個は拒まれた（UTF-16 の単位で数えている。JSON Schema はコードポイント）。
  絵文字だけ数え方がずれることを README に書いた。直す手段は規則側に無い

- **pull は実データでは試せていない。**gcloud の ADC（手元に保存された認証）でトークンは取れ、
  REST の呼び出しまでは届いた（自社の `in-house-78eea` と `sogablog-popular` はどちらも
  Firestore API が無効で 403）。他は客先のプロジェクトなので触っていない。
  型の推定と往復は、REST の応答を模したテスト（`test/support/rest_fixture.dart`）で確かめている
- 生成した Dart を cloud_firestore に、TS を firebase / firebase-admin に実際に繋いだことはない。
  SDK の型（Timestamp・DocumentReference・GeoPoint・Blob/Bytes）は「同じ名前のメンバーを持つ物」として
  読む作りで、テストでは偽物のクラスで確かめた
- YAML が Swagger UI などで読めるかは外部の検証器で確かめていない（ダウンロードが要るため）。
  `check` は自前の構造検査

## gen rules（2026-12-17 追加）

- 入口 `lib/src/gen_rules.dart`。型の模型に `Limits`（minLength など）と
  `ObjectModel.accessRules`（`x-firestore-rules`）を足した（`lib/src/spec.dart`）
- 既定は全コレクション `allow read, write: if false;`。`x-firestore-rules`（read / write / create / update / delete）があれば
  条件をそのまま allow 文に差し込み、create / update には `isValid<型>(request.resource.data)` を `&&` で付ける。
  文書 ID のワイルドカードは `{docId}`（パスと重なれば `docId2`）
- 更新：既定 `--update full`（毎回全体）。`--update changed` で `isValid<型>_update(data, before)`
  （キー集合は毎回、項目は `diff().affectedKeys()` で変わった最上位だけ）
- **既定の FirespecEncoder の出力は規則に拒まれる**（親のレビューで指摘）。toFirestore() は既定で reference を
  パスの文字列、geopoint を `{latitude, longitude}`、bytes を Uint8List/Uint8Array で書くが、規則は
  `is path` / `is latlng` / `is bytes` を求める。README に encoder の渡し方を書き、生成する規則の先頭にも注記し、
  該当する項目があれば gen rules が `note:` を 1 行出す。エミュレータでも拒まれることを 1 本で確認
- 手書きの `firestore.rules` は `--force` なしでは上書きしない（先頭行が firespec の印かで判定）
- **エミュレータの検査は `tool/test_rules.sh`**（Dart のテストとは別）。Node 22 と Java 21 以上が要る。
  手元の既定 `java` は 17 なので、スクリプトが `/opt/homebrew/opt/openjdk`（26）を自分で選ぶ。
  npm の物は `test/rules/node_modules`、エミュレータの jar は `test/rules/.emulators`、firebase-tools の設定は
  `test/rules/.config` に入る（どれも .gitignore 済み）。プロジェクト ID は `demo-firespec`、ログインなし
- 1 方式あたり 49 本（受理 13・拒否 35・更新方式の差 1）× 2 方式、すべて通過。
  拒否は型違い 13・必須欠け 3・余分な項目 2・enum 外 2・null 不可に null 2・制限 6・アクセス条件 4・更新 2・既定の encoder の出力 1
- **検査が落ちることも確認済み**：生成器を 1 か所ずつ壊して流し、どれも落ちた
  （int→number で 1 本、enum を外して 1 本、null を常に許して 2 本、必須を任意扱いで 4 本、
  maxLength を外して 1 本、入れ子の関数呼び出しを外して 5 本、hasOnly を無効にして多数、
  連結の括弧分けを外すとコンパイル不可で全体が失敗）。
  ただし `hasAll` だけを外しても落ちない——無い項目を読むと規則はエラー＝拒否になるので、`hasAll` は二重の守り
- **エミュレータで実測して分かったこと**
  - `&&` を 1 本で約 100 項つなぐと「Expression is too complex to evaluate safely」でコンパイルできない
    → 各項目を括弧で 1 項にし、40 項ずつ括弧でまとめる
  - 1 回の評価の上限 1000 式には、長さ制限付きの任意の文字列 37 個前後・必須の文字列 45 個前後・
    4 項目の入れ子 13 個前後で当たる。見積り（項の数 × 1.25）はこの 3 形でいずれも実際より高めに出るよう較正した
  - 入れ子の深さは 10 で打ち切り（呼び出しの深さ上限 20 の内側）。自分を含む型は戻る所で map の検査だけ
- 関数 1 個の長さの上限は公式の文書に書かれていない。実際に当たったのは上の 2 つ（項の連結と 1000 式）

## 試し場（2026-12-17 追加。#466 の 3 段目）

- `web/`（index.html・style.css・app.js・main.dart）。`tool/build_web.sh` で `build/web/` に焼く
  （`dart compile js -O2`、firespec.js は約 1.1MB。例の YAML は example.js に埋め込むので file:// でも動く）
- 変換は CLI と同じコード。`lib/src/playground.dart` の `runPlayground` が check と 3 種の生成を 1 回で返し、
  `web/main.dart` がそれを `window.firespecRun(yaml, mode)` として出す。ロジックは二重に書いていない
- dart:io を使っていた `loadDocument` を `lib/src/spec_io.dart` に分けた（CLI の動きは不変、全テスト通過）。
  dart_style（Dart の整形）も JS で動く
- 確かめ方：手元の静的サーバー＋Playwright で、例の YAML から 4 タブとも中身が出ること、
  壊した YAML（無い $ref・未知の x-firestore-type・閉じていない YAML）で check のエラーが出て生成タブが空になることを確認。
  画面写真は `docs/playground-*.png`（check・dart・ts・rules・broken）
- **公開（GitHub Pages など）はしていない。利用者の判断待ち**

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

## 親のコードレビューで直した 6 件（2026-12-17）

1. コレクションのスキーマを別の項目から `$ref` で埋め込むと、生成した Dart / TS がコンパイルできなかった
   → `check` のエラーにし、「参照なら `x-firestore-type: reference`」と案内する
2. 型の名前の衝突（項目に直接書いたオブジェクト `User.profile` → `UserProfile` と、同じ名前の共有スキーマ）
   → `buildModel` で生成する型の名前（クラスと enum、ランタイムの `FirespecGeoPoint` / `FirespecEncoder` も含む）を
   1 つの名前空間で集め、後から来た方に番号を付ける（`UserProfile2`）。`check` が警告を出す。
   名前付きのスキーマが先に名前を取る
3. `pull -c users/u1/posts -c users/u2/posts` で同じコレクションのスキーマが 2 つ出た → 正規化したパスでまとめて推定
4. `$ref` だけのスキーマ同士の循環（A→B→A、自分を items に持つ配列）で落ちた
   → `check` で検出してエラー。クラスになるスキーマ（`Reply.children: [Reply]` など）を通る循環は問題ないので対象外。
   `buildModel` も同じ所に再び入ったら FormatException、CLI はそれを普通のエラー文にする
5. `pull --enum` で null も見えた項目は enum に null も入れる（JSON Schema では enum が単独で効くため）
6. `gen` は、出力先にある「先頭行が `// GENERATED by firespec` で、今回の出力に無い、同じ言語の拡張子のファイル」を消して
   `Removed <パス>` と表示する。そのため Dart の part ファイルの先頭行を
   `// GENERATED by firespec - DO NOT MODIFY BY HAND` に変えた（firestore_entity_gen の `GENERATED CODE - ...` とは違う）

## 迷った点（利用者に確かめたい）

- `toFirestore()` に `id` を入れない判断（上記）。firestore_entity_gen と挙動がずれる
- pull は既定で最上位のコレクションだけ。サブコレクションは `-c users/u1/posts` のように 1 つずつ指定する。
  自動でたどる（`listCollectionIds` を文書ごとに呼ぶ）と呼び出し回数が文書数に比例するので見送った
- 生成ファイル名は「コレクション ID の小文字」（`users.dart`）。同じ ID が 2 つあるとパス全体から付ける

## （済）gen rules への申し送り

- 入口は `lib/src/cli.dart` の `_gen`。今は `dart` / `ts` 以外を「`gen rules` は未実装」で弾いている
- 型の模型は `lib/src/spec.dart` の `buildModel` → `SpecModel`（collections / objects / enums）。
  rules もこれを読めばよい。項目ごとに `Property.required` と `FType.nullable`、
  `FirestoreType.kind`（timestamp → `is timestamp`、reference → `is path`、geopoint → `is latlng`、bytes → `is bytes`）が取れる
- 規則で使う型名との対応：string / int（integer）/ float と int（number。Firestore は整数も number に通す）/
  bool / map / list。enum は `in [...]`
- コレクションのパスの `{userId}` はそのまま `match /users/{userId}/posts/{postId}` に使える
  （文書 ID の名前は今は決めていないので、生成側で `{docId}` などを足す）
- **`toFirestore()` が `id` を書かない前提で `keys().hasOnly([...])` を作れる**
- 利用者の方針：Firestore エミュレータで検査を厚くしてから出す（#466 の「順番」の 2）→ 済
- 試し場（ブラウザ内変換）→ 済（下の「試し場」）

## 構成

- `bin/firespec.dart` … 入口（`lib/src/cli.dart` の `runCli` を呼ぶだけ）
- `lib/src/check.dart` … 検査
- `lib/src/spec.dart` … YAML の読み込みと型の模型
- `lib/src/gen_dart.dart` / `gen_ts.dart` … 生成（ランタイムの補助も中に文字列で持つ）
- `lib/src/gen_rules.dart` … セキュリティルールの生成と、上限の見積り（check もこれを呼ぶ）
- `tool/test_rules.sh` ＋ `test/rules/`（`spec.yaml`・`rules.test.mjs`）… エミュレータの検査
- `lib/src/pull.dart` … REST、型の推定、YAML の書き出し
- `example/firestore.yaml` … ユーザー・チーム・投稿の例（Post に `x-firestore-rules` と文字数の制限）。
  `example/firestore.rules` も生成物。`example/dart/lib` と `example/ts/src` は
  `firespec` で生成した物（作り直すときは同じコマンドで上書き）
- `test/pull_test.dart` の 2 本目が pull → gen dart の往復テスト（取得した文書を読み直して書き戻し、元の REST の値と一致するか）
