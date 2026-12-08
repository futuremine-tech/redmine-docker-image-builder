# frozen_string_literal: true

require "minitest/autorun"
require_relative "../scripts/lib/builder"
require_relative "../scripts/lib/version_detector"
require_relative "../scripts/lib/test_result"
require_relative "../scripts/lib/discord_notifier"
require_relative "../scripts/lib/x_poster"

class TestBuilder < Minitest::Test
  def setup
    @original_docker_namespace = ENV["DOCKER_NAMESPACE"]
    @original_push_dockerhub = ENV["PUSH_DOCKERHUB"]
    ENV["DOCKER_NAMESPACE"] = "futuremine"
    ENV.delete("PUSH_DOCKERHUB")
  end

  def teardown
    if @original_docker_namespace.nil?
      ENV.delete("DOCKER_NAMESPACE")
    else
      ENV["DOCKER_NAMESPACE"] = @original_docker_namespace
    end
    if @original_push_dockerhub.nil?
      ENV.delete("PUSH_DOCKERHUB")
    else
      ENV["PUSH_DOCKERHUB"] = @original_push_dockerhub
    end
  end

  # Fetcher/VersionParser/DockerBuilder/FileUtils をまとめてstubし、
  # 各メソッドへの呼び出し引数を calls ハッシュに記録して返す。
  # clone/versions を渡さない場合は「呼ばれてはいけない」stubになる（redmineモード検証用）。
  # pushed（Docker Hub上のpush済みバージョン = 外部I/O）を渡さない場合も「呼ばれてはいけない」stubになる。
  # calls[:order] には push 系の呼び出し順を、calls[:build_order] には codename 取得・ビルドの呼び出し順を記録する。
  # [DIB-REQ-F12] [DIB-REQ-F13] build_test・build_production のキーワード引数（採用バージョン類）は
  # calls[:build_test_args]・calls[:build_production_args] に、base_codename の引数は calls[:base_codename] に記録する。
  # [DIB-REQ-F14] DockerBuilder.test に渡された許容リストは calls[:allowed_failures] に記録する。
  # [DIB-REQ-F19] DiscordNotifier.notify に渡された Event は calls[:notify] に記録する（外部I/Oのため常にstub）。
  # [DIB-REQ-F20] XPoster.post に渡されたキーワード引数は calls[:x_post] に記録する（外部I/Oのため常にstub。戻り値は x_result）。
  # calls[:announce_order] には XPoster.post・DiscordNotifier.notify の呼び出し順を記録する。
  # DockerBuilder.test・push の戻り値は test_result・pushed_to で指定する。
  # fail_on に段階のシンボル（FAILABLE_STAGES）を渡すと、そのstubが StubFailure を送出する。
  class StubFailure < StandardError; end
  FAILABLE_STAGES = %i[clone versions base_codename build_test test build_production pushed_versions push push_latest].freeze
  PASSED_RESULT = TestResult::Result.new(passed: true, failed: [], allowed: [], unexpected: [], resolved: [])
  X_SKIPPED = XPoster::Result.new(status: :skipped, url: nil)

  def with_stubbed_dependencies(clone: nil, versions: nil, pushed: nil, codename: "trixie", allowlist: ["ThemesTest#test_application_css"],
                                test_result: PASSED_RESULT, pushed_to: [], fail_on: nil, x_result: X_SKIPPED)
    raise ArgumentError, "fail_on が不正: #{fail_on.inspect}" unless fail_on.nil? || FAILABLE_STAGES.include?(fail_on)

    calls = { build_test: [], test: [], build_production: [], push: [], rm_rf: [], pushed_versions: [], push_latest: [], order: [],
              build_test_args: [], build_production_args: [], base_codename: [], allowed_failures: [], build_order: [],
              load_allowlist: [], notify: [], x_post: [], announce_order: [] }
    @last_calls = calls # 例外で中断したケースでも、中断までの呼び出しを検証できるようにする
    fail_at = ->(stage) { raise StubFailure, "stub failure: #{stage}" if fail_on == stage }

    clone_stub    = clone    || ->(tag) { raise "Fetcher.clone は呼ばれてはいけない: #{tag}" }
    versions_stub = versions || ->(dir) { raise "VersionParser.parse は呼ばれてはいけない: #{dir}" }
    clone_wrapped    = ->(tag) { fail_at.(:clone); clone_stub.(tag) }
    versions_wrapped = ->(dir) { fail_at.(:versions); versions_stub.(dir) }
    pushed_stub = lambda do |namespace, product|
      fail_at.(:pushed_versions)
      raise "VersionDetector.pushed_versions は呼ばれてはいけない: #{namespace}/#{product}" unless pushed

      calls[:pushed_versions] << [namespace, product]
      calls[:order] << :pushed_versions
      pushed
    end

    Fetcher.stub(:clone, clone_wrapped) do
      VersionParser.stub(:parse, versions_wrapped) do
        DockerBuilder.stub(:build_test, ->(product, context_dir, redmine_version, test_tag, install_pandoc, apply_mercurial_patch, **build_args) {
          fail_at.(:build_test)
          calls[:build_test] << [product, context_dir, redmine_version, test_tag, install_pandoc, apply_mercurial_patch]
          calls[:build_test_args] << build_args
          calls[:build_order] << :build_test
        }) do
          DockerBuilder.stub(:test, ->(test_tag, keep: false, allowed_failures: nil) {
            fail_at.(:test)
            calls[:test] << [test_tag, keep]
            calls[:allowed_failures] << allowed_failures
            test_result
          }) do
            DockerBuilder.stub(:build_production, ->(product, context_dir, redmine_version, image_tag, redmica_version, install_pandoc, apply_mercurial_patch, **build_args) {
              fail_at.(:build_production)
              calls[:build_production] << [product, context_dir, redmine_version, image_tag, redmica_version, install_pandoc, apply_mercurial_patch]
              calls[:build_production_args] << build_args
              calls[:build_order] << :build_production
            }) do
              DockerBuilder.stub(:push, ->(image_tag) { fail_at.(:push); calls[:push] << image_tag; calls[:order] << :push; pushed_to }) do
                DockerBuilder.stub(:push_latest, ->(image_tag) { fail_at.(:push_latest); calls[:push_latest] << image_tag; calls[:order] << :push_latest }) do
                  VersionDetector.stub(:pushed_versions, pushed_stub) do
                    FileUtils.stub(:rm_rf, ->(path) { calls[:rm_rf] << path }) do
                      DockerBuilder.stub(:base_codename, ->(redmine_version) { fail_at.(:base_codename); calls[:base_codename] << redmine_version; calls[:build_order] << :base_codename; codename }) do
                        TestResult.stub(:load_allowlist, ->(*args) { calls[:load_allowlist] << args; allowlist }) do
                          DiscordNotifier.stub(:notify, ->(event, **) { calls[:notify] << event; calls[:announce_order] << :notify }) do
                            XPoster.stub(:post, ->(**kwargs) { calls[:x_post] << kwargs; calls[:announce_order] << :x_post; x_result }) do
                              yield
                            end
                          end
                        end
                      end
                    end
                  end
                end
              end
            end
          end
        end
      end
    end

    calls
  end

  def test_run_redmica_default_flow
    calls = with_stubbed_dependencies(
      clone: ->(tag) { "/tmp/redmica_#{tag}" },
      versions: ->(_dir) { { redmica: "4.1.1", redmine: "6.1.2" } }
    ) { Builder.run(product: "redmica", tag: "v4.1.1") }

    assert_equal ["redmica", "/tmp/redmica_v4.1.1", "6.1.2", "futuremine/redmica:4.1.1-test", true, false], calls[:build_test].first
    assert_equal ["futuremine/redmica:4.1.1-test", nil], calls[:test].first
    assert_equal ["redmica", "/tmp/redmica_v4.1.1", "6.1.2", "futuremine/redmica:4.1.1", "4.1.1", true, false], calls[:build_production].first
    assert_equal ["futuremine/redmica:4.1.1"], calls[:push]
    assert_equal ["/tmp/redmica_v4.1.1"], calls[:rm_rf]
  end

  def test_run_redmine_default_flow
    root = File.expand_path("..", __dir__)

    calls = with_stubbed_dependencies { Builder.run(product: "redmine", tag: "6.1.2") }

    assert_equal ["redmine", root, "6.1.2", "futuremine/redmine:6.1.2-test", false, false], calls[:build_test].first
    assert_equal ["futuremine/redmine:6.1.2-test", nil], calls[:test].first
    assert_equal ["redmine", root, "6.1.2", "futuremine/redmine:6.1.2", nil, false, false], calls[:build_production].first
    assert_equal ["futuremine/redmine:6.1.2"], calls[:push]
    assert_empty calls[:rm_rf]
  end

  def test_run_redmine_above_pandoc_threshold_installs_pandoc
    calls = with_stubbed_dependencies { Builder.run(product: "redmine", tag: "7.0.0") }

    assert_equal true, calls[:build_test].first[4]
    assert_equal true, calls[:build_production].first[5]
  end

  def test_run_skiptest_skips_test_build
    calls = with_stubbed_dependencies(
      clone: ->(tag) { "/tmp/redmica_#{tag}" },
      versions: ->(_dir) { { redmica: "4.1.1", redmine: "6.1.2" } }
    ) { Builder.run(product: "redmica", tag: "v4.1.1", skiptest: true) }

    assert_empty calls[:build_test]
    assert_empty calls[:test]
    assert_equal 1, calls[:build_production].size
    assert_equal 1, calls[:push].size
  end

  def test_run_testonly_skips_production
    calls = with_stubbed_dependencies(
      clone: ->(tag) { "/tmp/redmica_#{tag}" },
      versions: ->(_dir) { { redmica: "4.1.1", redmine: "6.1.2" } }
    ) { Builder.run(product: "redmica", tag: "v4.1.1", testonly: true) }

    assert_equal 1, calls[:build_test].size
    assert_equal [["futuremine/redmica:4.1.1-test", true]], calls[:test]
    assert_empty calls[:build_production]
    assert_empty calls[:push]
  end

  def test_run_unknown_product_raises
    assert_raises(KeyError) do
      with_stubbed_dependencies { Builder.run(product: "unknown", tag: "1.0.0") }
    end
  end

  def test_run_raises_without_docker_namespace
    ENV.delete("DOCKER_NAMESPACE")

    error = assert_raises(RuntimeError) do
      with_stubbed_dependencies { Builder.run(product: "redmine", tag: "6.1.2") }
    end
    assert_match(/DOCKER_NAMESPACE/, error.message)
  end

  def test_run_raises_without_docker_namespace_before_clone
    ENV.delete("DOCKER_NAMESPACE")

    error = assert_raises(RuntimeError) do
      with_stubbed_dependencies { Builder.run(product: "redmica", tag: "v4.1.1") }
    end
    refute_match(/Fetcher\.clone/, error.message)
  end

  def test_run_raises_when_docker_namespace_is_empty
    ENV["DOCKER_NAMESPACE"] = ""

    assert_raises(RuntimeError) do
      with_stubbed_dependencies { Builder.run(product: "redmine", tag: "6.1.2") }
    end
  end

  def test_pandoc_required_redmica_below_threshold
    refute Builder.send(:pandoc_required?, "redmica", "6.1.2", "4.0.9")
  end

  def test_pandoc_required_redmica_at_threshold
    assert Builder.send(:pandoc_required?, "redmica", "6.1.2", "4.1.0")
  end

  def test_pandoc_required_redmica_above_threshold
    assert Builder.send(:pandoc_required?, "redmica", "6.1.2", "4.1.1")
  end

  def test_pandoc_required_redmine_below_threshold
    refute Builder.send(:pandoc_required?, "redmine", "6.9.9", nil)
  end

  def test_pandoc_required_redmine_at_threshold
    assert Builder.send(:pandoc_required?, "redmine", "7.0.0", nil)
  end

  def test_pandoc_required_redmine_above_threshold
    assert Builder.send(:pandoc_required?, "redmine", "7.0.1", nil)
  end

  def test_run_redmine_below_mercurial_patch_threshold_applies_patch
    calls = with_stubbed_dependencies { Builder.run(product: "redmine", tag: "5.1.12") }

    assert_equal true, calls[:build_test].first[5]
    assert_equal true, calls[:build_production].first[6]
  end

  def test_run_redmica_below_mercurial_patch_threshold_applies_patch
    calls = with_stubbed_dependencies(
      clone: ->(tag) { "/tmp/redmica_#{tag}" },
      versions: ->(_dir) { { redmica: "3.2.6", redmine: "5.1.12" } }
    ) { Builder.run(product: "redmica", tag: "v3.2.6") }

    assert_equal true, calls[:build_test].first[5]
    assert_equal true, calls[:build_production].first[6]
  end

  def test_mercurial_patch_required_below_threshold
    assert Builder.send(:mercurial_patch_required?, "6.0.10")
  end

  def test_mercurial_patch_required_at_threshold
    refute Builder.send(:mercurial_patch_required?, "6.1.0")
  end

  def test_mercurial_patch_required_above_threshold
    refute Builder.send(:mercurial_patch_required?, "6.1.2")
  end

  # ---- [DIB-REQ-F08] latestタグの付け替え ----

  def redmica_sources
    { clone: ->(tag) { "/tmp/redmica_#{tag}" }, versions: ->(_dir) { { redmica: "4.1.5", redmine: "6.1.6" } } }
  end

  def test_run_pushes_latest_when_version_is_newest
    ENV["PUSH_DOCKERHUB"] = "1"
    calls = with_stubbed_dependencies(**redmica_sources, pushed: %w[3.2.6 4.1.4]) do
      Builder.run(product: "redmica", tag: "v4.1.5")
    end

    assert_equal [%w[futuremine redmica]], calls[:pushed_versions]
    assert_equal ["futuremine/redmica:4.1.5"], calls[:push_latest]
    assert_equal %i[pushed_versions push push_latest], calls[:order]
  end

  def test_run_pushes_latest_when_nothing_pushed_yet
    ENV["PUSH_DOCKERHUB"] = "1"
    calls = with_stubbed_dependencies(pushed: []) { Builder.run(product: "redmine", tag: "6.1.6") }

    assert_equal ["futuremine/redmine:6.1.6"], calls[:push_latest]
  end

  def test_run_pushes_latest_when_rebuilding_current_newest
    ENV["PUSH_DOCKERHUB"] = "1"
    calls = with_stubbed_dependencies(pushed: %w[6.1.6 6.0.12]) { Builder.run(product: "redmine", tag: "6.1.6") }

    assert_equal ["futuremine/redmine:6.1.6"], calls[:push_latest]
  end

  def test_run_pushes_latest_using_version_order
    ENV["PUSH_DOCKERHUB"] = "1"
    calls = with_stubbed_dependencies(pushed: %w[7.0.9]) { Builder.run(product: "redmine", tag: "7.0.10") }

    assert_equal ["futuremine/redmine:7.0.10"], calls[:push_latest]
  end

  def test_run_does_not_push_latest_for_older_series
    ENV["PUSH_DOCKERHUB"] = "1"
    calls = with_stubbed_dependencies(pushed: %w[7.0.3 6.1.5]) { Builder.run(product: "redmine", tag: "6.1.6") }

    assert_equal [%w[futuremine redmine]], calls[:pushed_versions]
    assert_equal ["futuremine/redmine:6.1.6"], calls[:push]
    assert_empty calls[:push_latest]
  end

  def test_run_skips_latest_check_without_push_dockerhub
    calls = with_stubbed_dependencies { Builder.run(product: "redmine", tag: "6.1.6") }

    assert_empty calls[:pushed_versions]
    assert_empty calls[:push_latest]
  end

  def test_run_skips_latest_check_when_testonly
    ENV["PUSH_DOCKERHUB"] = "1"
    calls = with_stubbed_dependencies(**redmica_sources) { Builder.run(product: "redmica", tag: "v4.1.5", testonly: true) }

    assert_empty calls[:pushed_versions]
    assert_empty calls[:push_latest]
  end

  # ---- [DIB-REQ-F11] --tag・DOCKER_NAMESPACE の書式検証 ----

  def test_run_rejects_redmica_tag_without_v_before_clone
    error = assert_raises(RuntimeError) do
      with_stubbed_dependencies { Builder.run(product: "redmica", tag: "4.1.5") }
    end
    assert_match(/--tag/, error.message)
    refute_match(/Fetcher\.clone/, error.message)
  end

  def test_run_rejects_tag_with_shell_metacharacters
    calls = nil
    error = assert_raises(RuntimeError) do
      calls = with_stubbed_dependencies { Builder.run(product: "redmine", tag: "6.1.6;id") }
    end
    assert_match(/--tag/, error.message)
    assert_nil calls
  end

  def test_run_rejects_redmine_tag_with_variant_suffix
    error = assert_raises(RuntimeError) do
      with_stubbed_dependencies { Builder.run(product: "redmine", tag: "6.1.6-bookworm") }
    end
    assert_match(/--tag/, error.message)
  end

  def test_run_rejects_invalid_docker_namespace
    ENV["DOCKER_NAMESPACE"] = "Futuremine/x"

    error = assert_raises(RuntimeError) do
      with_stubbed_dependencies { Builder.run(product: "redmine", tag: "6.1.6") }
    end
    assert_match(/DOCKER_NAMESPACE/, error.message)
  end

  # ---- [DIB-REQ-F12] Redmine系列ごとの採用Rubyバージョン ----

  def test_ruby_version_for_maps_each_series_regardless_of_patch
    assert_equal "3.3.14", Builder.ruby_version_for("6.0.5")
    assert_equal "3.3.14", Builder.ruby_version_for("6.0.12")
    assert_equal "3.4.13", Builder.ruby_version_for("6.1.3")
    assert_equal "4.0.10", Builder.ruby_version_for("7.0.0")
    assert_equal "4.0.10", Builder.ruby_version_for("7.0.10")
  end

  def test_ruby_version_for_returns_nil_for_series_registered_without_replacement
    assert_nil Builder.ruby_version_for("5.1.0")
    assert_nil Builder.ruby_version_for("5.1.12")
    assert Builder::RUBY_VERSIONS.key?("5.1")
  end

  def test_ruby_version_for_raises_for_series_missing_from_table
    %w[5.0.10 7.1.0 7.2.3].each do |version|
      series = version.split(".").first(2).join(".")
      error = assert_raises(RuntimeError) { Builder.ruby_version_for(version) }
      assert_includes error.message, "Redmine #{series} 系列"
      assert_includes error.message, "RUBY_VERSIONS"
    end
  end

  def test_run_redmine_passes_same_build_args_to_test_and_production_builds
    calls = with_stubbed_dependencies(codename: "trixie") { Builder.run(product: "redmine", tag: "7.0.3") }

    expected = { safe_ruby_version: "4.0.10", debian_codename: "trixie", nokogiri_version: Builder::NOKOGIRI_VERSION }
    assert_equal [expected], calls[:build_test_args]
    assert_equal [expected], calls[:build_production_args]
    assert_equal ["7.0.3"], calls[:base_codename]
    assert_equal "1.19.7", Builder::NOKOGIRI_VERSION
  end

  def test_run_redmica_uses_embedded_redmine_series_and_base_codename
    calls = with_stubbed_dependencies(
      clone: ->(tag) { "/tmp/redmica_#{tag}" },
      versions: ->(_dir) { { redmica: "3.2.0", redmine: "6.0.5" } },
      codename: "bookworm"
    ) { Builder.run(product: "redmica", tag: "v3.2.0") }

    expected = { safe_ruby_version: "3.3.14", debian_codename: "bookworm", nokogiri_version: Builder::NOKOGIRI_VERSION }
    assert_equal ["6.0.5"], calls[:base_codename]
    assert_equal [expected], calls[:build_test_args]
    assert_equal [expected], calls[:build_production_args]
  end

  def test_run_skiptest_passes_build_args_to_production_build
    calls = with_stubbed_dependencies { Builder.run(product: "redmine", tag: "6.1.3", skiptest: true) }

    assert_empty calls[:build_test_args]
    assert_equal [{ safe_ruby_version: "3.4.13", debian_codename: "trixie", nokogiri_version: Builder::NOKOGIRI_VERSION }],
                 calls[:build_production_args]
  end

  def test_run_testonly_passes_build_args_to_test_build
    calls = with_stubbed_dependencies { Builder.run(product: "redmine", tag: "6.1.3", testonly: true) }

    assert_equal [{ safe_ruby_version: "3.4.13", debian_codename: "trixie", nokogiri_version: Builder::NOKOGIRI_VERSION }],
                 calls[:build_test_args]
    assert_empty calls[:build_production_args]
  end

  def test_run_looks_up_codename_before_building
    calls = with_stubbed_dependencies { Builder.run(product: "redmine", tag: "7.0.3") }

    assert_equal %i[base_codename build_test build_production], calls[:build_order]
  end

  def test_run_redmine_aborts_unknown_series_before_any_docker_command
    error = assert_raises(RuntimeError) do
      with_stubbed_dependencies { Builder.run(product: "redmine", tag: "7.1.0") }
    end
    assert_includes error.message, "Redmine 7.1 系列"
    assert_includes error.message, "RUBY_VERSIONS"
    assert_empty @last_calls[:base_codename]
    assert_empty @last_calls[:build_test]
    assert_empty @last_calls[:build_production]
    assert_empty @last_calls[:push]
  end

  def test_run_redmica_aborts_unknown_series_and_cleans_up_clone
    removed = []
    error = assert_raises(RuntimeError) do
      FileUtils.stub(:rm_rf, ->(path) { removed << path }) do
        Fetcher.stub(:clone, ->(tag) { "/tmp/redmica_#{tag}" }) do
          VersionParser.stub(:parse, ->(_dir) { { redmica: "4.3.0", redmine: "7.1.0" } }) do
            DockerBuilder.stub(:base_codename, ->(_v) { raise "base_codename は呼ばれてはいけない" }) do
              DockerBuilder.stub(:build_test, ->(*_a, **_k) { raise "build_test は呼ばれてはいけない" }) do
                Builder.run(product: "redmica", tag: "v4.3.0")
              end
            end
          end
        end
      end
    end
    assert_includes error.message, "RUBY_VERSIONS"
    assert_equal ["/tmp/redmica_v4.3.0"], removed
  end

  # ---- [DIB-REQ-F14] 許容リストの受け渡し ----

  def test_run_redmine_skips_ruby_replacement_with_warning_for_registered_series
    calls = nil
    out, = capture_io do
      calls = with_stubbed_dependencies { Builder.run(product: "redmine", tag: "5.1.12") }
    end

    expected = { safe_ruby_version: nil, debian_codename: nil, nokogiri_version: Builder::NOKOGIRI_VERSION }
    assert_empty calls[:base_codename]
    assert_equal [expected], calls[:build_test_args]
    assert_equal [expected], calls[:build_production_args]
    assert_match(/警告.*Redmine 5\.1 系列.*Ruby を差し替えません/, out)
  end

  def test_run_redmica_skips_ruby_replacement_for_registered_series
    calls = nil
    out, = capture_io do
      calls = with_stubbed_dependencies(
        clone: ->(tag) { "/tmp/redmica_#{tag}" },
        versions: ->(_dir) { { redmica: "3.1.10", redmine: "5.1.12" } }
      ) { Builder.run(product: "redmica", tag: "v3.1.10", testonly: true) }
    end

    assert_empty calls[:base_codename]
    assert_equal [{ safe_ruby_version: nil, debian_codename: nil, nokogiri_version: Builder::NOKOGIRI_VERSION }],
                 calls[:build_test_args]
    assert_match(/警告.*Redmine 5\.1 系列/, out)
  end

  def test_run_does_not_warn_for_series_with_safe_ruby
    out, = capture_io do
      with_stubbed_dependencies { Builder.run(product: "redmine", tag: "7.0.3") }
    end
    refute_match(/Ruby を差し替えません/, out)
  end

  def test_run_passes_allowlist_to_test
    allowlist = ["ThemesTest#test_application_css", "LayoutTest#test_wiki_formatter_header_tags"]
    calls = with_stubbed_dependencies(allowlist: allowlist) { Builder.run(product: "redmine", tag: "7.0.3") }

    assert_equal [allowlist], calls[:allowed_failures]
    assert_equal [["7.0.3"]], calls[:load_allowlist]
  end

  def test_run_redmica_loads_allowlist_for_embedded_redmine_version
    calls = with_stubbed_dependencies(
      clone: ->(tag) { "/tmp/redmica_#{tag}" },
      versions: ->(_dir) { { redmica: "4.1.4", redmine: "6.1.3" } }
    ) { Builder.run(product: "redmica", tag: "v4.1.4", testonly: true) }

    assert_equal [["6.1.3"]], calls[:load_allowlist]
  end

  # ---- [DIB-REQ-F19] ビルド結果のDiscord通知 ----

  REDMICA_415 = { clone: ->(tag) { "/tmp/redmica_#{tag}" }, versions: ->(_dir) { { redmica: "4.1.5", redmine: "6.1.3" } } }.freeze
  DOCKERHUB_415 = [{ registry: "Docker Hub", image: "futuremine/redmica:4.1.5" }].freeze

  def test_run_notifies_success_once_with_push_details
    ENV["PUSH_DOCKERHUB"] = "1"
    result = TestResult::Result.new(passed: true, failed: [], allowed: [], unexpected: [], resolved: ["ThemesTest#test_application_css"])
    calls = with_stubbed_dependencies(**REDMICA_415, pushed: ["4.1.4"], test_result: result, pushed_to: DOCKERHUB_415) do
      Builder.run(product: "redmica", tag: "v4.1.5")
    end

    assert_equal 1, calls[:notify].size
    event = calls[:notify].first
    assert_instance_of DiscordNotifier::Event, event
    assert_equal :success, event.status
    assert_equal "redmica", event.product
    assert_equal "4.1.5", event.version
    assert_nil event.phase
    assert_equal false, event.testonly
    assert_equal DOCKERHUB_415, event.pushed
    assert_equal true, event.latest_updated
    assert_equal ["ThemesTest#test_application_css"], event.resolved
  end

  def test_run_notifies_latest_not_updated_for_older_version
    ENV["PUSH_DOCKERHUB"] = "1"
    calls = with_stubbed_dependencies(**REDMICA_415, pushed: ["4.2.0"], pushed_to: DOCKERHUB_415) do
      Builder.run(product: "redmica", tag: "v4.1.5")
    end

    assert_equal 1, calls[:notify].size
    assert_equal false, calls[:notify].first.latest_updated
  end

  def test_run_notifies_success_for_testonly_without_push
    calls = with_stubbed_dependencies(**REDMICA_415) { Builder.run(product: "redmica", tag: "v4.1.5", testonly: true) }

    event = calls[:notify].first
    assert_equal 1, calls[:notify].size
    assert_equal :success, event.status
    assert_equal true, event.testonly
    assert_equal [], event.pushed
    assert_equal false, event.latest_updated
    assert_equal [], event.resolved
  end

  def test_run_notifies_resolved_nil_when_skiptest
    calls = with_stubbed_dependencies { Builder.run(product: "redmine", tag: "7.0.3", skiptest: true) }

    assert_equal 1, calls[:notify].size
    assert_equal :success, calls[:notify].first.status
    assert_nil calls[:notify].first.resolved
  end

  def test_run_notifies_failure_with_phase_for_each_stage
    ENV["PUSH_DOCKERHUB"] = "1"
    expected_phases = {
      clone: "clone・バージョン取得", versions: "clone・バージョン取得", base_codename: "ビルド設定の決定",
      build_test: "テスト用イメージのビルド", test: "テスト", build_production: "本番用イメージのビルド",
      pushed_versions: "push", push: "push", push_latest: "latestのpush"
    }
    assert_equal FAILABLE_STAGES.sort, expected_phases.keys.sort

    expected_phases.each do |stage, phase|
      error = assert_raises(StubFailure, stage.to_s) do
        with_stubbed_dependencies(**REDMICA_415, pushed: [], pushed_to: DOCKERHUB_415, fail_on: stage) do
          Builder.run(product: "redmica", tag: "v4.1.5")
        end
      end
      assert_equal "stub failure: #{stage}", error.message

      notified = @last_calls[:notify]
      assert_equal 1, notified.size, "#{stage}: 通知は1回"
      assert_equal :failure, notified.first.status, stage.to_s
      assert_equal phase, notified.first.phase, stage.to_s
      assert_equal "redmica", notified.first.product, stage.to_s
      expected_version = %i[clone versions].include?(stage) ? "v4.1.5" : "4.1.5"
      assert_equal expected_version, notified.first.version, stage.to_s
    end
  end

  def test_run_failure_still_cleans_up_clone_dir
    assert_raises(StubFailure) do
      with_stubbed_dependencies(**REDMICA_415, fail_on: :build_test) { Builder.run(product: "redmica", tag: "v4.1.5") }
    end
    assert_equal ["/tmp/redmica_v4.1.5"], @last_calls[:rm_rf]
  end

  def test_run_notifies_failure_for_series_missing_from_ruby_table
    error = assert_raises(RuntimeError) do
      with_stubbed_dependencies { Builder.run(product: "redmine", tag: "4.2.11") }
    end
    assert_match(/RUBY_VERSIONS/, error.message)

    notified = @last_calls[:notify]
    assert_equal 1, notified.size
    assert_equal :failure, notified.first.status
    assert_equal "ビルド設定の決定", notified.first.phase
    assert_equal "4.2.11", notified.first.version
  end

  def test_run_does_not_notify_on_pre_build_validation_errors
    [
      -> { ENV.delete("DOCKER_NAMESPACE"); Builder.run(product: "redmine", tag: "7.0.3") },
      -> { ENV["DOCKER_NAMESPACE"] = "Bad Namespace"; Builder.run(product: "redmine", tag: "7.0.3") },
      -> { Builder.run(product: "redmica", tag: "4.1.5") },
      -> { Builder.run(product: "redmine", tag: "7.0.3;id") },
    ].each_with_index do |action, i|
      ENV["DOCKER_NAMESPACE"] = "futuremine"
      assert_raises(RuntimeError, "case #{i}") { with_stubbed_dependencies(**REDMICA_415) { action.call } }
      assert_empty @last_calls[:notify], "case #{i}: 開始前の検証エラーは通知しない"
    end
  end

  # ---- [DIB-REQ-F20] ビルド・push成功時のXへの公開投稿 ----

  def test_run_posts_to_x_once_before_discord_and_passes_result
    ENV["PUSH_DOCKERHUB"] = "1"
    x_result = XPoster::Result.new(status: :posted, url: "https://x.com/i/web/status/1")
    calls = with_stubbed_dependencies(**REDMICA_415, pushed: ["4.1.4"], pushed_to: DOCKERHUB_415, x_result: x_result) do
      Builder.run(product: "redmica", tag: "v4.1.5")
    end

    assert_equal [{ product: "redmica", version: "4.1.5", pushed: DOCKERHUB_415, latest_updated: true }], calls[:x_post]
    assert_equal %i[x_post notify], calls[:announce_order], "X投稿はDiscord通知より前"
    assert_same x_result, calls[:notify].first.x_post
  end

  def test_run_posts_to_x_for_redmine_with_image_version
    ENV["PUSH_DOCKERHUB"] = "1"
    pushed_to = [{ registry: "Docker Hub", image: "futuremine/redmine:6.1.3" }]
    calls = with_stubbed_dependencies(pushed: [], pushed_to: pushed_to) { Builder.run(product: "redmine", tag: "6.1.3") }

    assert_equal [{ product: "redmine", version: "6.1.3", pushed: pushed_to, latest_updated: true }], calls[:x_post]
    assert_same X_SKIPPED, calls[:notify].first.x_post
  end

  # 投稿するかどうか（push無しならスキップ）は XPoster が判定するため、testonly でも push 先（空）を渡して呼ぶ
  def test_run_calls_x_post_with_empty_pushed_for_testonly
    calls = with_stubbed_dependencies(**REDMICA_415) { Builder.run(product: "redmica", tag: "v4.1.5", testonly: true) }

    assert_equal [{ product: "redmica", version: "4.1.5", pushed: [], latest_updated: false }], calls[:x_post]
  end

  def test_run_passes_latest_updated_false_to_x_for_older_series
    ENV["PUSH_DOCKERHUB"] = "1"
    calls = with_stubbed_dependencies(**REDMICA_415, pushed: ["4.2.0"], pushed_to: DOCKERHUB_415) do
      Builder.run(product: "redmica", tag: "v4.1.5")
    end

    assert_empty calls[:push_latest]
    assert_equal [{ product: "redmica", version: "4.1.5", pushed: DOCKERHUB_415, latest_updated: false }], calls[:x_post]
  end

  def test_run_passes_latest_updated_false_to_x_without_push_dockerhub
    calls = with_stubbed_dependencies(**REDMICA_415) { Builder.run(product: "redmica", tag: "v4.1.5") }

    assert_empty calls[:pushed_versions]
    assert_equal [{ product: "redmica", version: "4.1.5", pushed: [], latest_updated: false }], calls[:x_post]
  end

  def test_run_does_not_post_to_x_on_failure
    ENV["PUSH_DOCKERHUB"] = "1"
    FAILABLE_STAGES.each do |stage|
      assert_raises(StubFailure, stage.to_s) do
        with_stubbed_dependencies(**REDMICA_415, pushed: [], pushed_to: DOCKERHUB_415, fail_on: stage) do
          Builder.run(product: "redmica", tag: "v4.1.5")
        end
      end
      assert_empty @last_calls[:x_post], "#{stage}: 失敗時はX投稿しない"
      assert_nil @last_calls[:notify].first.x_post, stage.to_s
    end
  end

  def test_run_does_not_post_to_x_on_pre_build_validation_errors
    [
      -> { ENV.delete("DOCKER_NAMESPACE"); Builder.run(product: "redmine", tag: "7.0.3") },
      -> { Builder.run(product: "redmica", tag: "4.1.5") },
    ].each_with_index do |action, i|
      ENV["DOCKER_NAMESPACE"] = "futuremine"
      assert_raises(RuntimeError, "case #{i}") { with_stubbed_dependencies(**REDMICA_415) { action.call } }
      assert_empty @last_calls[:x_post], "case #{i}: 開始前の検証エラーではX投稿しない"
    end
  end
end
