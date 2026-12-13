# ActiveStorage::Encrypt 実装TODO

## 完成条件

利用者は既存の `storage.yml` とバケットを使い、モデルの添付宣言で暗号化を選ぶ。

```ruby
class User < ApplicationRecord
  has_one_attached :avatar
  has_one_attached :secret, encryption: true
end
```

同じファイルを両方に添付する統合テストで確認する。アプリを再起動した後も、次の表を満たせば基本機能の完成とする。

| 観測点 | `avatar` | `secret` |
| --- | --- | --- |
| 保存先 | 既存のS3サービス | 同じ `service_name`、同じバケット |
| S3のGetObjectで取得する本文 | 入力ファイルと一致 | Rails側で暗号化したバイト列 |
| `attachment.download` と `blob.open` | 入力ファイルと一致 | 復号・認証を経て入力ファイルと一致 |
| ダイレクトアップロード | Rails標準どおりに成功 | サーバー経由の添付を使う。直接アップロード済みの平文Blobも添付時に拒否 |
| ブラウザへの配信 | 標準のredirect・proxy・サービスURLが利用可能 | ストレージのURL発行を拒否。認可を通したアプリから復号して配信 |

## 設計判断

**配信方法（決定済み）**　ホストアプリのコントローラが対象レコードへのアクセスを認可し、その添付の `download` または `open` で復号してレスポンスを返す。Gemは復号と標準配信ルートの制御を担う。

**暗号化状態の保存先（決定済み）**　Gem専用の子テーブルに、暗号化Blobごとに1行を作る。通常Blobと既存Blobは子行0件。読み出し・URL発行・既存Blobの再添付は、親BlobのIDで子テーブルを参照する。これにより、Active Storage標準テーブルの定義、`metadata` の用途、ストレージキーの命名規則を維持する。

子テーブル名は `active_storage_encryptions` を仮称とし、初版では次の情報を持つ。

| 列 | 意味と制約 |
| --- | --- |
| `blob_id` | 親Blobの主キーと同じ型。NOT NULL、UNIQUE。子側に `active_storage_blobs.id` への外部キーを作り、`ON DELETE CASCADE` で親の削除に追従する |
| `encryption_version` | NOT NULLの整数。初版の形式は `1`。鍵IDは暗号文のヘッダーから読み、鍵はアプリの鍵設定で管理する |

## 1. 対応範囲とテスト環境を決める

- [x] Gem名を `activestorage_encrypt`、読み込みを `require "active_storage/encrypt"`、名前空間を `ActiveStorage::Encrypt` とし、既存Gemとの名前の衝突を確認した。
- [x] まずRails 8.1系を候補に、対応するRuby・Active Storageの組み合わせをgemspecとCIに固定する。Gemの骨組み、Railtie、SQLiteを使うダミーRailsアプリ、上記のUserモデルを用意する。
- [x] 高速なテストにはDiskService、S3の結合テストには同じ設定を両添付が参照するS3互換環境を使う。サービスの中身を直接読めるテストヘルパーを用意し、Gem自身の復号経路とは独立に保存内容を検証する。
- [x] Active Storage導入済みのDBに子テーブルだけを作るインストール用マイグレーションを用意する。適用前後で標準テーブルの定義と既存Blobのデータが一致することをテストする。
- [x] 初版の暗号化宣言は `has_one_attached` を対象とし、暗号化された複数添付・Variant・Preview・Rangeは将来の対応候補とした。

## 2. 添付宣言からBlobに暗号化状態を引き継ぐ

- [x] `has_one_attached` に `encryption:` を追加する。省略と `false` は標準動作、`true` は暗号化、それ以外は宣言時のエラーとする。既存の `service:`、`dependent:`、宣言ブロックをRailsへ渡す。暗号化指定はモデルと添付名のreflectionから参照できるようにする。
- [x] `Attached::Changes::CreateOne` で添付名が分かる間に、`encryption: true` の新規添付について子行を組み立てる。Blobと子行を同じDB・同じトランザクションで保存し、子行の保存に失敗したら両方をロールバックする。`after_commit` のアップロードと別プロセスでの読み出しがコミット済みの子行から同じ形式を選ぶことをテストする。共有サービスのインスタンスに添付ごとの状態を持たせない。
- [x] 子行を正常に検索して0件なら通常処理、既知のバージョンなら暗号化処理を選ぶ。DBエラー・未知のバージョンではアップロード・復号・URL発行を中止する。クライアント入力からの子行の作成・更新と、親を残した子行の単独削除をGemのAPIで許さない。
- [x] 既存Blob、署名付きBlob IDでの添付は、サーバーに保存された形式と宣言が一致する場合だけ許可する。平文Blobを `secret` に渡す場合と暗号化Blobを `avatar` に渡す場合をともにテストする。複数レコードが参照する既存オブジェクトはその場で書き換えない。

## 3. 保存形式・鍵・書き込みを実装する

- [x] 認証付き暗号のライブラリと保存形式を選び、バージョンごとの復号用fixtureを作る。初版案はAES-256-GCM。鍵IDで復号鍵を選び、書き込み試行ごとに新しいnonceを生成する。形式ヘッダーとBlobのストレージキーを認証対象に含め、別Blobの暗号文への置換も検出する。
- [x] 現行の書き込み鍵と過去の読み取り鍵をRails credentials等から設定する。鍵IDのみを暗号文に記録し、鍵そのものはDB・ストレージ・ログへ出さない。設定不足、未知の鍵ID、鍵切替後の旧ファイル読出しをテストする。
- [x] Railsが元のIOからファイル種別、`byte_size`、`checksum` を確定した後、`Blob#upload_without_unfurling` の暗号化分岐で既存の `service.upload` に暗号文IOを渡す。Blob上のサイズ・チェックサムは平文の値を保ち、サービスには暗号文から計算したチェックサムを渡す。保存オブジェクトのContent-Typeはバイナリとして扱い、メタデータ更新時も同じ規則を適用する。
- [x] 大きなIOは一定量ずつ暗号化し、巻き戻せる一時ファイルからアップロードする。単一PUTとmultipart双方で検証する。例外・中断でも一時ファイルを閉じて削除し、暗号化失敗時にはストレージへの書き込み前に停止する。
- [x] DBコミット後のアップロード失敗をテストする。再試行は元の入力とBlobのチェックサムを照合し、暗号化状態を維持する。元の入力を回収できない場合の再添付と孤立データの回収手順を決める。

## 4. 読み出し・配信・派生ファイルを扱う

- [x] 暗号化Blobの `download`、ブロック付き `download`、`open(tmpdir:)` を実装する。初版は全体を一時ファイルへ復号し、認証タグと平文チェックサムの検証に成功してから返す。ブロックには検証後にチャンクを渡す。例外時の後始末と、大きなファイルで必要になる一時ディスク容量を確認する。
- [x] 暗号化Blobの `url` とdirect upload用のURL・ヘッダー生成を明示的な例外で拒否する。フォームヘルパーでは暗号化添付に対する `direct_upload: true` を送信前に検出する。Rails標準のdirect uploadエンドポイントは添付先を知らないため、通常用のリクエストを維持し、最終的な形式チェックは必ず添付時に行う。
- [x] 標準のblob・representation配信ルート（redirectとproxy）で、暗号化Blobはリダイレクト・復号・公開キャッシュの前に拒否する。URLヘルパーの抑止だけに依存せず、署名付きIDでルートを直接呼ぶリクエストでも確認する。
- [x] 認可付き配信の例をダミーアプリに作る。ログイン中の利用者が読めるレコードから `secret` を取得して復号し、`Cache-Control: private, no-store` で返す。認可エラー時はストレージへの読み出しが発生しないことを確認する。
- [x] 初版では暗号化Blobの `download_chunk`、暗号化Blobを含む `compose`、平文の派生物を保存しうるVariant・Previewを拒否する。宣言時の事前生成とバックグラウンドジョブも対象にする。Analyzerは認証済みの `open` で動くものを検証し、非対応経路はジョブ投入前に判定する。

## 5. 回帰テストと導入手順を完成させる

- [x] 完成条件の各行をDiskとS3で検証する。同じ内容を2回暗号化すると保存バイト列が異なること、壊した暗号文・切り詰めた末尾・誤った鍵ではブロックに平文が1バイトも届かないことを確認する。
- [x] 通常添付と暗号化添付の同時保存、未保存レコードへの代入、ロールバック、差し替え、`purge_later`、共有Blobの削除保護、再起動・再読込をテストする。通常添付ではDirect Upload、署名付きURL、Range、Variantを含む標準機能の回帰を検査する。
- [x] 同じBlobへの子行の二重登録はDB制約で拒否する。共有Blobは添付の一つを外しても子行が残り、最後の参照を外して親をpurgeすると子行も消えることを `purge` と `purge_later` の両方で検証する。
- [x] 既存の添付宣言に `encryption: true` を追加する場合の移行手順を書く。既存の平文Blobに子行だけを後付けすると本文の形式と食い違う。新Blobへ暗号化してコピーし、復号照合後に参照を切り替え、共有参照と古いURL・キャッシュを確認して旧オブジェクトを回収する。
- [x] READMEに鍵設定・バックアップとローテーション、導入順序（子テーブル作成、Web・ジョブ全プロセスへの読み取り対応の配布、暗号化書き込みの有効化）、復旧手順、対応サービスと機能表を載せる。保護対象はストレージ上のファイル本文であり、DB上のファイル名・サイズ等とアプリ配信時の認可は別途扱うことを明記する。
- [x] Gemをビルドし、新規RailsアプリでインストールからS3への添付・復号までをREADMEどおりに再現する。

## 実装と検証の記録

- `278f481` — Gemの骨組みと子テーブルのマイグレーション。
- `7d473d5` — AES-256-GCMの保存形式、固定fixture、鍵ローテーション。
- `9476043` — 添付宣言、子行の同時保存、暗号化アップロード・復号。
- `4d12092` — 配信・フォーム・派生ファイルの制御と認可付き配信例。
- `da12aa7` — multipart、並行書き込み、別プロセスでの復号、障害復旧のテスト。
- `94c10c8` — compose書き込み先の保護、宣言オプションと差し替えの回帰テスト。

Ruby 4.0.2 / Rails 8.1.3.1で、Diskは23テスト・131アサーション、ローカルのS3互換サーバー（VersityGW）は23テスト・134アサーションが成功した。新規Railsアプリにビルド済みGemをインストールして、ジェネレーター、DBマイグレーション、S3互換ストレージへの添付と復号を確認した。導入と再実行の手順は [README](README.md) に記載する。

## 実装時に参照する一次資料

- 先行Gemが暗号化を選択する単位と設定例。[active-cipher-storage](https://github.com/codebyjass/active-cipher-storage#readme) ／ [active_storage_encryption](https://github.com/cheddar-me/active_storage_encryption#readme)
- 添付宣言、Blobの組み立て、保存とアップロードの順序。[Attached::Model](https://api.rubyonrails.org/classes/ActiveStorage/Attached/Model.html) ／ [Rails 8.1.0のCreateOne](https://github.com/rails/rails/blob/v8.1.0/activestorage/lib/active_storage/attached/changes/create_one.rb)
- チェックサム計算、実際のアップロード、読み取りAPI。[Rails 8.1.0のBlob](https://github.com/rails/rails/blob/v8.1.0/activestorage/app/models/active_storage/blob.rb)
- URL発行時に受け取る引数、標準proxyの配信とキャッシュ、認可付き配信。[DirectUploadsController](https://github.com/rails/rails/blob/v8.1.0/activestorage/app/controllers/active_storage/direct_uploads_controller.rb) ／ [ProxyController](https://github.com/rails/rails/blob/v8.1.0/activestorage/app/controllers/active_storage/blobs/proxy_controller.rb) ／ [Railsガイド](https://guides.rubyonrails.org/active_storage_overview.html#authenticated-controllers)
