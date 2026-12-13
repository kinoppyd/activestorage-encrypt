# ActiveStorage::Encrypt

`has_one_attached` に `encryption: true` を付けると、Railsがファイル本文を暗号化してから、設定済みのActive Storageサービスに保存します。同じS3バケットで通常の添付と併用できます。

```ruby
class User < ApplicationRecord
  has_one_attached :avatar
  has_one_attached :secret, encryption: true
end
```

## 導入

Ruby 3.2以上、Rails 8.1系向け。初版の暗号化添付はDiskとS3、および `has_one_attached` が対象です。

1. Gemfileに `gem "activestorage_encrypt", path: "/path/to/active_storage-encryption", require: "active_storage/encrypt"` を追加して `bundle install`。S3利用時は通常どおり `aws-sdk-s3` をアプリに追加します。
2. 新規アプリでは先に `bin/rails active_storage:install` を実行します。続いて `bin/rails generate active_storage:encrypt:install` と `bin/rails db:migrate` を実行します。Gemのマイグレーションは `active_storage_encryptions` を作り、暗号化Blobごとに形式バージョンを1行保存します。
3. 環境ごとに `openssl rand -base64 32` で専用鍵を生成し、Rails credentialsに格納します。以下は構造の例です。

```yaml
active_storage_encrypt:
  primary: first
  keys:
    first: "<生成した32バイトの鍵のBase64表現>"
```

```ruby
# config/initializers/active_storage_encrypt.rb
settings = Rails.application.credentials.fetch(:active_storage_encrypt)
ActiveStorage::Encrypt.configure(primary: settings.fetch(:primary), keys: settings.fetch(:keys))
```

4. 先にWebとジョブの全プロセスへ子テーブルを参照するコードと鍵設定を配布します。その後、対象モデルに `encryption: true` を追加します。フォームは通常の `file_field :secret` でサーバーへ送信します。

```ruby
File.open("sample.pdf", "rb") { |io| user.secret.attach(io: io, filename: "sample.pdf") } # 保存済みのuser
user.secret.open { |file| process(file) } # ブロック終了時に一時ファイルを削除
```

## 配信と対応機能

| 操作 | 通常添付 | 暗号化添付 |
| --- | --- | --- |
| サーバーからのattach、download、open、purge | Rails標準 | 対応 |
| Direct Upload・サービスURL・標準のredirect/proxy | Rails標準 | 拒否。取得にはアプリの認可付きルートを使う |
| Range・Variant・Preview・compose | Rails標準 | 非対応 |
| Analyzer | アプリの設定に従う | 標準の画像・動画・音声Analyzerを利用可能。アプリ独自のAnalyzerはスキップ |

コントローラでは、閲覧を許可されたレコードから添付を取得します。以下は小さいファイルを返す例です。

```ruby
def show
  document = current_user.documents.find(params[:id])
  response.headers["Cache-Control"] = "private, no-store"
  send_data document.secret.download, filename: document.secret.filename.to_s,
    type: "application/octet-stream", disposition: "attachment"
end
```

`download` は平文全体をメモリに読みます。大きなファイルは `open` のブロック内で消費するか、ブロック付き `download` でチャンクを受け取ってください。全体の認証が済んでから最初の平文を渡すため、読み出し時は暗号文と平文の2ファイル分の一時ディスク容量が必要です。`open` が返った後にファイルパスを使う遅延配信には、一時ファイルの寿命に注意してください。

## 保存形式と運用

v1はOpenSSLのAES-256-GCMを使います。ヘッダーには形式、鍵ID、書き込みごとに生成する96ビットnonceを含め、ヘッダーとBlobのストレージキーを認証します。末尾のタグは128ビットです。1ファイルの平文上限は64 GiBから32バイトを引いたサイズです。Blob上のサイズ・チェックサムは元のファイルの値、ストレージに渡すチェックサムは暗号文の値です。本文の保護範囲に、DB上のファイル名・サイズ・解析結果やアプリ内の一時ファイルは含まれません。

- **鍵の切替**　まず新しい鍵IDと鍵を全プロセスの `keys` に追加し、次に `primary` を切り替えます。旧ファイルはヘッダーのIDで旧鍵を選びます。旧鍵を廃棄するには、依存するファイルを新しいBlobへ再暗号化し、バックアップの保存期間も確認してください。
- **バックアップと復旧**　ストレージ、親Blobを含むDB、Gemの子テーブル、鍵を対応する時点で復元してください。子行が欠落すると通常Blobと区別できません。暗号化Blobが残る間はGemや子テーブルを削除せず、復旧後にサンプルを `open` して検証します。
- **アップロードの再試行**　コミット後に転送が失敗しても子行は残ります。元データがあれば `blob.upload(io)` でサイズとチェックサムを照合して再試行できます。元データを回収できない場合は新規添付で差し替え、未参照になった失敗BlobをRailsのpurgeで回収します。
- **既存添付の移行**　宣言の変更は既存オブジェクトを書き換えません。旧ファイルの公開を止める必要がある場合は移行中の配信も制限します。旧Blobを `open` し、暗号化宣言を持つ一時的な添付先に新Blobを作成し、復号した内容を照合します。対象の関連を新Blobに切り替え、全参照の移行を確認して旧Blobをpurgeし、署名済みURLやCDNキャッシュの失効を確認します。子行だけの後付けはデータ移行になりません。

## 開発時の検証

`bundle exec rake test` でDiskのテストを実行します。`gem build active_storage_encrypt.gemspec` で配布用Gemを作成できます。

S3の結合テストには、CIと同じ [VersityGW v1.12.0](https://github.com/versity/versitygw/releases/tag/v1.12.0) を使えます。OSに合うバイナリを展開し、`versitygw` にパスを通してから、テスト専用のサーバーを起動します。

```sh
ROOT_ACCESS_KEY=test ROOT_SECRET_KEY=test versitygw --port 127.0.0.1:5001 --health /health posix "$(mktemp -d)"
```

別のターミナルで `S3_TEST_ENDPOINT=http://127.0.0.1:5001 bundle exec rake test` を実行します。テストはランダムな名前のバケットを作成し、終了時にそのバケットを片付けます。サーバーは Ctrl+C で停止できます。
