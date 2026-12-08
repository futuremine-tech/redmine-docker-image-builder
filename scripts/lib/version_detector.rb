# frozen_string_literal: true

require "open3"
require "yaml"
require "rubygems/version"
require_relative "docker_hub"
require_relative "fetcher"

# 本家の新バージョン判定（[DIB-REQ-F08]）、除外リスト・下限（[DIB-REQ-F09]）、--tag の書式（[DIB-REQ-F11]）
module VersionDetector
  CONFIG_PATH = File.expand_path("../../config/auto_build.yml", __dir__)
  PRODUCTS = %w[redmica redmine].freeze
  VERSION_PATTERN = /\A\d+\.\d+\.\d+\z/
  BUILD_TAG_PATTERNS = {
    "redmica" => /\Av\d+\.\d+\.\d+\z/,
    "redmine" => /\A\d+\.\d+\.\d+\z/
  }.freeze

  # 本家の正式リリースバージョン（x.y.z、昇順）
  def self.upstream_versions(product)
    case product
    when "redmica"
      tags = git_tags(Fetcher::REDMICA_REPO_URL)
      sort_versions(tags.grep(BUILD_TAG_PATTERNS["redmica"]).map { |t| t.delete_prefix("v") })
    when "redmine"
      sort_versions(DockerHub.list_tags("library", "redmine").grep(VERSION_PATTERN))
    else
      raise ArgumentError, "不明なproductです: #{product.inspect}"
    end
  end

  # Docker Hub に push 済みのバージョン（x.y.z のみ。latest 等は除く）
  def self.pushed_versions(namespace, product)
    DockerHub.list_tags(namespace, product).grep(VERSION_PATTERN)
  end

  # 新バージョンの判定: 本家の正式リリース − push済み − min_version未満 − exclude
  def self.detect(product, namespace, config)
    settings = config.fetch(product)
    min_version = settings[:min_version]
    excludes = settings[:exclude].to_h { |e| [e[:version], e[:reason]] }

    unpushed = upstream_versions(product) - pushed_versions(namespace, product)
    below_min, candidates = unpushed.partition { |v| min_version && Gem::Version.new(v) < Gem::Version.new(min_version) }
    excluded, new_versions = candidates.partition { |v| excludes.key?(v) }

    {
      new_versions: new_versions,
      excluded: excluded.map { |v| { version: v, reason: excludes[v] } },
      below_min: below_min,
      min_version: min_version
    }
  end

  # config/auto_build.yml を読み込み、書式を検証する
  def self.load_config(path = CONFIG_PATH)
    raw = begin
      YAML.safe_load(File.read(path)) || {}
    rescue Psych::SyntaxError => e
      raise "設定ファイルを読み込めません（#{path}）: #{e.message}"
    end
    raise "設定ファイルの形式が不正です（#{path}）: トップレベルはproduct名をキーにした辞書にしてください" unless raw.is_a?(Hash)

    unknown = raw.keys - PRODUCTS
    raise "設定ファイルに不明なproductがあります（#{path}）: #{unknown.join(', ')}" unless unknown.empty?

    PRODUCTS.to_h { |product| [product, parse_product_config(product, raw[product] || {}, path)] }
  end

  # build.rb --tag に渡す形式へ変換する（redmica: v4.1.5 / redmine: 6.1.6）
  def self.to_build_tag(product, version)
    plain = product == "redmica" && version.is_a?(String) ? version.delete_prefix("v") : version
    raise ArgumentError, "バージョンの書式が不正です（x.y.z形式で指定してください）: #{version.inspect}" unless plain.is_a?(String) && plain.match?(VERSION_PATTERN)

    tag = product == "redmica" ? "v#{plain}" : plain
    raise ArgumentError, "バージョンの書式が不正です: #{version.inspect}" unless valid_build_tag?(product, tag)

    tag
  end

  # --tag の値が正式リリースの書式か
  def self.valid_build_tag?(product, tag)
    pattern = BUILD_TAG_PATTERNS.fetch(product)
    tag.is_a?(String) && tag.match?(pattern)
  end

  def self.parse_product_config(product, section, path)
    raise "設定ファイルの#{product}の形式が不正です（#{path}）" unless section.is_a?(Hash)

    min_version = section["min_version"]
    unless min_version.nil? || (min_version.is_a?(String) && min_version.match?(VERSION_PATTERN))
      raise "設定ファイルの#{product}.min_versionが不正です（#{path}）: #{min_version.inspect}（x.y.z形式で指定してください）"
    end

    exclude = section["exclude"] || []
    raise "設定ファイルの#{product}.excludeは配列で指定してください（#{path}）" unless exclude.is_a?(Array)

    {
      min_version: min_version,
      exclude: exclude.map { |entry| parse_exclude_entry(product, entry, path) }
    }
  end

  def self.parse_exclude_entry(product, entry, path)
    raise "設定ファイルの#{product}.excludeの要素が不正です（#{path}）: #{entry.inspect}" unless entry.is_a?(Hash)

    version = entry["version"]
    reason = entry["reason"]
    unless version.is_a?(String) && version.match?(VERSION_PATTERN)
      raise "設定ファイルの#{product}.excludeのversionが不正です（#{path}）: #{version.inspect}（x.y.z形式で指定してください）"
    end
    if reason.nil? || reason.to_s.strip.empty?
      raise "設定ファイルの#{product}.exclude（#{version}）にreason（除外理由）がありません（#{path}）"
    end

    { version: version, reason: reason.to_s }
  end

  def self.git_tags(url)
    output, status = Open3.capture2e("git", "ls-remote", "--tags", "--refs", url)
    raise "git ls-remote に失敗しました（#{url}）: #{output.strip}" unless status.success?

    output.lines.filter_map { |line| line.split("\t", 2)[1]&.strip&.delete_prefix("refs/tags/") }
  end

  def self.sort_versions(versions)
    versions.uniq.sort_by { |v| Gem::Version.new(v) }
  end
  private_class_method :parse_product_config, :parse_exclude_entry, :git_tags, :sort_versions
end
