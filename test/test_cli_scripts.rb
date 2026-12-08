# frozen_string_literal: true

require "minitest/autorun"
require "json"
require_relative "../scripts/lib/version_detector"
require_relative "../scripts/lib/dockerhub_readme"

# [DIB-REQ-F08] [DIB-REQ-F09] [DIB-REQ-F10] [DIB-REQ-F11] エントリポイント（detect.rb / update_dockerhub_readme.rb）
# スクリプトを load して実行する。外部I/O（Docker Hub API・git ls-remote・設定ファイルの読み込み）のみをstubし、
# 引数解析・出力形式・エラー終了の判定は実物のコードで実行する。
class TestCliScripts < Minitest::Test
  SCRIPTS = File.expand_path("../scripts", __dir__)
  ENV_KEYS = %w[DOCKER_NAMESPACE DOCKER_USERNAME DOCKER_PASSWORD SOURCE_REPOSITORY_URL].freeze

  Status = Struct.new(:ok) do
    def success? = ok
  end

  def setup
    @saved_env = ENV_KEYS.to_h { |k| [k, ENV[k]] }
    ENV_KEYS.each { |k| ENV.delete(k) }
    ENV["DOCKER_NAMESPACE"] = "example"
  end

  def teardown
    @saved_env.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end

  # スクリプトを実行し、[stdout, stderr, exit_status]（正常終了は 0）を返す
  def run_script(name, *argv)
    status = 0
    out, err = capture_io do
      ARGV.replace(argv)
      load File.join(SCRIPTS, name)
    rescue SystemExit => e
      status = e.status
    end
    [out, err, status]
  ensure
    ARGV.clear
  end

  CONFIG = {
    "redmica" => { min_version: "3.2.0", exclude: [{ version: "3.2.1", reason: "Rails testが失敗する" }] },
    "redmine" => { min_version: nil, exclude: [] }
  }.freeze

  def with_sources(git_tags: [], hub: {})
    hub_calls = []
    capture = lambda do |*_args, **_opts|
      out = git_tags.map { |t| "0123456789abcdef0123456789abcdef01234567\trefs/tags/#{t}" }.join("\n")
      [out, Status.new(true)]
    end
    list_tags = lambda do |ns, repo|
      hub_calls << [ns, repo]
      hub.fetch([ns, repo]) { raise "想定外のDocker Hub参照: #{ns}/#{repo}" }
    end
    VersionDetector.stub(:load_config, ->(*_args) { CONFIG }) do
      Open3.stub(:capture2e, capture) do
        DockerHub.stub(:list_tags, list_tags) { yield }
      end
    end
    hub_calls
  end

  # ---- detect.rb ----

  def test_detect_json_outputs_build_tags_of_new_versions
    result = nil
    with_sources(git_tags: %w[v3.2.0 v3.2.1 v4.1.4 v4.1.5], hub: { %w[example redmica] => %w[latest 3.2.0 4.1.4] }) do
      result = run_script("detect.rb", "--product", "redmica", "--format", "json")
    end
    out, _err, status = result

    assert_equal 0, status
    assert_equal ["v4.1.5"], JSON.parse(out)
  end

  def test_detect_json_outputs_empty_array_when_nothing_new
    result = nil
    with_sources(git_tags: %w[v4.1.4], hub: { %w[example redmica] => %w[4.1.4] }) do
      result = run_script("detect.rb", "--product", "redmica", "--format", "json")
    end
    out, _err, status = result

    assert_equal 0, status
    assert_equal [], JSON.parse(out)
  end

  def test_detect_text_shows_new_excluded_with_reason_and_below_min
    result = nil
    with_sources(git_tags: %w[v1.0.0 v3.2.1 v4.1.5], hub: { %w[example redmica] => [] }) do
      result = run_script("detect.rb", "--product", "redmica")
    end
    out, _err, status = result

    assert_equal 0, status
    assert_includes out, "4.1.5"
    assert_includes out, "3.2.1"
    assert_includes out, "Rails testが失敗する"
    assert_includes out, "1.0.0"
  end

  def test_detect_with_version_skips_detection_and_ignores_exclusion
    result = nil
    hub_calls = with_sources { result = run_script("detect.rb", "--product", "redmica", "--version", "3.2.1") }
    out, _err, status = result

    assert_equal 0, status
    assert_equal ["v3.2.1"], JSON.parse(out)
    assert_empty hub_calls
  end

  def test_detect_with_invalid_version_exits_with_error
    result = nil
    with_sources { result = run_script("detect.rb", "--product", "redmine", "--version", "6.1.6;id") }
    out, err, status = result

    assert_equal 1, status
    assert_empty out
    assert_includes err, "6.1.6;id"
  end

  def test_detect_require_min_version_fails_when_unset
    result = nil
    hub_calls = with_sources do
      result = run_script("detect.rb", "--product", "redmine", "--format", "json", "--require-min-version")
    end
    _out, err, status = result

    assert_equal 1, status
    assert_match(/min_version/, err)
    assert_empty hub_calls
  end

  def test_detect_require_min_version_passes_when_set
    result = nil
    with_sources(git_tags: %w[v4.1.5], hub: { %w[example redmica] => [] }) do
      result = run_script("detect.rb", "--product", "redmica", "--format", "json", "--require-min-version")
    end

    assert_equal 0, result[2]
  end

  def test_detect_fails_without_docker_namespace
    ENV.delete("DOCKER_NAMESPACE")
    result = nil
    hub_calls = with_sources { result = run_script("detect.rb", "--product", "redmica", "--format", "json") }
    _out, err, status = result

    assert_equal 1, status
    assert_match(/DOCKER_NAMESPACE/, err)
    assert_empty hub_calls
  end

  def test_detect_with_version_still_requires_docker_namespace
    ENV.delete("DOCKER_NAMESPACE")
    result = nil
    with_sources { result = run_script("detect.rb", "--product", "redmica", "--version", "4.1.5") }
    out, err, status = result

    assert_equal 1, status
    assert_empty out
    assert_match(/DOCKER_NAMESPACE/, err)
  end

  def test_detect_fails_with_invalid_docker_namespace
    ENV["DOCKER_NAMESPACE"] = "Example/x"
    result = nil
    hub_calls = with_sources { result = run_script("detect.rb", "--product", "redmica", "--format", "json") }
    _out, err, status = result

    assert_equal 1, status
    assert_match(/DOCKER_NAMESPACE/, err)
    assert_empty hub_calls
  end

  def test_detect_fails_on_docker_hub_error
    result = nil
    DockerHub.stub(:list_tags, ->(*) { raise RuntimeError, "Docker Hub API error: 500" }) do
      VersionDetector.stub(:load_config, ->(*_args) { CONFIG }) do
        result = run_script("detect.rb", "--product", "redmine", "--format", "json")
      end
    end
    out, err, status = result

    assert_equal 1, status
    assert_empty out
    assert_match(/500/, err)
  end

  # ---- update_dockerhub_readme.rb ----

  def test_readme_dry_run_prints_markdown_without_credentials
    result = nil
    DockerHub.stub(:list_tags, ->(_ns, _repo) { %w[latest 4.1.5] }) do
      DockerHub.stub(:login, ->(*) { raise "呼ばれてはいけない" }) do
        result = run_script("update_dockerhub_readme.rb", "--product", "redmica", "--dry-run")
      end
    end
    out, _err, status = result

    assert_equal 0, status
    assert_includes out, "docker pull example/redmica"
    assert_includes out, "latest タグ: `4.1.5`"
  end

  def test_readme_requires_credentials_unless_dry_run
    result = nil
    DockerhubReadme.stub(:update, ->(*, **) { raise "呼ばれてはいけない" }) do
      result = run_script("update_dockerhub_readme.rb", "--product", "redmica")
    end
    _out, err, status = result

    assert_equal 1, status
    assert_match(/DOCKER_USERNAME/, err)
  end

  def test_readme_passes_env_values_to_update
    ENV["DOCKER_USERNAME"] = "user1"
    ENV["DOCKER_PASSWORD"] = "pat-secret"
    ENV["SOURCE_REPOSITORY_URL"] = "https://github.com/example/builder"
    calls = []
    result = nil
    DockerhubReadme.stub(:update, ->(product, **kw) { calls << [product, kw]; "# README" }) do
      result = run_script("update_dockerhub_readme.rb", "--product", "redmine")
    end

    assert_equal 0, result[2]
    expected = { namespace: "example", username: "user1", password: "pat-secret",
                 source_url: "https://github.com/example/builder", dry_run: false }
    assert_equal [["redmine", expected]], calls
    refute_includes result[0], "pat-secret"
  end
end
