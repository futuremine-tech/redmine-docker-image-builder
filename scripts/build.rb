#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "lib/builder"

def parse_args
  options = { product: "redmica" }
  OptionParser.new do |opts|
    opts.banner = "Usage: ruby build.rb --tag <tag> [--product redmica|redmine] [--testonly] [--skiptest]"
    opts.on("--tag TAG", "ビルド対象のタグ（redmicaモード: RedMicaのgitタグ 例 v4.1.1 / redmineモード: 公式Redmineイメージのタグ 例 6.1.2）") { |v| options[:tag] = v }
    opts.on("--product PRODUCT", %w[redmica redmine], "対象プロダクト（redmica または redmine、デフォルト: redmica）") { |v| options[:product] = v }
    opts.on("--testonly", "テストのみ実行（本番イメージのビルド・pushをスキップ、テスト用イメージを保持）") { options[:testonly] = true }
    opts.on("--skiptest", "テストをスキップして本番イメージのビルド・pushを実行") { options[:skiptest] = true }
  end.parse!

  raise "--tag オプションは必須です" unless options[:tag]

  options
end

def main
  options = parse_args
  Builder.run(options)
rescue => e
  warn "エラー: #{e.message}"
  exit 1
end

main
