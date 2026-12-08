# 開発者向け情報

本ツール自体（`scripts/`配下）のユニットテスト・カバレッジ計測について説明する。

## ユニットテストの実行

```bash
ruby test/run_all.rb
```

`test/`配下の`test_*.rb`を全件読み込み、minitestで実行する。

## カバレッジの計測

既存のカバレッジツールが無く、`COVERAGE`環境変数を指定したときだけ[SimpleCov](https://github.com/simplecov-ruby/simplecov)で計測する。初回は依存gem（`simplecov`等）のインストールが必要。

```bash
bundle config set --local path 'vendor/bundle'
bundle install

COVERAGE=1 ruby test/run_all.rb
```

`coverage/index.html`にHTML形式のレポートが出力される。計測対象は`scripts/`配下のみで、`test/`自体は対象外。
