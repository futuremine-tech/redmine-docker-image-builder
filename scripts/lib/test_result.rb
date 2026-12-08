# frozen_string_literal: true

require "yaml"

# 許容する既知のテスト失敗の読み込みと、テスト結果の判定 [DIB-REQ-F14]
module TestResult
  DEFAULT_PATH = File.expand_path("../../config/known_test_failures.yml", __dir__)

  # テストID（Class#method。クラス名は :: で区切られた名前空間を含み得る）。
  # メソッド名部分は \w+ ではなく \S+ とする。`test "GET /news/:id.xml" do ... end` 形式のテストが
  # 生成するメソッド名にはスラッシュ・コロン・ドットが含まれるため（空白はアンダースコアに変換される）
  TEST_ID_PATTERN = /\A[A-Z]\w*(?:::[A-Z]\w*)*#\S+\z/
  # 「Failure:」「Error:」の次の行: "<テストID> [<ファイル>:<行>]:" または "<テストID>:"
  FAILURE_HEADER_PATTERN = /^(?:Failure|Error):\r?\n([A-Z]\w*(?:::[A-Z]\w*)*#\S+)(?: \[[^\]\n]*\])?:\r?$/
  SERIES_PATTERN = /\A\d+\.\d+\z/
  SUMMARY_PATTERN = /^\d+ runs, \d+ assertions, (\d+) failures, (\d+) errors, \d+ skips/

  # passed    : push判断を妨げないか
  # failed    : 出力から取り出した失敗テストID
  # allowed   : 失敗のうち許容リストにあるもの
  # unexpected: 失敗のうち許容リストに無いもの
  # resolved  : 許容リストにあるのに失敗しなかったもの
  Result = Struct.new(:passed, :failed, :allowed, :unexpected, :resolved, keyword_init: true)

  def self.load_allowlist(redmine_version, path = DEFAULT_PATH)
    raise "許容リストのファイルがありません: #{path}" unless File.file?(path)

    data = YAML.safe_load(File.read(path), permitted_classes: [], aliases: false)
    entries = data.is_a?(Hash) ? data["known_failures"] : nil
    raise "許容リストの書式が不正です（known_failures は配列で指定してください）: #{path}" unless entries.is_a?(Array)

    # 対象の系列かどうかに関わらず、全項目の書式を検証する
    series_of = {}
    ids = entries.map.with_index(1) do |entry, i|
      raise "許容リストの#{i}件目の書式が不正です（test・series・reason を持つ項目で指定してください）" unless entry.is_a?(Hash)

      id = entry["test"]
      reason = entry["reason"]
      unless id.is_a?(String) && id.match?(TEST_ID_PATTERN)
        raise "許容リストの#{i}件目のテストIDが不正です（Class#method の形式で指定してください）: #{id.inspect}"
      end
      raise "許容リストの#{i}件目（#{id}）に reason がありません" unless reason.is_a?(String) && !reason.strip.empty?

      series = entry["series"]
      unless series.is_a?(Array) && !series.empty? && series.all? { |v| v.is_a?(String) && v.match?(SERIES_PATTERN) }
        raise "許容リストの#{i}件目（#{id}）の series が不正です（[\"7.0\"] のように MAJOR.MINOR の配列で指定してください）: #{series.inspect}"
      end

      series_of[id] = series
      id
    end

    duplicates = ids.tally.select { |_, n| n > 1 }.keys
    raise "許容リストに重複したテストIDがあります: #{duplicates.join(', ')}" unless duplicates.empty?

    target_series = redmine_version.split(".").first(2).join(".")
    ids.select { |id| series_of[id].include?(target_series) }
  rescue Psych::Exception => e
    raise "許容リストのYAMLを解析できません: #{path}: #{e.message}"
  end

  def self.evaluate(output, success:, allowed_failures:)
    failed = output.scan(FAILURE_HEADER_PATTERN).flatten.uniq
    allowed = failed & allowed_failures
    unexpected = failed - allowed_failures
    resolved = allowed_failures - failed

    Result.new(passed: passed?(output, success, failed, unexpected),
               failed: failed, allowed: allowed, unexpected: unexpected, resolved: resolved)
  end

  # テストコマンドが異常終了した場合は、失敗をすべて取り出せていて、かつそのすべてが許容リスト内の
  # ときだけ合格にする。サマリー行が無い・取り出し件数がサマリーと合わない場合は安全側（不合格）に倒す
  def self.passed?(output, success, failed, unexpected)
    return true if success

    summaries = output.scan(SUMMARY_PATTERN)
    return false if summaries.empty? || failed.empty? || !unexpected.empty?

    summary_count = summaries.sum { |failures, errors| failures.to_i + errors.to_i }
    failed.size == summary_count
  end
  private_class_method :passed?
end
