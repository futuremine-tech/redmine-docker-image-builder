# RedMica/Redmine Docker Image Builder

Redmine/RedMicaのリリースタグに追従してDockerイメージをビルド・配布するツールです。

Docker Hubの公式RedMicaイメージ（[redmica/redmica](https://hub.docker.com/r/redmica/redmica)）はv3.1.7までで更新停止していますが、本ツールを使うことでv3.2.0以降のイメージも作成できます。

## 本ツールの使い方

```bash
# redmicaモード（デフォルト、--product省略可）: ローカルにビルドのみ（pushなし）
DOCKER_NAMESPACE=<your-namespace> ruby scripts/build.rb --tag v4.1.1

# redmineモード: 公式Redmineイメージへのtweaksビルド
DOCKER_NAMESPACE=<your-namespace> ruby scripts/build.rb --product redmine --tag 6.1.2

# Docker Hubにもpush
PUSH_DOCKERHUB=1 DOCKER_NAMESPACE=<your-namespace> DOCKER_USERNAME=<your-username> DOCKER_PASSWORD=<access-token> \
  ruby scripts/build.rb --product redmine --tag 6.1.2
```

- `--tag`には正式リリースのタグを指定します（redmicaモード: `v4.1.1`の形式 / redmineモード: `6.1.2`の形式）。
- 環境変数`DOCKER_NAMESPACE`（push先となる自分のDocker Hubのnamespace）は常に必須です。どのnamespaceでも動作します。
- 本家の新バージョンを検知し、GitHub Actionsで自動的にビルド・テスト・pushすることもできます。
- ビルド結果（成功・失敗）をDiscordへ通知することもできます。
- GitHub ActionsでDocker Hubへpushしたバージョンの公開を、Xへ投稿することもできます。

オプション・環境変数の一覧、`latest`タグの扱い、Discord通知、Xへの投稿、自動ビルドの設定と導入手順は[ビルド・配布の運用](docs/OPERATIONS.md)を参照してください。本ツール自体のユニットテスト・カバレッジ計測は[開発者向け情報](docs/DEVELOPMENT.md)を参照してください。

## Futuremineが公開しているイメージ

Futuremineが本ツールでビルドし、Docker Hubの`futuremine`namespaceで公開しているイメージです。

| イメージ | 内容 |
|---|---|
| [futuremine/redmica](https://hub.docker.com/r/futuremine/redmica) | RedMicaの各リリースタグに対応するイメージ |
| [futuremine/redmine](https://hub.docker.com/r/futuremine/redmine) | 公式Redmineイメージに脆弱性対策tweaksを施したイメージ |

いずれも公式Redmineイメージ（[redmine:\<version\>](https://hub.docker.com/_/redmine)）をベースにしており、以下を適用しています。

- OSパッケージの脆弱性パッチ適用（`apt-get upgrade`）
- `gosu`バイナリの差し替え（Debianパッケージ管理外のため`apt-get upgrade`の対象外）
- 添付ファイルプレビュー機能向けの`pandoc`同梱（RedMica 4.1.0以降 / Redmine 7.0.0以降のイメージ作成時）
- Ruby本体の、Redmineの系列ごとに指定した、Ruby2Shellとして知られる複数のRubyの脆弱性に対応したバージョンへの差し替え（RedMica 3.1.0以降 / Redmine 6.0.0以降のイメージ作成時。公式イメージは、ビルドされた時点のRubyを内包し続けるため）。あわせてRubyGemsを更新（redmineモードでは、Rubyに同梱されるgemのバージョンも再解決）
- Nokogiriのバージョンの固定（公式のGemfileは緩い指定のため、ビルドした時期によってバージョンが変わるのを防ぐため）。固定したバージョンに合わせて、テストの期待値を一部補正
- Mercurialリポジトリ連携のpython3対応パッチ（Redmineコアバージョンが6.1.0未満のイメージ作成時。公式イメージのベース環境によってはMercurial連携が動作しないことがあるため）

エントリポイントの動作（`bundle install`・DBマイグレーション等）は公式Redmineイメージを踏襲しているため、公式イメージと同様の手順で利用できます。

```bash
docker pull futuremine/redmica:4.1.1
docker pull futuremine/redmine:6.1.2
```

注）RedMica 3.2.1 は、リアクション関連で Rails test が失敗するため、イメージのビルドまで進みません。

注）本ツールが作成するイメージは x86_64（amd64）のみに対応しています。arm64（Apple Silicon、AWS Graviton等）には対応していません。


## ライセンス

- RedMica / Redmine本体は[GPL v2 or later](https://www.gnu.org/licenses/old-licenses/gpl-2.0.html)で公開されています。本ツールが生成するイメージにもRedMica/Redmine本体が含まれます。
- gosu（権限降格用）は[Apache License 2.0](https://github.com/tianon/gosu/blob/1.17/LICENSE)で公開されています。
- pandoc（添付ファイルプレビュー機能向け。RedMica 4.1.0以降/Redmine 7.0.0以降のイメージに同梱）は[GPL version 2 or later](https://github.com/jgm/pandoc/blob/3.10.1/COPYRIGHT)で公開されています。対応するソースコードは[pandoc 3.10.1のリリースページ](https://github.com/jgm/pandoc/releases/tag/3.10.1)から入手できます。
- 本ツール（`redmine-docker-image-builder`）は、公式Redmineイメージ（[docker-library/redmine](https://github.com/docker-library/redmine)）をベースイメージとして利用しています。
- イメージビルドツール自体は、公式Redmineイメージを作成したもののフォーク・改変ではなく、独自に開発したものです（ライセンス: [GPL v2 or later](LICENSE)）。
- 生成されたイメージの利用にあたっては、同梱されるその他のソフトウェア（OSパッケージ等）のライセンス遵守について、利用者側で確認いただく必要があります。

## リンク

- [RedMica公式サイト](https://www.redmica.jp/)
- [RedMicaリポジトリ](https://github.com/redmica/redmica/)
- [公式Redmineイメージ](https://hub.docker.com/_/redmine)

## Copyright

Copyright (c) 2026 [Futuremine Technologies](https://futuremine.jp/)
