# frozen_string_literal: true

require "fileutils"
require "tmpdir"

module Fetcher
  REDMICA_REPO_URL = "https://github.com/redmica/redmica.git"

  def self.clone(tag)
    dest = File.join(Dir.tmpdir, "redmica_#{tag}")
    FileUtils.rm_rf(dest)

    puts "RedMicaをclone中: #{tag} → #{dest}"
    run!("git clone --depth 1 --branch #{tag} #{REDMICA_REPO_URL} #{dest}")

    dest
  end

  def self.run!(cmd)
    success = system(cmd)
    raise "コマンド失敗: #{cmd}" unless success
  end
  private_class_method :run!
end
