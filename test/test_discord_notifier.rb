# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "socket"
require_relative "../scripts/lib/discord_notifier"

# [DIB-REQ-F19] ビルド結果のDiscord通知（設計: 14-DESIGN-discord-build-notification.md）
# HTTP送信そのもの（DiscordNotifier.http_post）のみをモックし、URL検証・実行経路の判定・
# メッセージの組み立て・例外の握りつぶしは実物のコードで検証する。
class TestDiscordNotifier < Minitest::Test
  WEBHOOK_URL = "https://discord.com/api/webhooks/123456/s3cr3t-token"
  TOKEN = "s3cr3t-token"
  NOW = Time.utc(2026, 11, 28, 18, 12, 5) # = 2026-11-29 03:12:05 JST
  ACTIONS_ENV = {
    "GITHUB_ACTIONS" => "true",
    "GITHUB_EVENT_NAME" => "workflow_dispatch",
    "GITHUB_SERVER_URL" => "https://github.com",
    "GITHUB_REPOSITORY" => "owner/repo",
    "GITHUB_RUN_ID" => "987654",
  }.freeze
  LOG_URL = "https://github.com/owner/repo/actions/runs/987654"
  MANUAL = { route: "手動（GitHub Actions）", log_url: LOG_URL }.freeze
  LOCAL = { route: "ローカル", log_url: nil }.freeze

  def success_event(**overrides)
    DiscordNotifier::Event.new(
      status: :success, product: "redmica", version: "4.1.5", phase: nil, testonly: false,
      pushed: [{ registry: "Docker Hub", image: "futuremine/redmica:4.1.5" }],
      latest_updated: false, resolved: [], **overrides
    )
  end

  def failure_event(**overrides)
    DiscordNotifier::Event.new(
      status: :failure, product: "redmine", version: "7.0.3", phase: "テスト", testonly: false,
      pushed: [], latest_updated: false, resolved: nil, **overrides
    )
  end

  def embed(payload)
    assert_equal 1, payload[:embeds].size
    payload[:embeds].first
  end

  def field_names(payload)
    embed(payload)[:fields].map { |f| f[:name] }
  end

  def field(payload, name)
    embed(payload)[:fields].find { |f| f[:name] == name }&.fetch(:value)
  end

  # ---- 実行経路の判定 ----

  def test_run_context_schedule_is_auto_with_log_url
    context = DiscordNotifier.run_context(ACTIONS_ENV.merge("GITHUB_EVENT_NAME" => "schedule"))
    assert_equal({ route: "自動（定期実行）", log_url: LOG_URL }, context)
  end

  def test_run_context_workflow_dispatch_is_manual
    assert_equal MANUAL, DiscordNotifier.run_context(ACTIONS_ENV)
  end

  def test_run_context_local_without_github_actions
    assert_equal LOCAL, DiscordNotifier.run_context({})
    assert_equal LOCAL, DiscordNotifier.run_context(ACTIONS_ENV.merge("GITHUB_ACTIONS" => "false"))
  end

  def test_run_context_omits_log_url_when_actions_env_is_missing
    %w[GITHUB_SERVER_URL GITHUB_REPOSITORY GITHUB_RUN_ID].each do |key|
      context = DiscordNotifier.run_context(ACTIONS_ENV.merge(key => ""))
      assert_equal({ route: "手動（GitHub Actions）", log_url: nil }, context, "#{key} が空")
    end
  end

  # ---- 成功時のメッセージ ----

  def test_success_payload_contains_route_push_target_log_and_jst
    payload = DiscordNotifier.build_payload(success_event, MANUAL, NOW)

    assert_equal "ビルド成功: redmica 4.1.5", embed(payload)[:title]
    assert_equal 0x2ECC71, embed(payload)[:color]
    assert_equal %w[実行経路 push先 実行ログ 実行日時], field_names(payload)
    assert_equal "手動（GitHub Actions）", field(payload, "実行経路")
    assert_equal "`futuremine/redmica:4.1.5`（Docker Hub）", field(payload, "push先")
    assert_equal LOG_URL, field(payload, "実行ログ")
    assert_equal "2026-11-29 03:12:05 JST", field(payload, "実行日時")
  end

  def test_success_payload_lists_all_pushed_registries
    pushed = [{ registry: "Docker Hub", image: "futuremine/redmica:4.1.5" },
              { registry: "GHCR", image: "ghcr.io/ghuser/redmica:4.1.5" }]
    payload = DiscordNotifier.build_payload(success_event(pushed: pushed), MANUAL, NOW)

    assert_equal "`futuremine/redmica:4.1.5`（Docker Hub）\n`ghcr.io/ghuser/redmica:4.1.5`（GHCR）", field(payload, "push先")
  end

  def test_success_payload_includes_latest_only_when_updated
    updated = DiscordNotifier.build_payload(success_event(latest_updated: true), MANUAL, NOW)
    not_updated = DiscordNotifier.build_payload(success_event(latest_updated: false), MANUAL, NOW)

    assert_equal "Docker Hubのlatestを更新", field(updated, "latest")
    assert_equal %w[実行経路 push先 latest 実行ログ 実行日時], field_names(updated)
    refute_includes field_names(not_updated), "latest"
  end

  def test_success_payload_lists_resolved_tests
    resolved = ["ThemesTest#test_application_css", "Foo::BarTest#test_baz"]
    payload = DiscordNotifier.build_payload(success_event(resolved: resolved), MANUAL, NOW)
    value = field(payload, "許容リストのうち今回失敗しなかったテスト")

    refute_nil value
    assert_includes value, "ThemesTest#test_application_css\nFoo::BarTest#test_baz"
    assert_includes value, "上流で解消した可能性があります。許容リストから外すか判断してください"
  end

  def test_success_payload_omits_resolved_when_empty_or_nil
    [[], nil].each do |resolved|
      payload = DiscordNotifier.build_payload(success_event(resolved: resolved), MANUAL, NOW)
      assert_equal %w[実行経路 push先 実行ログ 実行日時], field_names(payload), "resolved=#{resolved.inspect}"
    end
  end

  def test_success_payload_testonly_says_no_push
    payload = DiscordNotifier.build_payload(success_event(testonly: true, pushed: []), MANUAL, NOW)
    assert_equal "テストのみ（pushなし）", field(payload, "push先")
  end

  def test_success_payload_without_push_env_says_no_push
    payload = DiscordNotifier.build_payload(success_event(pushed: []), LOCAL, NOW)
    assert_equal "pushなし（PUSH_DOCKERHUB・PUSH_GHCRが未設定）", field(payload, "push先")
  end

  def test_local_payload_omits_log_field
    payload = DiscordNotifier.build_payload(success_event, LOCAL, NOW)
    assert_equal %w[実行経路 push先 実行日時], field_names(payload)
    assert_equal "ローカル", field(payload, "実行経路")
  end

  def test_payload_disables_mentions
    [success_event, failure_event].each do |event|
      payload = DiscordNotifier.build_payload(event, MANUAL, NOW)
      assert_equal({ parse: [] }, payload[:allowed_mentions])
    end
  end

  # ---- 失敗時のメッセージ ----

  def test_failure_payload_contains_phase_route_and_jst_in_red
    payload = DiscordNotifier.build_payload(failure_event, MANUAL, NOW)

    assert_equal "ビルド失敗: redmine 7.0.3", embed(payload)[:title]
    assert_equal 0xE74C3C, embed(payload)[:color]
    assert_equal %w[実行経路 失敗したフェーズ 実行ログ 実行日時], field_names(payload)
    assert_equal "テスト", field(payload, "失敗したフェーズ")
    assert_equal "2026-11-29 03:12:05 JST", field(payload, "実行日時")
  end

  def test_failure_payload_local_omits_log_field
    payload = DiscordNotifier.build_payload(failure_event, LOCAL, NOW)
    assert_equal %w[実行経路 失敗したフェーズ 実行日時], field_names(payload)
  end

  # ---- Discordの上限 ----

  def test_long_field_value_is_truncated
    resolved = Array.new(100) { |i| "Very::Long::Namespace::SomeTest#test_number_#{i}_with_a_long_name" }
    payload = DiscordNotifier.build_payload(success_event(resolved: resolved), MANUAL, NOW)
    value = field(payload, "許容リストのうち今回失敗しなかったテスト")

    assert_equal 1024, value.length
    assert value.end_with?("…")
  end

  # ---- [DIB-REQ-F19]（00C12）成功時のX投稿欄 ----

  # DiscordNotifier は XPoster に依存しないため、status・url を持つ値として渡す
  XPost = Struct.new(:status, :url, keyword_init: true)
  X_URL = "https://x.com/i/web/status/1864000000000000001"

  def test_success_payload_shows_x_post_url_after_latest
    payload = DiscordNotifier.build_payload(
      success_event(latest_updated: true, x_post: XPost.new(status: :posted, url: X_URL)), MANUAL, NOW
    )

    assert_equal X_URL, field(payload, "X投稿")
    names = field_names(payload)
    assert_equal names.index("latest") + 1, names.index("X投稿"), "latest の直後に並ぶ"
    assert_operator names.index("X投稿"), :<, names.index("実行ログ")
  end

  def test_success_payload_x_post_without_url_or_failed
    {
      XPost.new(status: :posted, url: nil) => "投稿済み（リンク取得不可）",
      XPost.new(status: :failed, url: nil) => "投稿失敗（ログ参照）",
    }.each do |x_post, expected|
      payload = DiscordNotifier.build_payload(success_event(x_post: x_post), MANUAL, NOW)
      assert_equal expected, field(payload, "X投稿"), x_post.inspect
    end
  end

  def test_success_payload_omits_x_post_when_skipped_or_nil
    [XPost.new(status: :skipped, url: nil), nil].each do |x_post|
      payload = DiscordNotifier.build_payload(success_event(x_post: x_post), MANUAL, NOW)
      refute_includes field_names(payload), "X投稿", x_post.inspect
    end
  end

  # ---- Webhook URLの検証 ----

  def test_valid_webhook_url_accepts_discord_hosts
    %w[discord.com discordapp.com ptb.discord.com canary.discord.com].each do |host|
      assert DiscordNotifier.valid_webhook_url?("https://#{host}/api/webhooks/1/abc"), host
    end
  end

  def test_valid_webhook_url_rejects_other_schemes_hosts_and_paths
    [
      "http://discord.com/api/webhooks/1/abc",
      "https://example.com/api/webhooks/1/abc",
      "https://discord.com.evil.example/api/webhooks/1/abc",
      "https://discord.com@evil.example/api/webhooks/1/abc",
      "https://discord.com/api/channels/1/messages",
      "https://discord.com/api/webhooks",
      "not a url",
      "",
    ].each do |url|
      refute DiscordNotifier.valid_webhook_url?(url), url
    end
  end

  # ---- 送信 ----

  def test_notify_skips_when_url_unset_or_empty
    [{}, { "DISCORD_WEBHOOK_URL" => "" }].each do |env|
      DiscordNotifier.stub(:http_post, ->(*) { flunk "送信してはいけない" }) do
        out, = capture_io { assert_nil DiscordNotifier.notify(success_event, env: env, now: NOW) }
        assert_match(/スキップ/, out)
      end
    end
  end

  def test_notify_posts_json_payload_to_webhook
    posts = []
    env = ACTIONS_ENV.merge("DISCORD_WEBHOOK_URL" => WEBHOOK_URL)
    DiscordNotifier.stub(:http_post, ->(uri, json) { posts << [uri, json]; 204 }) do
      capture_io { DiscordNotifier.notify(success_event, env: env, now: NOW) }
    end

    assert_equal 1, posts.size
    uri, json = posts.first
    assert_equal WEBHOOK_URL, uri.to_s
    expected = JSON.parse(JSON.generate(DiscordNotifier.build_payload(success_event, MANUAL, NOW)))
    assert_equal expected, JSON.parse(json)
  end

  def test_notify_rejects_invalid_url_without_sending_or_leaking
    env = { "DISCORD_WEBHOOK_URL" => "https://evil.example/api/webhooks/1/#{TOKEN}" }
    DiscordNotifier.stub(:http_post, ->(*) { flunk "送信してはいけない" }) do
      out, err = capture_io { assert_nil DiscordNotifier.notify(success_event, env: env, now: NOW) }
      assert_match(/警告/, err)
      refute_includes out + err, TOKEN
      refute_includes out + err, "evil.example"
    end
  end

  def test_notify_warns_on_non_2xx_without_raising_or_leaking
    env = { "DISCORD_WEBHOOK_URL" => WEBHOOK_URL }
    DiscordNotifier.stub(:http_post, ->(*) { 404 }) do
      out, err = capture_io { assert_nil DiscordNotifier.notify(failure_event, env: env, now: NOW) }
      assert_match(/警告.*404/, err)
      refute_includes out + err, TOKEN
    end
  end

  def test_notify_swallows_http_exception_without_leaking
    env = { "DISCORD_WEBHOOK_URL" => WEBHOOK_URL }
    error = SocketError.new("Failed to open TCP connection to discord.com:443 (#{WEBHOOK_URL})")
    DiscordNotifier.stub(:http_post, ->(*) { raise error }) do
      out, err = capture_io { assert_nil DiscordNotifier.notify(success_event, env: env, now: NOW) }
      assert_match(/警告.*SocketError/, err)
      refute_includes out + err, TOKEN
      refute_includes out + err, "Failed to open TCP connection"
    end
  end

  def test_notify_swallows_error_while_building_payload
    env = { "DISCORD_WEBHOOK_URL" => WEBHOOK_URL }
    DiscordNotifier.stub(:build_payload, ->(*) { raise ArgumentError, "broken" }) do
      DiscordNotifier.stub(:http_post, ->(*) { flunk "送信してはいけない" }) do
        _out, err = capture_io { assert_nil DiscordNotifier.notify(success_event, env: env, now: NOW) }
        assert_match(/警告.*ArgumentError/, err)
      end
    end
  end
end
