# ビルド・配布の運用

本ツール（RedMica/Redmine Docker Image Builder）でイメージをビルド・配布するための操作手順です。概要は[README](../README.md)を参照してください。

## 手動でのビルド・push

`<your-namespace>`には、イメージをpushする自分のDocker Hubのnamespace（ユーザー名またはOrganization名）を指定します。namespaceはツールに固定されておらず、どのnamespaceでもビルド・push・README更新ができます。

```bash
# redmicaモード（デフォルト、--product省略可）: ローカルにビルドのみ（pushなし）
DOCKER_NAMESPACE=<your-namespace> ruby scripts/build.rb --tag v4.1.1

# redmineモード: 公式Redmineイメージへのtweaksビルド
DOCKER_NAMESPACE=<your-namespace> ruby scripts/build.rb --product redmine --tag 6.1.2

# Docker Hubにもpush
PUSH_DOCKERHUB=1 DOCKER_NAMESPACE=<your-namespace> DOCKER_USERNAME=<your-username> DOCKER_PASSWORD=<access-token> \
  ruby scripts/build.rb --product redmine --tag 6.1.2
```

### build.rb のオプション

| オプション | 内容 |
|---|---|
| `--tag TAG` | ビルド対象のタグ（必須）。redmicaモード: RedMicaのgitタグ（`v4.1.1`の形式） / redmineモード: 公式Redmineイメージのタグ（`6.1.2`の形式）。正式リリースの書式以外（`-bookworm`等の付いたタグ、rc等）は受け付けない |
| `--product redmica\|redmine` | 対象プロダクト（デフォルト: `redmica`） |
| `--testonly` | テストのみ実行し、本番イメージのビルド・pushをスキップする |
| `--skiptest` | テストをスキップして本番イメージのビルド・pushを実行する |

### 環境変数

| 変数名 | 用途 | 必須／オプション |
|---|---|---|
| `DOCKER_NAMESPACE` | push先となる自分のDocker Hubのnamespace（ユーザー名またはOrganization名） | **必須**（push有無・`--testonly`に関わらず常に） |
| `PUSH_DOCKERHUB` | Docker Hubへのpushを有効化する（`1`で有効、公開配布） | オプション |
| `PUSH_GHCR` | GitHub Container Registryへのpushを有効化する（`1`で有効、開発・非公開） | オプション |
| `DOCKER_USERNAME` / `DOCKER_PASSWORD` | Docker Hub認証情報 | `PUSH_DOCKERHUB=1`時のみ必須 |
| `GITHUB_USER` / `GITHUB_TOKEN` | GHCR認証情報 | `PUSH_GHCR=1`時のみ必須 |
| `MAINTAINER` | 生成イメージの`maintainer`ラベルに反映する値（例: `Your Name <you@example.com>`） | オプション（未設定時は空文字列） |
| `SOURCE_REPOSITORY_URL` | Docker HubのREADMEに載せる、本ツールのソースコードのURL | オプション（未設定時はリンクを載せない。`update_dockerhub_readme.rb`のみで使用） |
| `DISCORD_WEBHOOK_URL` | ビルド結果を通知するDiscordのWebhook URL（「ビルド結果のDiscord通知」参照） | オプション（未設定時は通知しない） |
| `X_CONSUMER_KEY` / `X_CONSUMER_SECRET` / `X_ACCESS_TOKEN` / `X_ACCESS_TOKEN_SECRET` | ビルド・push成功時にXへ投稿するためのX APIの認証情報（「ビルド結果のXへの公開投稿」参照） | オプション（4つすべて設定した場合のみ投稿する。GitHub Actionsでの実行時のみ） |

### latestタグ

`PUSH_DOCKERHUB=1`でpushしたとき、今回のバージョンがDocker Hub上でpush済みの最大バージョン以上であれば、`latest`タグも付け替えてpushします。古い系列のパッチ（例: 7.0.3がpush済みの状態で6.1.6をビルド）では`latest`は変わりません。

### ビルド結果のDiscord通知

環境変数`DISCORD_WEBHOOK_URL`にDiscordのWebhook URL（チャンネルの設定 → 連携サービス → ウェブフックで作成した`https://discord.com/api/webhooks/...`のURL）を設定すると、ビルド処理の結果を1バージョンごとにDiscordへ通知します。ローカル実行・GitHub Actionsのどちらでも動作します。

- 成功時（緑）: 実行経路（自動（定期実行）／手動（GitHub Actions）／ローカル）、push先（イメージ名・レジストリ。`--testonly`では「テストのみ（pushなし）」、push用の環境変数が無い場合は「pushなし」）、`latest`を更新した場合はその旨、許容リストのうち今回失敗しなかったテスト（ある場合のみ。許容リストから外すか判断する材料になります）、Xへの投稿へのリンク（Xへ投稿した場合のみ。投稿に失敗した場合は「投稿失敗（ログ参照）」）、実行ログへのリンク（GitHub Actionsのみ）、実行日時（JST）
- 失敗時（赤）: 実行経路、失敗したフェーズ（clone・バージョン取得／ビルド設定の決定／テスト用イメージのビルド／テスト／本番用イメージのビルド／push／latestのpush）、実行ログへのリンク（GitHub Actionsのみ）、実行日時（JST）。エラーの詳細は含まないため、ログで確認してください。

`DOCKER_NAMESPACE`・`--tag`の書式エラーなど、ビルド処理の開始前に止まった場合と、GitHub Actionsのジョブのタイムアウト・キャンセルは通知されません（GitHub Actions標準の通知で確認してください）。Webhook URLがDiscordのものでない場合や、通知の送信に失敗した場合は、ログに警告を出すだけで、ビルドの成否には影響しません。Webhook URLは投稿用のトークンを含むため、公開しないでください（GitHub ActionsではSecretに登録します）。

### ビルド結果のXへの公開投稿

GitHub Actions（自動実行・手動実行）でDocker Hubへのpushに成功した場合、そのバージョンの公開を1バージョンごとにX（旧Twitter）へ投稿します。ローカル実行、`--testonly`、Docker Hubへpushしない場合（`PUSH_DOCKERHUB`未設定）、ビルドが失敗した場合は投稿しません。投稿する本文は以下の形式です（redmicaモードの例）。

```
🆕 <namespace>/redmica 4.1.8 を公開しました
RedMicaの最新リリースに追従したDockerイメージです
https://hub.docker.com/r/<namespace>/redmica
#docker #redmine #redmica #futuremine
```

投稿にはX Developer PortalでOAuth 1.0aのアプリ権限を「Read and write」に設定したアプリが必要です。「Keys & Tokens」の「OAuth 1.0a キー」で発行される4つの値を、環境変数（GitHub ActionsではSecret）に設定します。

| 環境変数 | X Developer Portalの表記 |
|---|---|
| `X_CONSUMER_KEY` | コンシューマーキー（API Key） |
| `X_CONSUMER_SECRET` | コンシューマーシークレット（API Key Secret。キーの生成時に一度だけ表示される） |
| `X_ACCESS_TOKEN` | アクセストークン |
| `X_ACCESS_TOKEN_SECRET` | アクセストークンシークレット |

アクセストークンは発行した時点のアプリ権限を持ち続けるため、アプリ権限を「Read and write」に変更した後に発行（再生成）してください。読み取り専用のトークンでは、`HTTP 403: Forbidden Your client app is not configured with the appropriate oauth1 app permissions for this endpoint.`の警告が出て投稿されません。

4つのうち一部だけを設定した場合は、未設定の変数名を警告して投稿しません。投稿の失敗（APIエラー、同じ本文の再投稿の拒否、通信エラー等）はログに警告を出すだけで、ビルドの成否には影響しません。再実行時の重複投稿を避けるため、投稿のリトライは行いません。認証情報は公開しないでください。

## Ruby・Nokogiriのバージョンと、許容する既知のテスト失敗

### Ruby本体の差し替え

公式Redmineイメージの各タグは、ビルドされた時点のRubyを内包し続けます（後から中身が更新されることはありません）。本ツールは、ベースイメージのRubyに関わらず、Redmineの系列（`MAJOR.MINOR`）ごとに指定した、Ruby2Shellとして知られる複数のRubyの脆弱性に対応したバージョンへRuby本体を差し替えます。差し替え元は、ベースイメージと同じDebian（bookworm・trixie）の公式`ruby:<version>-slim-<codename>`イメージです。gemの置き場所（`/usr/local/bundle`）には触れません。

採用するバージョンは`scripts/lib/builder.rb`の`RUBY_VERSIONS`で管理します。

```ruby
RUBY_VERSIONS = { "5.1" => nil, "6.0" => "3.3.14", "6.1" => "3.4.13", "7.0" => "4.0.10" }.freeze
```

- Rubyの新たな脆弱性が判明したら、該当する系列の値を修正版のバージョンに書き換えます（自動では追従しません）。差し替え前後で`MAJOR.MINOR`が一致しない値はビルドが失敗します。
- 値が`nil`の系列は「差し替えを行わない系列」です。Ruby2Shellの脆弱性に対応したバージョンが提供されない系列（Redmine 5.1はRuby 3.2系がEoL）を登録し、ベースイメージのRubyのままビルドします。ビルドログに警告が出ます。
- `RUBY_VERSIONS`に無い系列（例: Redmine 7.1が出たとき）は、ビルドの前にエラーで止まります。新しい系列が出たら、その系列に対応するRuby2Shell対応バージョンを調べて1行追加してください。

### Ruby同梱gemのバージョン事前整合（redmineモードのみ）

redmineモードは、ベースとする公式Redmineイメージが既に持つ`Gemfile.lock`をそのまま使います。Ruby本体を差し替えると、差し替え前後でRubyに同梱されるgem（`net-smtp`等）のバージョンが変わる場合があり、`Gemfile.lock`の記載と食い違って`bundle install`が失敗することがあります。本ツールは、差し替え後のRubyが実際に同梱するgem名と`Gemfile.lock`の両方に名前が載っているエントリを、ビルド時に`bundle lock --update`で機械的に再解決します（Nokogiri等、アプリケーション側の依存gemには影響しません）。redmicaモードは`Gemfile.lock`を同梱しないため対象外です。

### Nokogiriの固定

公式Redmine/RedMicaの`Gemfile`はNokogiriを緩い指定でしか持たず、`Gemfile.lock`も同梱されないため、採用されるバージョンがビルドした時期によって変わります。本ツールは`Gemfile`のnokogiriの行を、`scripts/lib/builder.rb`の`NOKOGIRI_VERSION`の完全一致の指定に置き換えます。脆弱性・不具合が判明したら、この値を書き換えてください。

あわせて、Nokogiriの挙動変化に本家のテストが追従していない箇所（CommonMarkのサニタイズのテストの期待値）は、Dockerfileでテストファイルを補正しています（本家trunkと同じ期待値。既に補正済みの版ではスキップし、想定外の内容ならビルドを止めます）。

### 許容する既知のテスト失敗

実害がないと確認済みの既知のテスト失敗は、`config/known_test_failures.yml`に登録すると、pushを妨げなくなります。テスト自体は毎回実行します。

```yaml
known_failures:
  - test: "ThemesTest#test_application_css"   # テストID（Class#method）
    series: ["6.0", "6.1", "7.0"]              # 対象とするRedmine本体の系列（RedMicaは中身のRedmineの系列）
    reason: "許容する理由"
```

- 登録されていない失敗が1件でもあれば、従来どおりpushしません。
- `series`に含まれない系列では、その項目は無いものとして扱います（失敗すれば許容しません）。
- 登録したテストが対象の系列で失敗しなかった場合は、ビルドログに「許容リストのテストが失敗しませんでした」と出ます。上流で解消した可能性があるので、項目を外すかどうか判断してください。

### ベースイメージに同梱される`config/additional_environment.rb`の削除

公式Redmineイメージの一部のタグ（例: `6.0.1`）には、docker-library側の自身のビルド・テスト工程の残骸と見られる`config/additional_environment.rb`（`config.logger = Logger.new(STDOUT)`等）が同梱されていることがあります。Railsはこのファイルを自動読み込みするため、本ツールが意図していない大量のDEBUGログ出力（テスト実行の異常な遅延・失敗の原因になりうる）を引き起こします。本ツールは、特定バージョンに限定せず、このファイルが存在すれば常に削除します。

### 同梱ソフトウェア（gosu・pandoc）のバージョンとライセンス表記

`gosu`・`pandoc`のバージョンは`Dockerfile`内のGitHub ReleasesのダウンロードURL（例: `gosu/releases/download/1.17/...`、`pandoc/releases/download/3.10.1/...`）に直接埋め込まれています。脆弱性・不具合判明時にこれらのバージョンを書き換えた場合は、Docker Hubで生成イメージを頒布する者として、`README.md`・`dockerhub/README.redmine.md.erb`・`dockerhub/README.redmica.md.erb`の「ライセンス」節にあるバージョン表記・リンク（gosuの`LICENSE`、pandocの`COPYRIGHT`・リリースページURL）も、新しいバージョンに合わせて更新してください。

## 新バージョンの自動検知・自動ビルド

本家（RedMicaリポジトリ・公式Redmineイメージ）の正式リリースのうち、Docker Hubにまだpushしていないバージョンを検知し、GitHub Actionsで自動的にビルド・テスト・pushできます。

### 新バージョンの検知

```bash
# 人が読む形式（新バージョン・除外したもの・下限未満の件数を表示）
DOCKER_NAMESPACE=<your-namespace> ruby scripts/detect.rb --product redmica

# --tag の形式のJSON配列（例: ["v4.1.5","v4.1.6"]）
DOCKER_NAMESPACE=<your-namespace> ruby scripts/detect.rb --product redmine --format json
```

| オプション | 内容 |
|---|---|
| `--product redmica\|redmine` | 対象プロダクト（必須） |
| `--format text\|json` | 出力形式（既定: `text`） |
| `--version X.Y.Z` | 検知を行わず、指定したバージョンだけを`--tag`の形式で出力する（除外リスト・下限は適用しない） |
| `--require-min-version` | 設定ファイルに`min_version`が無い場合はエラーにする（自動ビルドで使用） |

検知の対象範囲は[`config/auto_build.yml`](../config/auto_build.yml)で設定します。

- `min_version`: このバージョン未満は検知しない。未設定のプロダクトは、検知結果の表示はできますが自動ビルドはできません（過去の全バージョンがビルド対象になるのを防ぐため）。
- `exclude`: 検知しないバージョンと、その理由。テストが失敗し続けるバージョン等を登録します。解除するまで検知されません。

### Docker HubのREADME更新

Docker Hubの各リポジトリページ（Repository Overview）を、[`dockerhub/`](../dockerhub/)のテンプレートから作成して更新します。`latest`が指すバージョンは、Docker Hub上のpush済みタグから求めます。ビルドとは独立して実行できます。

```bash
# 内容を確認するだけ（Docker Hubは更新しない。認証情報は不要）
DOCKER_NAMESPACE=<your-namespace> ruby scripts/update_dockerhub_readme.rb --product redmica --dry-run

# Docker Hubを更新する
DOCKER_NAMESPACE=<your-namespace> DOCKER_USERNAME=<your-username> DOCKER_PASSWORD=<access-token> \
  ruby scripts/update_dockerhub_readme.rb --product redmica
```

READMEの「利用イメージの選び方」の表には、本ツールの開発元が配布するイメージ（`futuremine/redmine`・`futuremine/redmica`）と、公式のイメージ（Docker公式の`redmine`、ファーエンドテクノロジー社の`redmica/redmica`）が常に載ります。`DOCKER_NAMESPACE`が`futuremine`以外の場合は、続けてそのnamespaceのイメージが、本ツールを利用した別の提供者によるイメージとして載ります。本ツールを利用して独自にイメージを配布する場合も、利用者が配布元を区別できるよう、`futuremine`のイメージの行を削除するような改変はしないよう、お願いいたします（利用者に不都合・不利益がある場合はこの限りではありません）。

`DOCKER_NAMESPACE`が`futuremine`の場合に限り、READMEの末尾に開発元（Futuremine Technologies）の紹介とお問合せ先（公式サイト・X）の案内が載ります。`futuremine`以外のnamespaceでは載りません。

### GitHub Actionsでの実行

ワークフロー`auto-build`（`.github/workflows/auto-build.yml`）は、毎日1回（3:00 JST）の定期実行と、手動実行（Actions画面の「Run workflow」）に対応しています。redmica・redmineはそれぞれ独立して処理され、新バージョンは1つずつ順にビルド・テスト・pushされます。テストが失敗したバージョンはpushされず、次回の定期実行で再び対象になります（自動リトライはしません。失敗はGitHub Actions標準の通知で届きます）。

手動実行の入力:

| 入力 | 内容 |
|---|---|
| `action` | `detect-only`: 検知結果の表示のみ（既定） / `build`: ビルド・テスト・push（その後READMEも更新） / `readme-only`: README更新のみ |
| `product` | `both`（既定） / `redmica` / `redmine` |
| `version` | 指定した場合は検知を行わず、そのバージョンだけをビルドする（除外リスト・下限は適用しない）。`product`に`both`は指定できない |
| `testonly` | テストのみ実行し、pushしない（ビルド時間・成否の確認用） |

リポジトリのSettings → Secrets and variables → Actionsで、以下を設定します。

| 種類 | 名前 | 内容 |
|---|---|---|
| Secret | `DOCKER_USERNAME` | Docker Hubのユーザー名 |
| Secret | `DOCKER_PASSWORD` | Docker Hubのアクセストークン（push・README更新に使用） |
| Secret | `DISCORD_WEBHOOK_URL` | ビルド結果を通知するDiscordのWebhook URL（任意。未設定なら通知しない） |
| Secret | `X_CONSUMER_KEY` / `X_CONSUMER_SECRET` / `X_ACCESS_TOKEN` / `X_ACCESS_TOKEN_SECRET` | ビルド・push成功時にXへ投稿するためのX APIの認証情報（任意。4つすべて登録した場合のみ投稿する。「ビルド結果のXへの公開投稿」参照） |
| Variable | `DOCKER_NAMESPACE` | push先のnamespace（必須） |
| Variable | `MAINTAINER` | イメージの`maintainer`ラベル（任意） |
| Variable | `SOURCE_REPOSITORY_URL` | READMEに載せるソースコードのURL（任意） |
| Variable | `AUTO_BUILD_SCHEDULE_ENABLED` | `true`のときだけ定期実行が動く。未設定の間は定期実行されない |

初めて導入するときは、`AUTO_BUILD_SCHEDULE_ENABLED`を設定せずに、次の順で確認することをおすすめします。

1. `action=detect-only`で実行し、検知結果（ジョブのサマリー）を見て`config/auto_build.yml`の`min_version`・`exclude`を決める。
2. `action=build`、`version`を指定、`testonly=true`で1バージョンを実行し、ビルド時間と成否を確認する。
3. `testonly=false`で実行し、Docker Hubへのpush・`latest`・READMEが更新されることを確認する。
4. 問題がなければ`AUTO_BUILD_SCHEDULE_ENABLED=true`を設定し、定期実行を有効にする。

privateリポジトリでは、GitHub Actionsの実行時間が月ごとの無料枠を消費します。テストが失敗し続けるバージョンを放置すると毎日ビルドが繰り返されるため、`exclude`に登録してください。
