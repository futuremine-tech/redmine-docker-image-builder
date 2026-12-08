# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "tmpdir"

# [DIB #139] test/run_all.rb の COVERAGE 環境変数分岐。SimpleCov.start はテスト対象コードのrequireより
# 前に呼ぶ必要があり、同一minitestプロセス内では検証できないため、run_all.rb を実際にsubprocessとして
# 起動し、カバレッジレポートの生成有無を確認する（外部プロセス境界そのものが検証対象のため、モック化しない）。
class TestRunAllCoverage < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  GUARD_ENV = "DIB_SKIP_COVERAGE_SUBPROCESS_TEST"

  def setup
    skip "再帰防止のため、subprocess内では本テストをスキップする" if ENV[GUARD_ENV]
  end

  def run_tests_in_subprocess(coverage:, coverage_dir:)
    env = {
      GUARD_ENV => "1",
      "COVERAGE" => coverage ? "1" : nil,
      "SIMPLECOV_COVERAGE_DIR" => coverage_dir,
    }
    Open3.capture3(env, "ruby", "test/run_all.rb", chdir: ROOT)
  end

  def test_coverage_report_is_generated_when_coverage_env_is_set
    Dir.mktmpdir do |dir|
      run_tests_in_subprocess(coverage: true, coverage_dir: dir)
      assert File.exist?(File.join(dir, ".resultset.json")),
             "COVERAGE=1 時にカバレッジレポートが生成されていない"
    end
  end

  def test_coverage_report_is_not_generated_without_coverage_env
    Dir.mktmpdir do |dir|
      run_tests_in_subprocess(coverage: false, coverage_dir: dir)
      refute File.exist?(File.join(dir, ".resultset.json")),
             "COVERAGE未設定でもカバレッジレポートが生成されている"
    end
  end
end
