# frozen_string_literal: true

require "minitest/autorun"
require "yaml"

# [DIB-REQ-F08] [DIB-REQ-F11] GitHub Actions ワークフロー定義の静的チェック（設計 4.4節のセキュリティ方針）
# ワークフローの実際の動作確認はユーザーが実行基盤上で行う（TEST-MATRIX参照）。ここでは定義ファイルを
# YAMLとして読み込み、script injection対策・Actionsの固定・権限・定期実行の停止スイッチを検証する。
class TestWorkflows < Minitest::Test
  DIR = File.expand_path("../.github/workflows", __dir__)
  FILES = %w[auto-build.yml _product-cycle.yml].freeze

  def load_workflow(name)
    path = File.join(DIR, name)
    assert File.exist?(path), "ワークフローが存在しない: #{path}"
    YAML.safe_load(File.read(path), aliases: false)
  end

  def steps(workflow)
    (workflow["jobs"] || {}).values.flat_map { |job| job["steps"] || [] }
  end

  def test_run_scripts_do_not_interpolate_expressions
    FILES.each do |name|
      steps(load_workflow(name)).each do |step|
        next unless step["run"]

        refute_includes step["run"], "${{", "#{name}: run 内で ${{ }} を直接使っている（env経由で渡すこと）: #{step['name']}"
      end
    end
  end

  def test_external_actions_are_pinned_by_commit_sha
    FILES.each do |name|
      steps(load_workflow(name)).each do |step|
        next unless step["uses"]

        assert_match(/@[0-9a-f]{40}\z/, step["uses"], "#{name}: Actionsをコミットハッシュで固定していない: #{step['uses']}")
      end
    end
  end

  def test_permissions_are_read_only
    FILES.each do |name|
      assert_equal({ "contents" => "read" }, load_workflow(name)["permissions"], "#{name}: permissions")
    end
  end

  def test_schedule_runs_only_when_enabled_by_variable
    workflow = load_workflow("auto-build.yml")
    triggers = workflow[true] || workflow["on"] # YAML 1.1 では on: が true として読まれる
    assert triggers.key?("schedule"), "schedule トリガーがない"
    assert triggers.key?("workflow_dispatch"), "workflow_dispatch トリガーがない"

    workflow["jobs"].each do |job_name, job|
      assert_includes job["if"].to_s, "vars.AUTO_BUILD_SCHEDULE_ENABLED == 'true'", "#{job_name}: 定期実行の停止スイッチがない"
    end
  end

  def test_build_matrix_runs_sequentially_without_fail_fast
    build = load_workflow("_product-cycle.yml")["jobs"]["build"]
    assert_equal 1, build.dig("strategy", "max-parallel"), "build ジョブの max-parallel"
    assert_equal false, build.dig("strategy", "fail-fast"), "build ジョブの fail-fast"
    assert build["timeout-minutes"], "build ジョブに timeout-minutes がない"
  end

  # [DIB-REQ-F19] ビルドステップにだけ Discord の Webhook URL を secrets 経由で渡す
  def test_build_step_receives_discord_webhook_url_from_secrets
    jobs = load_workflow("_product-cycle.yml")["jobs"]
    build_step = jobs["build"]["steps"].find { |step| step["run"].to_s.include?("scripts/build.rb") }
    refute_nil build_step, "build.rb を呼ぶステップが無い"
    assert_equal "${{ secrets.DISCORD_WEBHOOK_URL }}", build_step.dig("env", "DISCORD_WEBHOOK_URL")

    (jobs.keys - ["build"]).each do |job_name|
      jobs[job_name]["steps"].each do |step|
        refute (step["env"] || {}).key?("DISCORD_WEBHOOK_URL"), "#{job_name}: ビルド以外のジョブに DISCORD_WEBHOOK_URL を渡している"
      end
    end
  end

  # [DIB-REQ-F20] ビルドステップにだけ X API の認証情報4つを secrets 経由で渡す
  X_SECRETS = %w[X_CONSUMER_KEY X_CONSUMER_SECRET X_ACCESS_TOKEN X_ACCESS_TOKEN_SECRET].freeze

  def test_build_step_receives_x_credentials_from_secrets
    jobs = load_workflow("_product-cycle.yml")["jobs"]
    build_step = jobs["build"]["steps"].find { |step| step["run"].to_s.include?("scripts/build.rb") }
    refute_nil build_step, "build.rb を呼ぶステップが無い"
    X_SECRETS.each do |name|
      assert_equal "${{ secrets.#{name} }}", build_step.dig("env", name), name
    end

    (jobs.keys - ["build"]).each do |job_name|
      jobs[job_name]["steps"].each do |step|
        X_SECRETS.each do |name|
          refute (step["env"] || {}).key?(name), "#{job_name}: ビルド以外のジョブに #{name} を渡している"
        end
      end
    end
  end
end
