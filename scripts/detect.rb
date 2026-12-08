#!/usr/bin/env ruby
# frozen_string_literal: true

# 本家の新バージョンを検知する [DIB-REQ-F08] [DIB-REQ-F09] [DIB-REQ-F11]
#
#   ruby scripts/detect.rb --product redmica|redmine [--format text|json] [--version X.Y.Z] [--require-min-version]

require "optparse"
require "json"
require_relative "lib/version_detector"

def detect_parse_args(argv)
  options = { format: "text" }
  OptionParser.new do |opts|
    opts.banner = "Usage: ruby detect.rb --product redmica|redmine [--format text|json] [--version X.Y.Z] [--require-min-version]"
    opts.on("--product PRODUCT", VersionDetector::PRODUCTS, "対象プロダクト（redmica または redmine、必須）") { |v| options[:product] = v }
    opts.on("--format FORMAT", %w[text json], "出力形式（text: 人が読む形式（既定） / json: --tag形式の配列）") { |v| options[:format] = v }
    opts.on("--version VERSION", "検知を行わず、指定したバージョンだけを --tag 形式で出力する（除外リスト・下限は適用しない）") { |v| options[:version] = v }
    opts.on("--require-min-version", "設定ファイルに min_version が無い場合はエラーにする（自動ビルド用）") { options[:require_min_version] = true }
  end.parse!(argv)

  raise "--product オプションは必須です" unless options[:product]

  options
end

def detect_namespace!
  namespace = ENV["DOCKER_NAMESPACE"]
  raise "環境変数 DOCKER_NAMESPACE が設定されていません" if namespace.nil? || namespace.empty?
  raise "環境変数 DOCKER_NAMESPACE の値が不正です（英小文字・数字・._- のみ）: #{namespace.inspect}" unless namespace.match?(DockerHub::NAME_PATTERN)

  namespace
end

def detect_text_report(product, namespace, result)
  lines = ["[#{product}] 新バージョンの検知結果（#{namespace}/#{product}）"]
  lines << "下限バージョン（min_version）: #{result[:min_version] || '未設定'}"
  lines << "新バージョン（ビルド対象）: #{result[:new_versions].size}件"
  result[:new_versions].each { |v| lines << "  - #{VersionDetector.to_build_tag(product, v)}" }
  lines << "除外リストで対象外: #{result[:excluded].size}件"
  result[:excluded].each { |e| lines << "  - #{e[:version]}: #{e[:reason]}" }
  below = result[:below_min]
  lines << "下限未満で対象外: #{below.size}件#{below.empty? ? '' : "（#{below.first} 〜 #{below.last}）"}"
  lines.join("\n")
end

def detect_main
  options = detect_parse_args(ARGV)
  product = options[:product]
  namespace = detect_namespace!

  if options[:version]
    puts JSON.generate([VersionDetector.to_build_tag(product, options[:version])])
    return
  end

  config = VersionDetector.load_config
  if options[:require_min_version] && config.fetch(product)[:min_version].nil?
    raise "config/auto_build.yml に #{product}.min_version が設定されていないため、自動ビルドできません"
  end

  result = VersionDetector.detect(product, namespace, config)
  if options[:format] == "json"
    puts JSON.generate(result[:new_versions].map { |v| VersionDetector.to_build_tag(product, v) })
  else
    puts detect_text_report(product, namespace, result)
  end
rescue StandardError => e
  warn "エラー: #{e.message}"
  exit 1
end

detect_main
