ARG REDMINE_VERSION
ARG PRODUCT=redmica
ARG INSTALL_PANDOC=false
ARG APPLY_MERCURIAL_PATCH=false
# [DIB-REQ-F12] Ruby本体の差し替え。値は scripts/lib/builder.rb の RUBY_VERSIONS から注入する（ここに書かない）
# SAFE_RUBY_VERSION・DEBIAN_CODENAME の既定値 none は、REPLACE_RUBY=false で値が渡されない場合にも
# ruby-dist ステージの FROM が正しい書式になるようにするためのもの（このとき ruby-dist は参照されない）
# ARG名を RUBY_VERSION にしない（ベースイメージの ENV RUBY_VERSION と衝突するため）
ARG REPLACE_RUBY=true
ARG SAFE_RUBY_VERSION=none
ARG DEBIAN_CODENAME=none
# [DIB-REQ-F13] 固定するNokogiriバージョン。値は scripts/lib/builder.rb の NOKOGIRI_VERSION から注入する
ARG NOKOGIRI_VERSION

# ---- ruby-dist: 差し替え元のRuby本体（ベースイメージと同じDebian codenameの公式rubyイメージ）----
FROM ruby:${SAFE_RUBY_VERSION}-slim-${DEBIAN_CODENAME} AS ruby-dist

# このRubyが実際に同梱するgem名・バージョンの一覧（redmineモードのGemfile.lockとの事前整合
# [DIB-REQ-F16] で使う）。GEM_HOME（/usr/local/bundle）にアプリ側のgemが無い、素のRuby配布状態の
# うちに取得する（ruby-replace-trueはGEM_HOMEを引き継ぐため、そちらで取得すると汚染される）。
RUN gem list --local > /ruby-bundled-gems.txt

# ---- base: 公式Redmineイメージ + OSパッケージ脆弱性対策（両モード共通）----
FROM redmine:${REDMINE_VERSION} AS base

ARG MAINTAINER=""
LABEL maintainer="${MAINTAINER}"

RUN apt-get update \
    && apt-get upgrade -y \
        -o Dpkg::Options::="--force-confdef" \
        -o Dpkg::Options::="--force-confold" \
    && apt-get install -y --no-install-recommends curl \
    && dpkgArch="$(dpkg --print-architecture | awk -F- '{ print $NF }')" \
    && curl -fsSL "https://github.com/tianon/gosu/releases/download/1.17/gosu-${dpkgArch}" \
         -o /usr/local/bin/gosu \
    && chmod +x /usr/local/bin/gosu \
    && gosu --version \
    && apt-get purge -y --auto-remove curl \
    && rm -rf /var/lib/apt/lists/*

# 公式Redmineイメージの一部のタグ（例: 6.0.1）には、docker-library側の自身のビルド・テスト工程の
# 残骸と見られる config/additional_environment.rb（`config.logger = Logger.new(STDOUT)`等）が
# 同梱されており、Railsがこれを自動読み込みして大量のDEBUGログを出力する原因になる。本ツールが
# 意図して持ち込むファイルではないため、存在すれば常に削除する（特定バージョンに限定しない）。
RUN if [ -f /usr/src/redmine/config/additional_environment.rb ]; then \
      echo "ベースイメージに同梱されたconfig/additional_environment.rbを検出したため削除します" \
      && rm -f /usr/src/redmine/config/additional_environment.rb; \
    fi

# ---- ruby-replace-true: Ruby本体の差し替え [DIB-REQ-F12] ----
# 公式Redmineイメージは、ビルドされた時点のRubyを内包し続ける。系列ごとに指定した安全なパッチ版へ差し替える。
# gemの置き場所（/usr/local/bundle = GEM_HOME）には触れない。ネイティブ拡張gemのABI互換を保つため、
# 差し替え前後でRubyの MAJOR.MINOR が一致することを確認する。
FROM base AS ruby-replace-true
ARG SAFE_RUBY_VERSION

RUN current="$(ruby -e 'print RUBY_VERSION')" \
    && if [ "${current%.*}" != "${SAFE_RUBY_VERSION%.*}" ]; then \
         echo "ベースイメージのRuby（${current}）と差し替え先（${SAFE_RUBY_VERSION}）の MAJOR.MINOR が一致しません" >&2; \
         exit 1; \
       fi \
    && echo "Rubyを差し替えます: ${current} -> ${SAFE_RUBY_VERSION}" \
    && rm -rf /usr/local/lib/ruby /usr/local/lib/libruby* /usr/local/lib/pkgconfig/ruby-*.pc /usr/local/include/ruby-*

COPY --from=ruby-dist /usr/local/bin/ /usr/local/bin/
COPY --from=ruby-dist /usr/local/lib/ /usr/local/lib/
COPY --from=ruby-dist /usr/local/include/ /usr/local/include/
COPY --from=ruby-dist /usr/local/etc/ /usr/local/etc/
ENV RUBY_VERSION=${SAFE_RUBY_VERSION}

RUN actual="$(ruby -e 'print RUBY_VERSION')" \
    && if [ "${actual}" != "${SAFE_RUBY_VERSION}" ]; then \
         echo "差し替え後のRuby（${actual}）が指定（${SAFE_RUBY_VERSION}）と一致しません" >&2; \
         exit 1; \
       fi \
    && ruby -v

# Ruby本体差し替え後、GEM_HOMEに残る旧バージョンのgem仕様キャッシュと差し替え後Rubyの内部状態との
# 不整合により、Gem::Specification.reset実行時に"Unresolved or ambiguous specs"警告（stringio等）
# が出る不具合を確認した。RubyGems・Bundlerを最新化すると警告が出なくなることを実機確認したため
# 更新する（Gemfile.lockのBUNDLED WITHはRuby本体同梱のdefault gemとして残るため影響しない）。
# 最新版（4.x系）に上げるとcommonmarker（RubyGems ~> 3.4を要求する版）のbundle installが失敗する
# 不具合を実機で確認したため、3.4系の最新版（3.4.22）に限定して更新する。
RUN gem update --system 3.4.22

# 差し替え後のRubyが実際に同梱するgem名・バージョンの一覧（redmineモードのGemfile.lockとの
# 事前整合 [DIB-REQ-F16] で使う。gem-realign-redmineステージ参照）
COPY --from=ruby-dist /ruby-bundled-gems.txt /tmp/ruby-bundled-gems.txt

# ---- ruby-replace-false: Rubyを差し替えない系列（対応表で差し替えを行わない系列として登録）----
FROM base AS ruby-replace-false

# Rubyを差し替えていないため、整合すべき差分はない（空ファイル）[DIB-REQ-F16]
RUN touch /tmp/ruby-bundled-gems.txt

# ---- ruby-ready: REPLACE_RUBYに応じて選択 ----
FROM ruby-replace-${REPLACE_RUBY} AS ruby-ready

# ---- pandoc-true: pandocインストール（Redmine 7.0+/RedMica 4.1.0+ の添付ファイルプレビュー機能で必要）----
FROM ruby-ready AS pandoc-true

RUN apt-get update \
    && apt-get install -y --no-install-recommends curl ca-certificates \
    && dpkgArch="$(dpkg --print-architecture | awk -F- '{ print $NF }')" \
    && curl -fsSL -o /tmp/pandoc.deb \
         "https://github.com/jgm/pandoc/releases/download/3.10.1/pandoc-3.10.1-1-${dpkgArch}.deb" \
    && apt-get install -y --no-install-recommends /tmp/pandoc.deb \
    && rm -f /tmp/pandoc.deb \
    && apt-get purge -y --auto-remove curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# ---- pandoc-false: pandocなし ----
FROM ruby-ready AS pandoc-false

# ---- prepared-base: INSTALL_PANDOCに応じてpandocステージを選択 ----
FROM pandoc-${INSTALL_PANDOC} AS prepared-base

# ---- source-redmica: RedMicaソースへの差し替え ----
FROM prepared-base AS source-redmica

RUN rm -rf /usr/src/redmine
COPY --chown=999:999 . /usr/src/redmine
WORKDIR /usr/src/redmine
RUN find . -not -path './.git/*' -type f -exec chmod 644 {} + \
    && find . -not -path './.git/*' -type d -exec chmod 755 {} + \
    && find bin -type f -exec chmod 755 {} + \
    && mkdir -p log tmp public/assets \
    && chown 999:999 log tmp public/assets \
    && chmod 1777 config log tmp public/assets \
    && { [ -f Gemfile.lock ] && chmod 666 Gemfile.lock || true; }

# ---- source-redmine: 公式イメージのソース・gemをそのまま使用（COPY不要）----
FROM prepared-base AS source-redmine

WORKDIR /usr/src/redmine

# ---- prepared: PRODUCTに応じてソースステージを選択 ----
FROM source-${PRODUCT} AS prepared

# ---- gem-pinned: Nokogiriの固定とCommonMarkテストの期待値の補正（両モード共通）[DIB-REQ-F13] ----
# 公式Redmine/RedMicaのGemfileはNokogiriを緩い制約でしか指定せず、Gemfile.lockも同梱されないため、
# 採用されるバージョンがビルド時点に依存して変わる。Gemfileのnokogiri行を完全一致の指定に置き換える
# （Gemfile.localは利用者がプラグイン等で使う場所であり、二重宣言はBundlerがエラーにするため使わない）。
# 後続のtest・productionステージの bundle install で、nokogiri だけが解決し直される。
FROM prepared AS gem-pinned
ARG NOKOGIRI_VERSION

RUN ruby <<'RUBY_PATCH'
version = ENV.fetch("NOKOGIRI_VERSION", "")
raise "NOKOGIRI_VERSION が不正です: #{version.inspect}" unless version.match?(/\A\d+\.\d+\.\d+\z/)

# Nokogiriの固定。版ごとに異なる書き方（'~> 1.18.3'、三項演算子、'1.18.9' 等）をすべて同じ行に置き換える
lines = File.readlines("Gemfile")
targets = lines.each_index.select { |i| lines[i].match?(/^gem ['"]nokogiri['"]/) }
raise "Gemfileのnokogiri行が1行ではありません（#{targets.size}行）" unless targets.size == 1

puts "Gemfile: #{lines[targets.first].strip} -> gem 'nokogiri', '#{version}'"
lines[targets.first] = "gem 'nokogiri', '#{version}'\n"
File.write("Gemfile", lines.join)

# CommonMarkサニタイズのテストの期待値の補正（三状態判定）。
# Nokogiri 1.19.5 以降のHTML5シリアライザは属性値の < > をエスケープする（GHSA-4p39-36wj-23h4）。
# HTML5パーサーに切り替わった版（Redmine 7.0.x、RedMica 4.0.0〜4.1.x）の期待値はエスケープ前の挙動の
# ままなので、本家trunkと同じエスケープ済みの期待値に置き換える。
# 照合文字列は ><strong> まで含める（同じテストの入力側の行にも title="foo>ipsum <a href=" があるため）。
path = "test/unit/lib/redmine/wiki_formatting/common_mark/sanitization_filter_test.rb"
raise "#{path} がありません" unless File.file?(path)

content = File.read(path)
before = 'title="foo>ipsum <a href="><strong>'
after  = 'title="foo&gt;ipsum &lt;a href="><strong>'
if content.include?(before)
  content.gsub!(before, after)
  File.write(path, content)
  puts "#{path}: 期待値をエスケープ済みに補正しました"
elsif content.include?(after)
  puts "#{path}: 期待値はエスケープ済みのためスキップします"
else
  raise "#{path} のパッチ対象（title=\"foo>ipsum の期待値）が見つかりません"
end
RUBY_PATCH

# ---- gem-realign-redmine: Ruby同梱gemのバージョン事前整合（redmineモードのみ）[DIB-REQ-F16] ----
# redmineモードはベースイメージのGemfile.lockをそのまま使う。Ruby差し替えにより、差し替え前後で
# 同梱されるgem（net-smtp等のbundled gem）のバージョンが変わると、Gemfile.lockの記録と実際の
# gemspecの依存関係が食い違い、bundle installが失敗することがある。バージョンが実際に食い違って
# いるかの事前判定は行わず、Ruby同梱gem一覧とGemfile.lockの両方に名前が載っているエントリを
# 機械的にすべて再解決する（Gemfile.lockに無いgem、例えばNokogiriの解決結果は変えない）。
# `(default: ...)`が付くgem（Ruby本体に物理的に組み込まれ削除不可能な true default gem。stringio等）
# は対象から除外する。これらはRuby本体の一部であり、bundle lock --updateの対象に含める必要が
# 本来無い（再解決してもRuby本体組み込み版以外の解決結果にはならない）。
# なお、`Gem::Specification.reset`時に出る"Unresolved or ambiguous specs"警告（stringio等）は、
# 本処理とは別原因（Ruby本体差し替え機構 [DIB-REQ-F12] 自体に起因、DIB #137で別途記録）であり、
# 本除外では解消しない。
FROM gem-pinned AS gem-realign-redmine

RUN ruby <<'RUBY_PATCH'
bundled = {}
File.readlines("/tmp/ruby-bundled-gems.txt").each do |line|
  next if line.include?("(default:") # true default gemは対象外
  next unless (m = line.match(/\A(\S+)\s+\(/))
  bundled[m[1]] = true
end

targets = []
if (lock = (File.read("Gemfile.lock") if File.file?("Gemfile.lock")))
  specs = lock[/^  specs:\n((?:.*\n)*?)(?:\n|\z)/, 1]
  raise "Gemfile.lockにGEM specsセクションが見つかりません" unless specs

  specs.each_line do |line|
    next if line.start_with?("      ") # ネストした依存行は対象外
    next unless (m = line.match(/\A {4}(\S+) \(/))
    targets << m[1] if bundled[m[1]]
  end
end

File.write("/tmp/bundle_update_targets.txt", targets.uniq.join(" "))
RUBY_PATCH

RUN targets="$(cat /tmp/bundle_update_targets.txt)" \
    && rm -f /tmp/ruby-bundled-gems.txt /tmp/bundle_update_targets.txt \
    && if [ -n "$targets" ]; then \
         echo "Ruby同梱gemのGemfile.lockエントリを再解決します: $targets" \
         && bundle lock --update $targets; \
       else \
         echo "Ruby同梱gemに該当するGemfile.lockエントリはありません"; \
       fi

# ---- gem-realign-redmica: 対象外（公式RedMicaソースはGemfile.lockを同梱しないため）[DIB-REQ-F16] ----
FROM gem-pinned AS gem-realign-redmica

# ---- gem-realigned: PRODUCTに応じて選択 ----
FROM gem-realign-${PRODUCT} AS gem-realigned

# ---- mercurial-patch-true: Mercurial連携のpython3対応パッチ適用（Redmine 6.1.0未満向け）----
# Redmine 6.1.0未満が同梱するredminehelper.pyはcgiモジュール（Python 3.13で削除）に依存しており、
# ベース環境のPythonがPython 3.13の場合Mercurialリポジトリ連携が動作しなくなる（テスト・実際の動作の両方に影響）。
# Redmine本家の6.1.0タグ時点のファイル（python3対応版）で置き換える。
FROM gem-realigned AS mercurial-patch-true

RUN apt-get update \
    && apt-get install -y --no-install-recommends curl ca-certificates \
    && curl -fsSL -o lib/redmine/scm/adapters/mercurial/redminehelper.py \
         "https://raw.githubusercontent.com/redmine/redmine/6.1.0/lib/redmine/scm/adapters/mercurial/redminehelper.py" \
    && chown 999:999 lib/redmine/scm/adapters/mercurial/redminehelper.py \
    && apt-get purge -y --auto-remove curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# mercurial_adapter.rb（Ruby側）にも本家コミット7ff2e37c4（#33784）の該当2箇所を追随させる。
# redmicaモードのビルドコンテキストにはこのツール自身のファイルが含まれない（RedMicaのgit clone結果のみ）ため、
# COPYでスクリプトを持ち込まず、Dockerfileのheredocにパッチ内容を直接埋め込む。
RUN ruby <<'RUBY_PATCH'
path = "lib/redmine/scm/adapters/mercurial_adapter.rb"
content = File.read(path)

# RedMicaのようなフォークは、本家の個別コミットをRedmineコアバージョン番号の更新に先行して
# 独自に取り込むことがある（例: RedMica v3.2.0はRedmineコアバージョン6.0.5相当だが、
# 本パッチ内容を2025-02-16時点で既に取り込み済みだった）。そのため各パッチ箇所は、
# 未適用なら適用、適用済みならスキップ、どちらでもなければraiseする冪等な実装にする。

before = "n = scm_iconv('UTF-8', @path_encoding, CGI.unescape(e['name']))"
after  = "n = CGI.unescape(e['name'])"
if content.include?(before)
  content.gsub!(before, after)
elsif content.include?(after)
  puts "mercurial_adapter.rb: entries()のscm_iconv除去は適用済みのためスキップします"
else
  raise "mercurial_adapter.rbのパッチ対象(entries内のscm_iconv呼び出し)が見つかりません"
end

extensions_line    = "full_args << '--config' << \"extensions.redminehelper=\#{HG_HELPER_EXT}\"\n"
path_encoding_line = "          full_args << '--config' << \"redminehelper.path_encoding=\#{@path_encoding}\"\n"
if content.include?(path_encoding_line)
  puts "mercurial_adapter.rb: redminehelper.path_encoding設定行は適用済みのためスキップします"
else
  raise "mercurial_adapter.rbのパッチ対象(extensions.redminehelper設定行)が見つかりません" unless content.include?(extensions_line)
  content.sub!(extensions_line, extensions_line + path_encoding_line)
end

File.write(path, content)
puts "mercurial_adapter.rb にpython3対応パッチを適用しました"
RUBY_PATCH

RUN chown 999:999 lib/redmine/scm/adapters/mercurial_adapter.rb

# ---- mercurial-patch-false: パッチ適用なし ----
FROM gem-realigned AS mercurial-patch-false

# ---- prepared-final: APPLY_MERCURIAL_PATCHに応じて選択 ----
FROM mercurial-patch-${APPLY_MERCURIAL_PATCH} AS prepared-final

# ---- test: 全gem（テスト用gem含む）----
# このステージはテスト後に自動削除されるためpurgeしない
FROM prepared-final AS test
# database.yml が存在するときだけ sqlite3 gem を Gemfile に含める設計のため、
# bundle install 前に sqlite3 用の database.yml を生成する
RUN gosu 999 sh -c "printf 'test:\n  adapter: sqlite3\n  database: db/test.sqlite3\n' > config/database.yml" \
    && { grep -qE "gem ['\"]minitest['\"]" Gemfile || printf '\ngroup :test do\n  gem "minitest", "~> 5.27"\nend\n' >> Gemfile; } \
    && bundle config unset without \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        build-essential \
        libyaml-dev \
        libpq-dev \
        libmariadb-dev \
        libxml2-dev \
        libxslt1-dev \
        libsqlite3-dev \
        zlib1g-dev \
        pkg-config \
        git \
        subversion \
        mercurial \
        cvs \
        darcs \
    && bundle install \
    && chown 999:999 Gemfile.lock && chmod 666 Gemfile.lock \
    && rm -rf /var/lib/apt/lists/*

# ---- production: development/test gem除外 ----
FROM prepared-final AS production
# RedMicaはpumaをtest群にのみ定義しているためデフォルト群にも追加する
# (公式Redmineはデフォルト群に定義されているため、二重定義を避けるためgrepで既存チェックする)
RUN { grep -qE "^gem ['\"]puma['\"]" Gemfile || echo "\ngem 'puma'" >> Gemfile; } \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        build-essential \
        libyaml-dev \
        libpq-dev \
        libmariadb-dev \
        libxml2-dev \
        libxslt1-dev \
        libsqlite3-dev \
        zlib1g-dev \
        pkg-config \
    && bundle config set --local without 'development test' \
    # [DIB-REQ-F15] 4種のDBアダプタを一時的にGemfileへ読み込ませ、RedMica/RedmineのGemfileが要求する
    # バージョンのDBアダプタgemを解決・インストールする。bundle checkは、config/database.ymlを
    # 削除する前（4種とも整合した状態）に行うこと。削除後に行うと、Bundlerが「Gemfileが0種の
    # アダプタしか要求していない」と判断してGemfile.lockを縮小方向に書き換えてしまい、コンテナ
    # 起動時に単一アダプタへ「拡張」する際に再度ネットワーク解決が必要になる（実機で確認済み）
    && printf 'one:\n  adapter: sqlite3\ntwo:\n  adapter: mysql2\nthree:\n  adapter: postgresql\nfour:\n  adapter: sqlserver\n' > config/database.yml \
    && bundle install \
    && bundle check \
    && rm -f config/database.yml \
    && rm -rf /home/redmine/.bundle \
    && chown 999:999 Gemfile.lock && chmod 666 Gemfile.lock \
    && apt-get purge -y --auto-remove \
        build-essential \
        libyaml-dev \
        libpq-dev \
        libmariadb-dev \
        libxml2-dev \
        libxslt1-dev \
        libsqlite3-dev \
        zlib1g-dev \
        pkg-config \
    && rm -rf /var/lib/apt/lists/*

ARG REDMICA_VERSION
ARG REDMINE_VERSION
ARG BUILD_DATE
LABEL redmica.version="${REDMICA_VERSION}" \
      redmine.base.version="${REDMINE_VERSION}" \
      build.date="${BUILD_DATE}"
