# frozen_string_literal: true

require "minitest/autorun"
require "shellwords"
require "open3"
require_relative "../scripts/lib/docker_builder"

class TestDockerBuilder < Minitest::Test
  # [DIB-REQ-F12] [DIB-REQ-F13] build_test・build_production に渡す採用バージョン類
  BUILD_ARGS = { safe_ruby_version: "3.4.13", debian_codename: "trixie", nokogiri_version: "1.19.7" }.freeze
  def setup
    @original_maintainer = ENV["MAINTAINER"]
  end

  def teardown
    if @original_maintainer.nil?
      ENV.delete("MAINTAINER")
    else
      ENV["MAINTAINER"] = @original_maintainer
    end
  end

  def test_build_test_success
    DockerBuilder.stub(:system, true) do
      assert_nil DockerBuilder.build_test("redmica", "/tmp/src", "6.1.2", "futuremine/redmica:4.1.1-test", true, false, **BUILD_ARGS)
    end
  end

  def test_build_test_raises_on_failure
    DockerBuilder.stub(:system, false) do
      assert_raises(RuntimeError) do
        DockerBuilder.build_test("redmica", "/tmp/src", "6.1.2", "futuremine/redmica:4.1.1-test", true, false, **BUILD_ARGS)
      end
    end
  end

  def test_build_test_includes_product_build_arg_for_redmica
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_test("redmica", "/tmp/src", "6.1.2", "futuremine/redmica:4.1.1-test", true, false, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg PRODUCT=redmica")
  end

  def test_build_test_includes_product_build_arg_for_redmine
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_test("redmine", "/tmp/src", "6.1.2", "futuremine/redmine:6.1.2-test", false, false, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg PRODUCT=redmine")
  end

  def test_build_test_includes_install_pandoc_build_arg_true
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_test("redmine", "/tmp/src", "7.0.0", "futuremine/redmine:7.0.0-test", true, false, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg INSTALL_PANDOC=true")
  end

  def test_build_test_includes_install_pandoc_build_arg_false
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_test("redmine", "/tmp/src", "6.1.2", "futuremine/redmine:6.1.2-test", false, false, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg INSTALL_PANDOC=false")
  end

  def test_build_test_includes_apply_mercurial_patch_build_arg_true
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_test("redmine", "/tmp/src", "5.1.12", "futuremine/redmine:5.1.12-test", false, true, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg APPLY_MERCURIAL_PATCH=true")
  end

  def test_build_test_includes_apply_mercurial_patch_build_arg_false
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_test("redmine", "/tmp/src", "6.1.2", "futuremine/redmine:6.1.2-test", false, false, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg APPLY_MERCURIAL_PATCH=false")
  end

  def test_build_test_includes_maintainer_build_arg_when_set
    ENV["MAINTAINER"] = "Taro Yamada <taro@example.com>"
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_test("redmica", "/tmp/src", "6.1.2", "futuremine/redmica:4.1.1-test", true, false, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg MAINTAINER=#{Shellwords.escape('Taro Yamada <taro@example.com>')}")
  end

  def test_build_test_includes_empty_maintainer_build_arg_when_unset
    ENV.delete("MAINTAINER")
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_test("redmica", "/tmp/src", "6.1.2", "futuremine/redmica:4.1.1-test", true, false, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg MAINTAINER=#{Shellwords.escape('')}")
  end

  def test_build_production_success
    DockerBuilder.stub(:system, true) do
      assert_nil DockerBuilder.build_production("redmica", "/tmp/src", "6.1.2", "futuremine/redmica:4.1.1", "4.1.1", true, false, **BUILD_ARGS)
    end
  end

  def test_build_production_raises_on_failure
    DockerBuilder.stub(:system, false) do
      assert_raises(RuntimeError) do
        DockerBuilder.build_production("redmica", "/tmp/src", "6.1.2", "futuremine/redmica:4.1.1", "4.1.1", true, false, **BUILD_ARGS)
      end
    end
  end

  def test_build_production_redmica_includes_redmica_version_arg
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_production("redmica", "/tmp/src", "6.1.2", "futuremine/redmica:4.1.1", "4.1.1", true, false, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg REDMICA_VERSION=4.1.1")
    assert cmds.first.include?("--build-arg PRODUCT=redmica")
  end

  def test_build_production_redmine_excludes_redmica_version_arg
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_production("redmine", "/tmp/src", "6.1.2", "futuremine/redmine:6.1.2", nil, false, false, **BUILD_ARGS)
    end
    refute cmds.first.include?("REDMICA_VERSION")
    assert cmds.first.include?("--build-arg PRODUCT=redmine")
  end

  def test_build_production_includes_install_pandoc_build_arg_true
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_production("redmine", "/tmp/src", "7.0.0", "futuremine/redmine:7.0.0", nil, true, false, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg INSTALL_PANDOC=true")
  end

  def test_build_production_includes_install_pandoc_build_arg_false
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_production("redmine", "/tmp/src", "6.1.2", "futuremine/redmine:6.1.2", nil, false, false, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg INSTALL_PANDOC=false")
  end

  def test_build_production_includes_apply_mercurial_patch_build_arg_true
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_production("redmine", "/tmp/src", "5.1.12", "futuremine/redmine:5.1.12", nil, false, true, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg APPLY_MERCURIAL_PATCH=true")
  end

  def test_build_production_includes_apply_mercurial_patch_build_arg_false
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_production("redmine", "/tmp/src", "6.1.2", "futuremine/redmine:6.1.2", nil, false, false, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg APPLY_MERCURIAL_PATCH=false")
  end

  def test_build_production_includes_maintainer_build_arg_when_set
    ENV["MAINTAINER"] = "Taro Yamada <taro@example.com>"
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_production("redmica", "/tmp/src", "6.1.2", "futuremine/redmica:4.1.1", "4.1.1", true, false, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg MAINTAINER=#{Shellwords.escape('Taro Yamada <taro@example.com>')}")
  end

  def test_build_production_includes_empty_maintainer_build_arg_when_unset
    ENV.delete("MAINTAINER")
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_production("redmica", "/tmp/src", "6.1.2", "futuremine/redmica:4.1.1", "4.1.1", true, false, **BUILD_ARGS)
    end
    assert cmds.first.include?("--build-arg MAINTAINER=#{Shellwords.escape('')}")
  end

  # ---- テスト実行と判定 [DIB-REQ-F14] ----
  # テストコマンドは run_capture（出力を表示しながら取り込む）で実行する。
  # system は docker rmi（テスト用イメージの削除）にだけ使い、それ以外が来たら失敗させる。

  PASS_OUTPUT = <<~OUT
    Finished in 1.0s
    6156 runs, 29080 assertions, 0 failures, 0 errors, 11 skips
  OUT

  FAILURE_OUTPUT = <<~OUT
    Failure:
    ThemesTest#test_application_css [test/integration/lib/redmine/themes_test.rb:37]:
    Expected at least 1 element matching "link[rel=stylesheet]", found 0.

    Failure:
    Redmine::WikiFormatting::CommonMark::SanitizationFilterTest#test_should_sanitize_html_strings [test/unit/lib/redmine/wiki_formatting/common_mark/sanitization_filter_test.rb:153]:
    --- expected

    6156 runs, 29080 assertions, 2 failures, 0 errors, 11 skips
  OUT

  SANITIZE_TEST = "Redmine::WikiFormatting::CommonMark::SanitizationFilterTest#test_should_sanitize_html_strings"

  def rmi_only_system(removed)
    lambda do |cmd|
      raise "テストの実行は run_capture 経由で行うこと: #{cmd}" unless cmd.include?("docker rmi")

      removed << cmd
      true
    end
  end

  def test_test_runs_scm_setup_commands_via_run_capture
    captured = []
    DockerBuilder.stub(:run_capture, ->(cmd) { captured << cmd; [PASS_OUTPUT, true] }) do
      DockerBuilder.stub(:system, rmi_only_system([])) do
        DockerBuilder.test("futuremine/redmica:4.1.1-test")
      end
    end
    assert_equal 1, captured.size
    assert_match(/docker run/, captured.first)
    assert_match(/test:scm:setup/, captured.first)
  end

  def test_test_removes_image_on_success
    removed = []
    DockerBuilder.stub(:run_capture, ->(_cmd) { [PASS_OUTPUT, true] }) do
      DockerBuilder.stub(:system, rmi_only_system(removed)) do
        DockerBuilder.test("futuremine/redmica:4.1.1-test")
      end
    end
    assert removed.any? { |cmd| cmd.include?("futuremine/redmica:4.1.1-test") }
  end

  def test_test_removes_image_on_failure
    removed = []
    DockerBuilder.stub(:run_capture, ->(_cmd) { [FAILURE_OUTPUT, false] }) do
      DockerBuilder.stub(:system, rmi_only_system(removed)) do
        error = assert_raises(RuntimeError) { DockerBuilder.test("futuremine/redmica:4.1.1-test") }
        assert_match(/許容リストに無い/, error.message)
      end
    end
    assert removed.any? { |cmd| cmd.include?("futuremine/redmica:4.1.1-test") }
  end

  def test_test_keep_true_retains_image
    removed = []
    DockerBuilder.stub(:run_capture, ->(_cmd) { [PASS_OUTPUT, true] }) do
      DockerBuilder.stub(:system, rmi_only_system(removed)) do
        DockerBuilder.test("futuremine/redmica:4.1.1-test", keep: true)
      end
    end
    assert_empty removed
  end

  def test_test_passes_when_all_failures_are_allowed
    allowed = ["ThemesTest#test_application_css", SANITIZE_TEST]
    out, = capture_io do
      DockerBuilder.stub(:run_capture, ->(_cmd) { [FAILURE_OUTPUT, false] }) do
        DockerBuilder.stub(:system, rmi_only_system([])) do
          DockerBuilder.test("futuremine/redmine:7.0.3-test", allowed_failures: allowed)
        end
      end
    end
    assert_match(/許容.*ThemesTest#test_application_css/, out)
  end

  def test_test_raises_listing_only_unexpected_failures
    DockerBuilder.stub(:run_capture, ->(_cmd) { [FAILURE_OUTPUT, false] }) do
      DockerBuilder.stub(:system, rmi_only_system([])) do
        error = assert_raises(RuntimeError) do
          DockerBuilder.test("futuremine/redmine:7.0.3-test", allowed_failures: ["ThemesTest#test_application_css"])
        end
        assert_match(/許容リストに無い/, error.message)
        assert_includes error.message, SANITIZE_TEST
        refute_includes error.message, "ThemesTest#test_application_css"
      end
    end
  end

  def test_test_logs_allowed_tests_that_did_not_fail
    out, = capture_io do
      DockerBuilder.stub(:run_capture, ->(_cmd) { [PASS_OUTPUT, true] }) do
        DockerBuilder.stub(:system, rmi_only_system([])) do
          DockerBuilder.test("futuremine/redmine:7.0.3-test", allowed_failures: ["ThemesTest#test_application_css"])
        end
      end
    end
    assert_match(/解消.*ThemesTest#test_application_css|ThemesTest#test_application_css.*解消/m, out)
  end

  def test_push_skipped_when_no_env
    ENV.delete("PUSH_DOCKERHUB")
    ENV.delete("PUSH_GHCR")
    DockerBuilder.stub(:system, ->(*) { raise "呼ばれてはいけない" }) do
      assert_equal [], DockerBuilder.push("futuremine/redmica:4.1.1")
    end
  end

  def test_push_dockerhub_raises_without_credentials
    ENV["PUSH_DOCKERHUB"] = "1"
    ENV.delete("DOCKER_USERNAME")
    ENV.delete("DOCKER_PASSWORD")
    assert_raises(RuntimeError) { DockerBuilder.push("futuremine/redmica:4.1.1") }
  ensure
    ENV.delete("PUSH_DOCKERHUB")
  end

  # ---- [DIB-REQ-F12] [DIB-REQ-F13] Ruby・Nokogiriの採用バージョンのbuild-arg ----

  def test_build_test_includes_ruby_codename_and_nokogiri_build_args
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_test("redmine", "/tmp/src", "7.0.3", "futuremine/redmine:7.0.3-test", true, false,
                               safe_ruby_version: "4.0.10", debian_codename: "trixie", nokogiri_version: "1.19.7")
    end
    assert_includes cmds.first, "--build-arg REPLACE_RUBY=true"
    assert_includes cmds.first, "--build-arg SAFE_RUBY_VERSION=4.0.10"
    assert_includes cmds.first, "--build-arg DEBIAN_CODENAME=trixie"
    assert_includes cmds.first, "--build-arg NOKOGIRI_VERSION=1.19.7"
  end

  def test_build_production_includes_ruby_codename_and_nokogiri_build_args
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_production("redmica", "/tmp/src", "6.0.5", "futuremine/redmica:3.2.0", "3.2.0", false, true,
                                     safe_ruby_version: "3.3.14", debian_codename: "bookworm", nokogiri_version: "1.19.7")
    end
    assert_includes cmds.first, "--build-arg REPLACE_RUBY=true"
    assert_includes cmds.first, "--build-arg SAFE_RUBY_VERSION=3.3.14"
    assert_includes cmds.first, "--build-arg DEBIAN_CODENAME=bookworm"
    assert_includes cmds.first, "--build-arg NOKOGIRI_VERSION=1.19.7"
  end

  # 差し替えを行わない系列（safe_ruby_version: nil）では Ruby 関連の build-arg を渡さない
  def test_build_commands_skip_ruby_args_when_safe_ruby_version_is_nil
    no_replace = { safe_ruby_version: nil, debian_codename: nil, nokogiri_version: "1.19.7" }
    cmds = []
    DockerBuilder.stub(:system, ->(cmd) { cmds << cmd; true }) do
      DockerBuilder.build_test("redmine", "/tmp/src", "5.1.12", "futuremine/redmine:5.1.12-test", false, true, **no_replace)
      DockerBuilder.build_production("redmine", "/tmp/src", "5.1.12", "futuremine/redmine:5.1.12", nil, false, true, **no_replace)
    end
    assert_equal 2, cmds.size
    cmds.each do |cmd|
      assert_includes cmd, "--build-arg REPLACE_RUBY=false"
      assert_includes cmd, "--build-arg NOKOGIRI_VERSION=1.19.7"
      refute_includes cmd, "SAFE_RUBY_VERSION"
      refute_includes cmd, "DEBIAN_CODENAME"
    end
  end

  # ---- [DIB-REQ-F12] ベースイメージの Debian codename ----

  OS_RELEASE_TRIXIE = <<~OS
    PRETTY_NAME="Debian GNU/Linux 13 (trixie)"
    NAME="Debian GNU/Linux"
    VERSION_ID="13"
    VERSION="13 (trixie)"
    VERSION_CODENAME=trixie
    ID=debian
  OS

  def test_base_codename_returns_trixie_running_docker_without_shell
    calls = []
    capture = ->(*args, **_opts) { calls << args.flatten; [OS_RELEASE_TRIXIE, Status.new(true)] }
    Open3.stub(:capture2e, capture) do
      assert_equal "trixie", DockerBuilder.base_codename("7.0.3")
    end
    assert_equal [%w[docker run --rm --entrypoint cat redmine:7.0.3 /etc/os-release]], calls
  end

  def test_base_codename_returns_bookworm
    capture = ->(*_args, **_opts) { [OS_RELEASE_TRIXIE.gsub("trixie", "bookworm").gsub("13", "12"), Status.new(true)] }
    Open3.stub(:capture2e, capture) do
      assert_equal "bookworm", DockerBuilder.base_codename("6.0.5")
    end
  end

  def test_base_codename_raises_when_command_fails
    capture = ->(*_args, **_opts) { ["Unable to find image 'redmine:9.9.9' locally", Status.new(false)] }
    Open3.stub(:capture2e, capture) do
      error = assert_raises(RuntimeError) { DockerBuilder.base_codename("9.9.9") }
      assert_match(/redmine:9\.9\.9/, error.message)
      assert_match(/codename/, error.message)
    end
  end

  def test_base_codename_raises_without_version_codename
    capture = ->(*_args, **_opts) { [OS_RELEASE_TRIXIE.sub(/^VERSION_CODENAME=.*\n/, ""), Status.new(true)] }
    Open3.stub(:capture2e, capture) do
      error = assert_raises(RuntimeError) { DockerBuilder.base_codename("7.0.3") }
      assert_match(/VERSION_CODENAME/, error.message)
    end
  end

  def test_base_codename_rejects_invalid_codename
    capture = ->(*_args, **_opts) { [OS_RELEASE_TRIXIE.sub("VERSION_CODENAME=trixie", "VERSION_CODENAME=trixie;id"), Status.new(true)] }
    Open3.stub(:capture2e, capture) do
      error = assert_raises(RuntimeError) { DockerBuilder.base_codename("7.0.3") }
      assert_match(/不正/, error.message)
    end
  end

  # ---- [DIB-REQ-F08] latestタグのpush ----

  def test_push_latest_tags_and_pushes_latest
    commands = []
    DockerBuilder.stub(:system, ->(cmd) { commands << cmd; true }) do
      DockerBuilder.push_latest("futuremine/redmica:4.1.5")
    end

    assert_equal ["docker tag futuremine/redmica:4.1.5 futuremine/redmica:latest",
                  "docker push futuremine/redmica:latest"], commands
  end

  def test_push_latest_raises_on_failure
    DockerBuilder.stub(:system, false) do
      error = assert_raises(RuntimeError) { DockerBuilder.push_latest("futuremine/redmica:4.1.5") }
      assert_match(/latest/, error.message)
    end
  end

  # ---- docker login へのパスワード受け渡し（標準入力） ----

  Status = Struct.new(:ok) do
    def success? = ok
  end

  def with_push_env(vars)
    saved = vars.keys.to_h { |k| [k, ENV[k]] }
    vars.each { |k, v| ENV[k] = v }
    yield
  ensure
    saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end

  def test_push_dockerhub_passes_password_via_stdin
    logins = []
    commands = []
    capture = ->(*args, **opts) { logins << [args.flatten, opts]; ["Login Succeeded", Status.new(true)] }
    with_push_env("PUSH_DOCKERHUB" => "1", "DOCKER_USERNAME" => "user1", "DOCKER_PASSWORD" => "s3cr3t-pass") do
      Open3.stub(:capture2e, capture) do
        DockerBuilder.stub(:system, ->(cmd) { commands << cmd; true }) do
          DockerBuilder.push("futuremine/redmica:4.1.5")
        end
      end
    end

    assert_equal [[%w[docker login -u user1 --password-stdin], { stdin_data: "s3cr3t-pass" }]], logins
    assert_equal ["docker push futuremine/redmica:4.1.5"], commands
  end

  def test_push_dockerhub_login_failure_does_not_leak_password
    capture = ->(*_args, **_opts) { ["unauthorized: incorrect username or password", Status.new(false)] }
    with_push_env("PUSH_DOCKERHUB" => "1", "DOCKER_USERNAME" => "user1", "DOCKER_PASSWORD" => "s3cr3t-pass") do
      Open3.stub(:capture2e, capture) do
        DockerBuilder.stub(:system, false) do
          error = assert_raises(RuntimeError) { DockerBuilder.push("futuremine/redmica:4.1.5") }
          assert_match(/docker login/, error.message)
          refute_match(/s3cr3t-pass/, error.message)
        end
      end
    end
  end

  def test_push_ghcr_passes_token_via_stdin
    logins = []
    commands = []
    capture = ->(*args, **opts) { logins << [args.flatten, opts]; ["Login Succeeded", Status.new(true)] }
    with_push_env("PUSH_GHCR" => "1", "GITHUB_USER" => "ghuser", "GITHUB_TOKEN" => "ghp-secret") do
      ENV.delete("PUSH_DOCKERHUB")
      Open3.stub(:capture2e, capture) do
        DockerBuilder.stub(:system, ->(cmd) { commands << cmd; true }) do
          DockerBuilder.push("futuremine/redmica:4.1.5")
        end
      end
    end

    assert_equal [[%w[docker login ghcr.io -u ghuser --password-stdin], { stdin_data: "ghp-secret" }]], logins
    assert(commands.none? { |c| c.include?("ghp-secret") })
  end

  # ---- [DIB-REQ-F19] 通知に使う戻り値 ----

  def test_test_returns_result_with_resolved_tests
    result = nil
    capture_io do
      DockerBuilder.stub(:run_capture, ->(_cmd) { [PASS_OUTPUT, true] }) do
        DockerBuilder.stub(:system, rmi_only_system([])) do
          result = DockerBuilder.test("futuremine/redmine:7.0.3-test", allowed_failures: ["ThemesTest#test_application_css"])
        end
      end
    end

    assert_instance_of TestResult::Result, result
    assert_equal true, result.passed
    assert_equal ["ThemesTest#test_application_css"], result.resolved
  end

  def test_push_returns_pushed_targets_for_dockerhub_and_ghcr
    capture = ->(*_args, **_opts) { ["Login Succeeded", Status.new(true)] }
    pushed = nil
    with_push_env("PUSH_DOCKERHUB" => "1", "DOCKER_USERNAME" => "user1", "DOCKER_PASSWORD" => "pass",
                  "PUSH_GHCR" => "1", "GITHUB_USER" => "ghuser", "GITHUB_TOKEN" => "token") do
      Open3.stub(:capture2e, capture) do
        DockerBuilder.stub(:system, true) do
          capture_io { pushed = DockerBuilder.push("futuremine/redmica:4.1.5") }
        end
      end
    end

    assert_equal [{ registry: "Docker Hub", image: "futuremine/redmica:4.1.5" },
                  { registry: "GHCR", image: "ghcr.io/ghuser/redmica:4.1.5" }], pushed
  end
end
