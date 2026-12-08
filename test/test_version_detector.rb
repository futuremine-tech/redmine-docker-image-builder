# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../scripts/lib/version_detector"

# [DIB-REQ-F08] [DIB-REQ-F09] [DIB-REQ-F11] 新バージョンの判定・設定ファイル・タグ書式
# 外部I/O（git ls-remote の実行 = Open3.capture2e、Docker HubのAPI = DockerHub.list_tags）のみをstubし、
# 正式リリースの絞り込み・判定式・設定ファイルの検証・タグ書式の検証は実物のコードで実行する。
class TestVersionDetector < Minitest::Test
  Status = Struct.new(:ok) do
    def success? = ok
  end

  REDMICA_URL = "https://github.com/redmica/redmica.git"

  def ls_remote_output(tags)
    tags.map { |t| "0123456789abcdef0123456789abcdef01234567\trefs/tags/#{t}" }.join("\n") + "\n"
  end

  # git ls-remote（Open3.capture2e）と DockerHub.list_tags をstubする。
  # git_tags: redmica本家のgitタグ、hub: { [namespace, repo] => tags }
  def with_sources(git_tags: [], hub: {}, git_ok: true)
    git_calls = []
    hub_calls = []
    capture = lambda do |*args, **_opts|
      git_calls << args.flatten
      [git_ok ? ls_remote_output(git_tags) : "fatal: unable to access", Status.new(git_ok)]
    end
    list_tags = lambda do |namespace, repo|
      hub_calls << [namespace, repo]
      hub.fetch([namespace, repo]) { raise "想定外のDocker Hub参照: #{namespace}/#{repo}" }
    end
    Open3.stub(:capture2e, capture) do
      DockerHub.stub(:list_tags, list_tags) { yield }
    end
    { git: git_calls, hub: hub_calls }
  end

  def config(redmica: {}, redmine: {})
    {
      "redmica" => { min_version: nil, exclude: [] }.merge(redmica),
      "redmine" => { min_version: nil, exclude: [] }.merge(redmine)
    }
  end

  # ---- upstream_versions ----

  def test_upstream_versions_redmica_keeps_only_release_tags_in_version_order
    result = nil
    calls = with_sources(git_tags: %w[v4.1.10 v4.1.9 v4.2.0-rc1 v1.0.0 foo 4.1.8 v4.2]) do
      result = VersionDetector.upstream_versions("redmica")
    end

    assert_equal %w[1.0.0 4.1.9 4.1.10], result
    assert_equal [["git", "ls-remote", "--tags", "--refs", REDMICA_URL]], calls[:git]
  end

  def test_upstream_versions_redmica_raises_when_git_fails
    error = assert_raises(RuntimeError) do
      with_sources(git_ok: false) { VersionDetector.upstream_versions("redmica") }
    end
    assert_match(/git ls-remote/, error.message)
  end

  def test_upstream_versions_redmine_keeps_only_xyz_tags_from_official_image
    tags = %w[latest trixie 7.0.3 7.0.3-trixie 7.0 7 6.1.6-alpine3.24 6.1.6 6.1.6-bookworm 6.0.12 5.1.0-rc]
    result = nil
    calls = with_sources(hub: { %w[library redmine] => tags }) { result = VersionDetector.upstream_versions("redmine") }

    assert_equal %w[6.0.12 6.1.6 7.0.3], result
    assert_equal [%w[library redmine]], calls[:hub]
  end

  def test_upstream_versions_redmine_propagates_docker_hub_error
    list_tags = ->(_ns, _repo) { raise RuntimeError, "Docker Hub API error: 500" }
    DockerHub.stub(:list_tags, list_tags) do
      error = assert_raises(RuntimeError) { VersionDetector.upstream_versions("redmine") }
      assert_match(/Docker Hub API error/, error.message)
    end
  end

  # ---- pushed_versions ----

  def test_pushed_versions_ignores_non_version_tags
    result = nil
    calls = with_sources(hub: { %w[futuremine redmica] => %w[latest 4.1.4 3.2.0 4.1.4-test foo] }) do
      result = VersionDetector.pushed_versions("futuremine", "redmica")
    end

    assert_equal %w[3.2.0 4.1.4], result.sort
    assert_equal [%w[futuremine redmica]], calls[:hub]
  end

  # ---- detect ----

  def test_detect_redmica_returns_unpushed_versions_with_exclusion_and_min_version
    cfg = config(redmica: { min_version: "3.2.0", exclude: [{ version: "3.2.1", reason: "Rails testが失敗する" }] })
    result = nil
    with_sources(
      git_tags: %w[v1.0.0 v3.1.7 v3.2.0 v3.2.1 v3.2.2 v4.1.4 v4.1.5 v4.1.10 v4.1.9 v4.2.0-rc1],
      hub: { %w[futuremine redmica] => %w[latest 3.2.0 3.2.2 4.1.4] }
    ) { result = VersionDetector.detect("redmica", "futuremine", cfg) }

    assert_equal %w[4.1.5 4.1.9 4.1.10], result[:new_versions]
    assert_equal [{ version: "3.2.1", reason: "Rails testが失敗する" }], result[:excluded]
    assert_equal %w[1.0.0 3.1.7], result[:below_min]
    assert_equal "3.2.0", result[:min_version]
  end

  def test_detect_includes_version_equal_to_min_version
    cfg = config(redmine: { min_version: "6.1.6" })
    result = nil
    with_sources(hub: { %w[library redmine] => %w[6.1.5 6.1.6 7.0.3], %w[futuremine redmine] => [] }) do
      result = VersionDetector.detect("redmine", "futuremine", cfg)
    end

    assert_equal %w[6.1.6 7.0.3], result[:new_versions]
    assert_equal %w[6.1.5], result[:below_min]
  end

  def test_detect_without_min_version_has_no_lower_bound
    result = nil
    with_sources(hub: { %w[library redmine] => %w[4.2.0 7.0.3], %w[futuremine redmine] => %w[7.0.3] }) do
      result = VersionDetector.detect("redmine", "futuremine", config)
    end

    assert_equal %w[4.2.0], result[:new_versions]
    assert_equal [], result[:below_min]
    assert_nil result[:min_version]
  end

  def test_detect_returns_empty_when_everything_is_pushed
    result = nil
    with_sources(git_tags: %w[v4.1.4], hub: { %w[futuremine redmica] => %w[latest 4.1.4] }) do
      result = VersionDetector.detect("redmica", "futuremine", config)
    end

    assert_equal [], result[:new_versions]
  end

  def test_detect_treats_missing_push_repository_as_nothing_pushed
    result = nil
    with_sources(git_tags: %w[v4.1.4 v4.1.5], hub: { %w[newuser redmica] => [] }) do
      result = VersionDetector.detect("redmica", "newuser", config(redmica: { min_version: "4.1.5" }))
    end

    assert_equal %w[4.1.5], result[:new_versions]
  end

  # ---- to_build_tag / valid_build_tag? ----

  def test_to_build_tag_redmica_adds_v_prefix
    assert_equal "v4.1.5", VersionDetector.to_build_tag("redmica", "4.1.5")
    assert_equal "v4.1.5", VersionDetector.to_build_tag("redmica", "v4.1.5")
  end

  def test_to_build_tag_redmine_keeps_plain_version
    assert_equal "6.1.6", VersionDetector.to_build_tag("redmine", "6.1.6")
  end

  def test_to_build_tag_rejects_invalid_values
    ["6.1.6;id", "v6.1.6", "6.1", "7.0.0-rc1", "", "6.1.6\n"].each do |value|
      assert_raises(ArgumentError, "redmine: #{value.inspect}") { VersionDetector.to_build_tag("redmine", value) }
    end
    ["4.1.5 && id", "vv4.1.5", "v4.2.0-rc1"].each do |value|
      assert_raises(ArgumentError, "redmica: #{value.inspect}") { VersionDetector.to_build_tag("redmica", value) }
    end
  end

  def test_valid_build_tag
    assert_equal true, VersionDetector.valid_build_tag?("redmica", "v4.1.1")
    assert_equal false, VersionDetector.valid_build_tag?("redmica", "4.1.1")
    assert_equal false, VersionDetector.valid_build_tag?("redmica", "v4.1.1;id")
    assert_equal true, VersionDetector.valid_build_tag?("redmine", "6.1.2")
    assert_equal false, VersionDetector.valid_build_tag?("redmine", "v6.1.2")
    assert_equal false, VersionDetector.valid_build_tag?("redmine", "6.1.2-bookworm")
    assert_equal false, VersionDetector.valid_build_tag?("redmine", "6.1.2\nid")
  end

  # ---- load_config ----

  def write_config(content)
    dir = Dir.mktmpdir
    path = File.join(dir, "auto_build.yml")
    File.write(path, content)
    path
  end

  def test_load_config_parses_min_version_and_exclude
    path = write_config(<<~YAML)
      redmica:
        min_version: "3.2.0"
        exclude:
          - version: "3.2.1"
            reason: "Rails testが失敗する"
      redmine:
        exclude: []
    YAML

    expected = {
      "redmica" => { min_version: "3.2.0", exclude: [{ version: "3.2.1", reason: "Rails testが失敗する" }] },
      "redmine" => { min_version: nil, exclude: [] }
    }
    assert_equal expected, VersionDetector.load_config(path)
  end

  def test_load_config_fills_missing_product_section
    path = write_config(<<~YAML)
      redmica:
        min_version: "3.2.0"
    YAML

    config = VersionDetector.load_config(path)
    assert_equal({ min_version: "3.2.0", exclude: [] }, config["redmica"])
    assert_equal({ min_version: nil, exclude: [] }, config["redmine"])
  end

  def test_load_config_raises_when_reason_missing
    path = write_config(<<~YAML)
      redmica:
        exclude:
          - version: "3.2.1"
    YAML

    error = assert_raises(RuntimeError) { VersionDetector.load_config(path) }
    assert_match(/reason/, error.message)
  end

  def test_load_config_raises_when_exclude_version_invalid
    path = write_config(<<~YAML)
      redmica:
        exclude:
          - version: "v3.2"
            reason: "x"
    YAML

    error = assert_raises(RuntimeError) { VersionDetector.load_config(path) }
    assert_match(/v3\.2/, error.message)
  end

  def test_load_config_raises_when_min_version_invalid
    path = write_config(<<~YAML)
      redmine:
        min_version: "latest"
    YAML

    error = assert_raises(RuntimeError) { VersionDetector.load_config(path) }
    assert_match(/min_version/, error.message)
  end

  def test_load_config_raises_on_yaml_syntax_error
    path = write_config("redmica: [unclosed\n")

    error = assert_raises(RuntimeError) { VersionDetector.load_config(path) }
    assert_match(/auto_build\.yml/, error.message)
  end

  def test_repository_config_file_is_valid
    config = VersionDetector.load_config
    assert_equal %w[redmica redmine], config.keys.sort
  end
end
