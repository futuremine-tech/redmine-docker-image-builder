# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../scripts/lib/test_result"

# [DIB-REQ-F14] 許容する既知のテスト失敗の判定・許容リストの読み込み
class TestTestResult < Minitest::Test
  THEMES = "ThemesTest#test_application_css"
  LAYOUT = "LayoutTest#test_wiki_formatter_header_tags"
  SANITIZE = "Redmine::WikiFormatting::CommonMark::SanitizationFilterTest#test_should_sanitize_html_strings"
  # `test "GET /news/:id.xml" do ... end` 形式のテストが生成するメソッド名（スラッシュ・コロン・ドットを含む）
  API_TEST = "Redmine::ApiTest::NewsTest#test_GET_/news/:id.xml"

  def failure_block(test_id, kind: "Failure", location: true)
    header = location ? "#{test_id} [test/some_test.rb:10]:" : "#{test_id}:"
    "#{kind}:\n#{header}\nExpected something.\n\n"
  end

  def summary(failures: 0, errors: 0)
    "6156 runs, 29080 assertions, #{failures} failures, #{errors} errors, 11 skips\n"
  end

  # ---- evaluate: 失敗テストの取り出し ----

  def test_evaluate_extracts_failure_and_error_ids_including_namespaced_class
    output = failure_block(THEMES) +
             failure_block(SANITIZE) +
             failure_block("IssuesControllerTest#test_x", kind: "Error", location: false) +
             summary(failures: 2, errors: 1)
    result = TestResult.evaluate(output, success: false, allowed_failures: [])

    assert_equal [THEMES, SANITIZE, "IssuesControllerTest#test_x"].sort, result.failed.sort
  end

  def test_evaluate_counts_duplicate_failure_once
    output = failure_block(THEMES) + failure_block(THEMES) + summary(failures: 1)
    result = TestResult.evaluate(output, success: false, allowed_failures: [THEMES])

    assert_equal [THEMES], result.failed
    assert result.passed
  end

  def test_evaluate_extracts_failure_id_containing_slash_and_colon
    output = failure_block(API_TEST) + summary(failures: 1)
    result = TestResult.evaluate(output, success: false, allowed_failures: [API_TEST])

    assert_equal [API_TEST], result.failed
    assert result.passed
  end

  def test_evaluate_extracts_failure_id_containing_slash_and_colon_without_location
    output = failure_block(API_TEST, location: false) + summary(failures: 1)
    result = TestResult.evaluate(output, success: false, allowed_failures: [API_TEST])

    assert_equal [API_TEST], result.failed
    assert result.passed
  end

  def test_evaluate_ignores_failure_word_not_followed_by_test_id
    output = "Failure:\nnot a test id line\n" + failure_block(THEMES) + summary(failures: 1)
    result = TestResult.evaluate(output, success: false, allowed_failures: [THEMES])

    assert_equal [THEMES], result.failed
  end

  # ---- evaluate: 判定 ----

  def test_evaluate_passes_when_all_failures_are_allowed_and_counts_match
    output = failure_block(THEMES) + failure_block(LAYOUT) + summary(failures: 2)
    result = TestResult.evaluate(output, success: false, allowed_failures: [THEMES, LAYOUT, SANITIZE])

    assert result.passed
    assert_equal [THEMES, LAYOUT].sort, result.allowed.sort
    assert_empty result.unexpected
    assert_equal [SANITIZE], result.resolved
  end

  def test_evaluate_fails_when_any_failure_is_not_allowed
    output = failure_block(THEMES) + failure_block(SANITIZE) + summary(failures: 2)
    result = TestResult.evaluate(output, success: false, allowed_failures: [THEMES])

    refute result.passed
    assert_equal [THEMES], result.allowed
    assert_equal [SANITIZE], result.unexpected
  end

  def test_evaluate_sums_failures_and_errors_across_summary_lines
    output = failure_block(THEMES) + summary(failures: 1) +
             failure_block(LAYOUT, kind: "Error") + summary(errors: 1)
    result = TestResult.evaluate(output, success: false, allowed_failures: [THEMES, LAYOUT])

    assert result.passed
  end

  def test_evaluate_fails_without_summary_line
    output = "rails aborted!\nActiveRecord::NoDatabaseError\n"
    result = TestResult.evaluate(output, success: false, allowed_failures: [THEMES])

    refute result.passed
  end

  def test_evaluate_fails_when_no_failure_can_be_extracted
    output = "something crashed\n" + summary(failures: 0)
    result = TestResult.evaluate(output, success: false, allowed_failures: [THEMES])

    refute result.passed
    assert_empty result.failed
  end

  def test_evaluate_fails_when_extracted_count_differs_from_summary
    output = failure_block(THEMES) + summary(failures: 2)
    result = TestResult.evaluate(output, success: false, allowed_failures: [THEMES])

    refute result.passed
  end

  def test_evaluate_passes_on_success_and_reports_all_allowed_as_resolved
    result = TestResult.evaluate(summary, success: true, allowed_failures: [THEMES, LAYOUT])

    assert result.passed
    assert_empty result.failed
    assert_equal [THEMES, LAYOUT], result.resolved
  end

  def test_evaluate_passes_on_success_with_empty_allowlist
    result = TestResult.evaluate(summary, success: true, allowed_failures: [])

    assert result.passed
    assert_empty result.resolved
  end

  # ---- load_allowlist ----

  def with_allowlist_file(content)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "known_test_failures.yml")
      File.write(path, content)
      yield path
    end
  end

  def entry(test_id, series: '["7.0"]', reason: '"r"')
    lines = ["  - test: \"#{test_id}\""]
    lines << "    series: #{series}" unless series.nil?
    lines << "    reason: #{reason}" unless reason.nil?
    lines.join("\n") + "\n"
  end

  def test_load_allowlist_returns_test_ids_for_target_series
    yaml = <<~YAML
      known_failures:
        - test: "#{THEMES}"
          series: ["6.0", "6.1", "7.0"]
          reason: "rails-dom-testing が Nokogiri の新しい CSS 文字列リテラルの扱いに追従していない"
        - test: "#{SANITIZE}"
          series: ["7.0"]
          reason: "名前空間つきクラス名も扱える"
    YAML
    with_allowlist_file(yaml) do |path|
      assert_equal [THEMES, SANITIZE], TestResult.load_allowlist("7.0.3", path)
    end
  end

  def test_load_allowlist_filters_by_series_of_redmine_version
    yaml = "known_failures:\n" + entry(THEMES, series: '["7.0"]') + entry(LAYOUT, series: '["6.0", "6.1"]')
    with_allowlist_file(yaml) do |path|
      assert_equal [THEMES], TestResult.load_allowlist("7.0.10", path)
      assert_equal [LAYOUT], TestResult.load_allowlist("6.1.3", path)
      assert_equal [LAYOUT], TestResult.load_allowlist("6.0.5", path)
      assert_equal [], TestResult.load_allowlist("5.1.12", path)
    end
  end

  def test_load_allowlist_accepts_empty_list
    with_allowlist_file("known_failures: []\n") do |path|
      assert_equal [], TestResult.load_allowlist("7.0.3", path)
    end
  end

  def test_load_allowlist_rejects_missing_reason
    with_allowlist_file("known_failures:\n" + entry(THEMES, reason: nil)) do |path|
      error = assert_raises(RuntimeError) { TestResult.load_allowlist("7.0.3", path) }
      assert_match(/reason/, error.message)
    end
  end

  def test_load_allowlist_rejects_missing_empty_or_invalid_series
    [nil, "[]", '"7.0"', '["7"]', '["7.0.3"]', "[7.0]", '["x.y"]'].each do |bad|
      with_allowlist_file("known_failures:\n" + entry(THEMES, series: bad)) do |path|
        error = assert_raises(RuntimeError, "series=#{bad.inspect}") { TestResult.load_allowlist("7.0.3", path) }
        assert_match(/series/, error.message)
      end
    end
  end

  def test_load_allowlist_validates_entries_of_other_series_too
    yaml = "known_failures:\n" + entry(THEMES, series: '["7.0"]') + entry(LAYOUT, series: '["6.1"]', reason: nil)
    with_allowlist_file(yaml) do |path|
      error = assert_raises(RuntimeError) { TestResult.load_allowlist("7.0.3", path) }
      assert_match(/reason/, error.message)
    end
  end

  def test_load_allowlist_rejects_invalid_test_id
    ["ThemesTest", "ThemesTest#", "#test_x", "ThemesTest#test x"].each do |bad|
      with_allowlist_file("known_failures:\n" + entry(bad)) do |path|
        error = assert_raises(RuntimeError) { TestResult.load_allowlist("7.0.3", path) }
        assert_match(/テストID/, error.message)
      end
    end
  end

  def test_load_allowlist_accepts_test_id_containing_slash_and_colon
    with_allowlist_file("known_failures:\n" + entry(API_TEST, series: '["6.0"]')) do |path|
      assert_equal [API_TEST], TestResult.load_allowlist("6.0.5", path)
    end
  end

  def test_load_allowlist_rejects_duplicates
    yaml = "known_failures:\n" + entry(THEMES, series: '["7.0"]') + entry(THEMES, series: '["6.1"]')
    with_allowlist_file(yaml) do |path|
      error = assert_raises(RuntimeError) { TestResult.load_allowlist("7.0.3", path) }
      assert_match(/重複/, error.message)
    end
  end

  def test_load_allowlist_rejects_non_list
    with_allowlist_file("known_failures: \"#{THEMES}\"\n") do |path|
      error = assert_raises(RuntimeError) { TestResult.load_allowlist("7.0.3", path) }
      assert_match(/known_failures/, error.message)
    end
  end

  def test_load_allowlist_raises_when_file_is_missing
    error = assert_raises(RuntimeError) { TestResult.load_allowlist("7.0.3", "/nonexistent/known_test_failures.yml") }
    assert_match(/許容リスト/, error.message)
  end

  def test_repository_allowlist_file_is_valid
    ids = TestResult.load_allowlist("7.0.3")

    assert_equal 6, ids.size
    assert_includes ids, THEMES
    assert_includes ids, LAYOUT
    refute_includes ids, SANITIZE # CommonMark のテストは許容せず、パッチで直す [DIB-REQ-F13]
    assert_equal ids, TestResult.load_allowlist("6.1.3")
    assert_empty TestResult.load_allowlist("5.1.12") # 5.1 は Sprockets で書き方が違い、失敗しない

    # 6.0系列の早期パッチ固有（本家側のテスト不備・flaky test。DIB #138）の11件は、series: ["6.0"]のみに
    # 限定しているため、7.0.3・6.1.3には含まれないが、6.0系列（例: 6.0.10）には追加で含まれる
    ids_60 = TestResult.load_allowlist("6.0.10")
    assert_equal 17, ids_60.size
    assert_equal (ids + [
      "IconsHelperTest#test_principal_icon_should_return_nil_for_non_group_classes",
      "RepositoryMercurialTest#test_fetch_changesets_from_scratch",
      "RepositoryMercurialTest#test_latest_changesets",
      "QueryTest#test_filter_updated_on_any_should_return_issues_with_updated_on_greater_than_created_on",
      "QueryTest#test_filter_updated_on_none_should_return_issues_with_updated_on_equal_with_created_on",
      "DocumentsControllerTest#test_index_with_long_description",
      "IssuesControllerTest#test_index_with_last_notes_column",
      "AttachmentsControllerTest#test_show_diff",
      "AttachmentsControllerTest#test_show_diff_latin_1",
      "AttachmentsControllerTest#test_show_diff_replace_cannot_convert_content",
      API_TEST,
    ]).sort, ids_60.sort
  end
end
