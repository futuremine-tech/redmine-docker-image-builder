#!/usr/bin/env ruby
# frozen_string_literal: true

# Docker Hub リポジトリページ（README）を更新する。ビルド・pushとは独立して実行できる [DIB-REQ-F10]
#
#   ruby scripts/update_dockerhub_readme.rb --product redmica|redmine [--dry-run]

require "optparse"
require_relative "lib/dockerhub_readme"

def readme_parse_args(argv)
  options = { dry_run: false }
  OptionParser.new do |opts|
    opts.banner = "Usage: ruby update_dockerhub_readme.rb --product redmica|redmine [--dry-run]"
    opts.on("--product PRODUCT", VersionDetector::PRODUCTS, "対象プロダクト（redmica または redmine、必須）") { |v| options[:product] = v }
    opts.on("--dry-run", "描画結果を表示するだけで、Docker Hubは更新しない") { options[:dry_run] = true }
  end.parse!(argv)

  raise "--product オプションは必須です" unless options[:product]

  options
end

def readme_env(name, required:)
  value = ENV[name]
  value = nil if value&.empty?
  raise "環境変数 #{name} が設定されていません" if required && value.nil?

  value
end

def readme_main
  options = readme_parse_args(ARGV)
  product = options[:product]
  dry_run = options[:dry_run]

  namespace = readme_env("DOCKER_NAMESPACE", required: true)
  raise "環境変数 DOCKER_NAMESPACE の値が不正です（英小文字・数字・._- のみ）: #{namespace.inspect}" unless namespace.match?(DockerHub::NAME_PATTERN)

  username = readme_env("DOCKER_USERNAME", required: !dry_run)
  password = readme_env("DOCKER_PASSWORD", required: !dry_run)

  markdown = DockerhubReadme.update(product, namespace: namespace, username: username, password: password,
                                             source_url: readme_env("SOURCE_REPOSITORY_URL", required: false),
                                             dry_run: dry_run)
  if dry_run
    puts markdown
  else
    puts "Docker HubのREADMEを更新しました: #{namespace}/#{product}"
  end
rescue StandardError => e
  warn "エラー: #{e.message}"
  exit 1
end

readme_main
