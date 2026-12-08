# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

# ビルド結果のDiscord通知 [DIB-REQ-F19]（設計: develop/docs/14-DESIGN-discord-build-notification.md）
#
# Webhook URL はトークンを含む秘密値のため、標準出力・警告・例外メッセージのいずれにも含めない。
# 通知の失敗はビルドの成否に影響させないため、notify は例外を外へ出さない。
module DiscordNotifier
  # status        : :success / :failure
  # product       : "redmica" / "redmine"
  # version       : イメージのバージョン（確定前に失敗した場合は --tag の値）
  # phase         : 失敗した段階名（成功時は nil）
  # testonly      : --testonly 指定の有無
  # pushed        : DockerBuilder.push の戻り値（未実行・testonly時は空配列）
  # latest_updated: latest を push したか
  # resolved      : TestResult::Result#resolved（テストを実行しなかった場合は nil）
  # x_post        : XPoster.post の戻り値（status・url を持つ。失敗時・X投稿を呼ばなかった場合は nil）[DIB-REQ-F20]
  Event = Struct.new(:status, :product, :version, :phase, :testonly, :pushed, :latest_updated, :resolved, :x_post,
                     keyword_init: true)

  WEBHOOK_HOSTS = %w[discord.com discordapp.com ptb.discord.com canary.discord.com].freeze
  WEBHOOK_PATH_PREFIX = "/api/webhooks/"
  COLOR_SUCCESS = 0x2ECC71
  COLOR_FAILURE = 0xE74C3C
  TITLE_LIMIT = 256
  FIELD_VALUE_LIMIT = 1024
  JST_OFFSET = "+09:00"
  TIMEOUT_SECONDS = 10
  RESOLVED_FIELD = "許容リストのうち今回失敗しなかったテスト"
  RESOLVED_NOTE = "上流で解消した可能性があります。許容リストから外すか判断してください"

  def self.notify(event, env: ENV, now: Time.now)
    url = env["DISCORD_WEBHOOK_URL"].to_s
    if url.empty?
      puts "通知先（DISCORD_WEBHOOK_URL）が未設定のため、Discord通知をスキップします"
      return nil
    end
    unless valid_webhook_url?(url)
      warn "警告: DISCORD_WEBHOOK_URL が Discord の Webhook URL ではないため、Discord通知を送信しません"
      return nil
    end

    payload = build_payload(event, run_context(env), now)
    code = http_post(URI(url), JSON.generate(payload))
    warn "警告: Discord通知に失敗しました（HTTP #{code}）" unless (200..299).cover?(code)
    nil
  rescue StandardError => e
    # 例外メッセージには接続先（URL）が含まれうるため、クラス名だけを出す
    warn "警告: Discord通知に失敗しました（#{e.class}）"
    nil
  end

  def self.build_payload(event, context, now)
    success = event.status == :success
    fields = [["実行経路", context[:route]]]
    if success
      fields << ["push先", push_target_text(event)]
      fields << ["latest", "Docker Hubのlatestを更新"] if event.latest_updated
      x_post = x_post_text(event.x_post)
      fields << ["X投稿", x_post] if x_post
      resolved = Array(event.resolved)
      fields << [RESOLVED_FIELD, "#{resolved.join("\n")}\n#{RESOLVED_NOTE}"] unless resolved.empty?
    else
      fields << ["失敗したフェーズ", event.phase.to_s]
    end
    fields << ["実行ログ", context[:log_url]] if context[:log_url]
    fields << ["実行日時", now.getlocal(JST_OFFSET).strftime("%Y-%m-%d %H:%M:%S JST")]

    title = "#{success ? 'ビルド成功' : 'ビルド失敗'}: #{event.product} #{event.version}"
    {
      embeds: [{
        title: truncate(title, TITLE_LIMIT),
        color: success ? COLOR_SUCCESS : COLOR_FAILURE,
        fields: fields.map { |name, value| { name: name, value: truncate(value, FIELD_VALUE_LIMIT) } },
      }],
      allowed_mentions: { parse: [] },
    }
  end

  def self.run_context(env)
    return { route: "ローカル", log_url: nil } unless env["GITHUB_ACTIONS"] == "true"

    route = env["GITHUB_EVENT_NAME"] == "schedule" ? "自動（定期実行）" : "手動（GitHub Actions）"
    server, repository, run_id = %w[GITHUB_SERVER_URL GITHUB_REPOSITORY GITHUB_RUN_ID].map { |key| env[key].to_s }
    log_url = [server, repository, run_id].any?(&:empty?) ? nil : "#{server}/#{repository}/actions/runs/#{run_id}"
    { route: route, log_url: log_url }
  end

  def self.valid_webhook_url?(url)
    uri = URI.parse(url.to_s)
    uri.is_a?(URI::HTTPS) && uri.userinfo.nil? && uri.port == 443 &&
      WEBHOOK_HOSTS.include?(uri.host) && uri.path.start_with?(WEBHOOK_PATH_PREFIX)
  rescue URI::Error
    false
  end

  def self.push_target_text(event)
    return "テストのみ（pushなし）" if event.testonly

    pushed = Array(event.pushed)
    return "pushなし（PUSH_DOCKERHUB・PUSH_GHCRが未設定）" if pushed.empty?

    pushed.map { |target| "`#{target[:image]}`（#{target[:registry]}）" }.join("\n")
  end

  # [DIB-REQ-F19]（00C12）X投稿の結果の表示。投稿を行わなかった場合は nil（項目ごと出さない）
  def self.x_post_text(x_post)
    case x_post&.status
    when :posted then x_post.url || "投稿済み（リンク取得不可）"
    when :failed then "投稿失敗（ログ参照）"
    end
  end

  def self.truncate(text, limit)
    text.length > limit ? "#{text[0, limit - 1]}…" : text
  end

  # Discord Webhook への POST（外部I/O）。HTTPステータスコードを返す
  def self.http_post(uri, json)
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true,
                                                   open_timeout: TIMEOUT_SECONDS, read_timeout: TIMEOUT_SECONDS) do |http|
      http.post(uri.request_uri, json, "Content-Type" => "application/json")
    end
    response.code.to_i
  end
  private_class_method :push_target_text, :x_post_text, :truncate, :http_post
end
