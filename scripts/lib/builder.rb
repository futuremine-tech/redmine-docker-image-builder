# frozen_string_literal: true

require "fileutils"
require "rubygems/version"
require_relative "fetcher"
require_relative "version_parser"
require_relative "docker_builder"
require_relative "version_detector"
require_relative "test_result"
require_relative "discord_notifier"
require_relative "x_poster"

module Builder
  DOCKER_REPOSITORIES = { "redmica" => "redmica", "redmine" => "redmine" }.freeze
  PANDOC_MIN_VERSIONS = { "redmica" => "4.1.0", "redmine" => "7.0.0" }.freeze
  MERCURIAL_PATCH_MAX_VERSION = "6.1.0"
  # Redmine系列（MAJOR.MINOR）ごとの採用Rubyバージョン [DIB-REQ-F12]
  # 新たな脆弱性が判明したら手動で更新する（gosu・pandocと同じ「ハードコード・手動更新」方針）
  # nil は「差し替えを行わない系列」（安全なRubyパッチを用意できない系列。5.1はRuby 3.2系がEoL）
  RUBY_VERSIONS = { "5.1" => nil, "6.0" => "3.3.14", "6.1" => "3.4.13", "7.0" => "4.0.10" }.freeze
  # 固定するNokogiriバージョン [DIB-REQ-F13]
  NOKOGIRI_VERSION = "1.19.7"
  # [DIB-REQ-F19] 失敗通知に載せる段階名（設計 14-DESIGN-discord-build-notification.md 2.1節）
  PHASE_FETCH            = "clone・バージョン取得"
  PHASE_PREPARE          = "ビルド設定の決定"
  PHASE_BUILD_TEST       = "テスト用イメージのビルド"
  PHASE_TEST             = "テスト"
  PHASE_BUILD_PRODUCTION = "本番用イメージのビルド"
  PHASE_PUSH             = "push"
  PHASE_PUSH_LATEST      = "latestのpush"

  def self.run(options)
    product   = options[:product]
    tag       = options[:tag]
    docker_namespace = require_env!("DOCKER_NAMESPACE")
    unless docker_namespace.match?(DockerHub::NAME_PATTERN)
      raise "環境変数 DOCKER_NAMESPACE の値が不正です（英小文字・数字・._- のみ）: #{docker_namespace.inspect}"
    end
    namespace = "#{docker_namespace}/#{DOCKER_REPOSITORIES.fetch(product)}"
    unless VersionDetector.valid_build_tag?(product, tag)
      example = product == "redmica" ? "v4.1.1" : "6.1.2"
      raise "--tag の値が不正です（#{product}モードは #{example} の形式で指定してください）: #{tag.inspect}"
    end
    cleanup_dir = nil
    # [DIB-REQ-F19] ここから先（ビルド処理）の成否を Discord に通知する。phase は失敗時の段階名
    phase = nil
    image_version = nil
    resolved = nil
    pushed = []
    update_latest = false

    begin
      if product == "redmica"
        phase = PHASE_FETCH
        context_dir = Fetcher.clone(tag)
        cleanup_dir = context_dir
        versions = VersionParser.parse(context_dir)
        redmine_version = versions[:redmine]
        redmica_version = versions[:redmica]
      else
        context_dir     = File.expand_path("../..", __dir__)
        redmine_version = tag
        redmica_version = nil
      end

      image_version = redmica_version || redmine_version
      phase = PHASE_PREPARE
      image_tag = "#{namespace}:#{image_version}"
      test_tag  = "#{namespace}:#{image_version}-test"
      install_pandoc = pandoc_required?(product, redmine_version, redmica_version)
      apply_mercurial_patch = mercurial_patch_required?(redmine_version)
      build_args = build_args_for(redmine_version)

      puts "プロダクト          : #{product}"
      puts "Redmineバージョン   : #{redmine_version}"
      puts "イメージタグ        : #{image_tag}"
      puts "pandoc同梱          : #{install_pandoc}"
      puts "Mercurialパッチ     : #{apply_mercurial_patch}"
      puts "Ruby                : #{build_args[:safe_ruby_version] || '差し替えなし'}"
      puts "Debian codename     : #{build_args[:debian_codename] || '-'}"
      puts "Nokogiri            : #{build_args[:nokogiri_version]}"

      if options[:skiptest]
        puts "テストをスキップします"
      else
        phase = PHASE_BUILD_TEST
        DockerBuilder.build_test(product, context_dir, redmine_version, test_tag, install_pandoc, apply_mercurial_patch, **build_args)
        phase = PHASE_TEST
        resolved = DockerBuilder.test(test_tag, keep: options[:testonly], allowed_failures: TestResult.load_allowlist(redmine_version)).resolved
      end

      if options[:testonly]
        puts "完了（テストのみ）: #{test_tag}"
      else
        phase = PHASE_BUILD_PRODUCTION
        DockerBuilder.build_production(product, context_dir, redmine_version, image_tag, redmica_version, install_pandoc, apply_mercurial_patch, **build_args)
        phase = PHASE_PUSH
        update_latest = ENV["PUSH_DOCKERHUB"] == "1" &&
                        latest_update_required?(image_version, VersionDetector.pushed_versions(docker_namespace, product))
        pushed = DockerBuilder.push(image_tag)
        if update_latest
          phase = PHASE_PUSH_LATEST
          DockerBuilder.push_latest(image_tag)
        end
        puts "完了: #{image_tag}"
      end
    rescue StandardError
      DiscordNotifier.notify(DiscordNotifier::Event.new(
        status: :failure, product: product, version: image_version || tag, phase: phase,
        testonly: options[:testonly] ? true : false, pushed: [], latest_updated: false, resolved: nil
      ))
      raise
    ensure
      FileUtils.rm_rf(cleanup_dir) if cleanup_dir
    end

    # [DIB-REQ-F20] Xへの投稿は Discord 通知の前に行い、その結果を Discord の成功通知に載せる
    # （投稿するかどうかは XPoster が判定する。設計 15-DESIGN-x-post-on-release.md）
    x_post = XPoster.post(product: product, version: image_version, pushed: pushed, latest_updated: update_latest)
    DiscordNotifier.notify(DiscordNotifier::Event.new(
      status: :success, product: product, version: image_version, phase: nil,
      testonly: options[:testonly] ? true : false, pushed: pushed, latest_updated: update_latest, resolved: resolved,
      x_post: x_post
    ))
  end

  def self.pandoc_required?(product, redmine_version, redmica_version)
    version = product == "redmica" ? redmica_version : redmine_version
    Gem::Version.new(version) >= Gem::Version.new(PANDOC_MIN_VERSIONS.fetch(product))
  end

  def self.mercurial_patch_required?(redmine_version)
    Gem::Version.new(redmine_version) < Gem::Version.new(MERCURIAL_PATCH_MAX_VERSION)
  end

  # Redmineバージョンの系列（MAJOR.MINOR）から採用Rubyバージョンを返す [DIB-REQ-F12]
  # 「差し替えを行わない系列」は nil を返す。対応表に無い系列は例外で中断する（8節）
  def self.ruby_version_for(redmine_version)
    series = redmine_version.split(".").first(2).join(".")
    unless RUBY_VERSIONS.key?(series)
      raise "Redmine #{series} 系列の Ruby バージョンが対応表（RUBY_VERSIONS）にありません。" \
            "scripts/lib/builder.rb の RUBY_VERSIONS に追加してください"
    end

    RUBY_VERSIONS[series]
  end

  # ビルドへ渡す採用バージョン類（Ruby・Debian codename・Nokogiri）を組み立てる [DIB-REQ-F12] [DIB-REQ-F13]
  # 対応表の確認を先に行い、対応表に無い系列では docker コマンドを1つも実行しない
  def self.build_args_for(redmine_version)
    safe_ruby_version = ruby_version_for(redmine_version)
    if safe_ruby_version
      debian_codename = DockerBuilder.base_codename(redmine_version)
    else
      series = redmine_version.split(".").first(2).join(".")
      puts "警告: Redmine #{series} 系列は Ruby を差し替えません（対応表で差し替えを行わない系列として登録されています）。" \
           "ベースイメージの Ruby のままビルドします"
      debian_codename = nil
    end
    { safe_ruby_version: safe_ruby_version, debian_codename: debian_codename, nokogiri_version: NOKOGIRI_VERSION }
  end

  # 今回のバージョンが push 済みの最大バージョン以上（push済みが無い場合を含む）なら latest を付け替える
  def self.latest_update_required?(image_version, pushed_versions)
    newest = pushed_versions.map { |v| Gem::Version.new(v) }.max
    newest.nil? || Gem::Version.new(image_version) >= newest
  end

  def self.require_env!(name)
    val = ENV[name]
    raise "環境変数 #{name} が設定されていません" if val.nil? || val.empty?

    val
  end
  private_class_method :build_args_for, :pandoc_required?, :mercurial_patch_required?, :latest_update_required?, :require_env!
end
