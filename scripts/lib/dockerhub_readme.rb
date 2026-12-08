# frozen_string_literal: true

require "erb"
require "rubygems/version"
require_relative "docker_hub"
require_relative "version_detector"

# Docker Hub リポジトリページ（README）の描画・更新 [DIB-REQ-F10]
module DockerhubReadme
  TEMPLATE_DIR = File.expand_path("../../dockerhub", __dir__)

  # dockerhub/README.<product>.md.erb を描画する。
  # 差し込む値は namespace・latest_version・source_url のみ（環境固有情報はテンプレートに書かない。6.5節）
  def self.render(product, namespace:, latest_version:, source_url:)
    raise ArgumentError, "不明なproductです: #{product.inspect}" unless VersionDetector::PRODUCTS.include?(product)

    template_path = File.join(TEMPLATE_DIR, "README.#{product}.md.erb")
    vars = { namespace: namespace, latest_version: latest_version, source_url: source_url }
    ERB.new(File.read(template_path), trim_mode: "-").result_with_hash(vars)
  end

  # latest タグが指すバージョン = push 済みバージョンの最大値（無ければ nil）
  def self.latest_version(namespace, product)
    VersionDetector.pushed_versions(namespace, product).max_by { |v| Gem::Version.new(v) }
  end

  # 最新バージョンを求めて描画し、dry_run でなければ Docker Hub の Repository Overview を更新する
  def self.update(product, namespace:, username:, password:, source_url:, dry_run: false)
    markdown = render(product, namespace: namespace, latest_version: latest_version(namespace, product), source_url: source_url)
    return markdown if dry_run

    token = DockerHub.login(username, password)
    DockerHub.update_full_description(namespace, product, token, markdown)
    markdown
  end
end
