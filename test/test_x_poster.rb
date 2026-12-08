# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "socket"
require_relative "../scripts/lib/x_poster"

# [DIB-REQ-F20] ビルド・push成功時のXへの公開投稿（設計: 15-DESIGN-x-post-on-release.md）
# HTTP送信そのもの（XPoster.http_post）のみをモックし、投稿条件の判定・本文の組み立て・OAuth 1.0a 署名・
# 応答の解釈・例外の握りつぶし・秘密値を出力しないことは実物のコードで検証する。
class TestXPoster < Minitest::Test
  ENDPOINT = "https://api.x.com/2/tweets"
  SECRETS = {
    "X_CONSUMER_KEY" => "ck-AAAA",
    "X_CONSUMER_SECRET" => "cs-CCCC",
    "X_ACCESS_TOKEN" => "at-BBBB",
    "X_ACCESS_TOKEN_SECRET" => "ats-DDDD",
  }.freeze
  CREDENTIALS = { consumer_key: "ck-AAAA", consumer_secret: "cs-CCCC", token: "at-BBBB", token_secret: "ats-DDDD" }.freeze
  NONCE = "0123456789abcdef0123456789abcdef"
  TIMESTAMP = 1_764_460_800
  ACTIONS_ENV = { "GITHUB_ACTIONS" => "true" }.merge(SECRETS).freeze
  DOCKERHUB_415 = [{ registry: "Docker Hub", image: "futuremine/redmica:4.1.5" }].freeze
  GHCR_415 = [{ registry: "GHCR", image: "ghcr.io/someone/redmica:4.1.5" }].freeze
  CREATED = [201, JSON.generate(data: { id: "1864000000000000001", text: "..." })].freeze

  REDMICA_TEXT = <<~TEXT.chomp
    🆕 futuremine/redmica 4.1.5 を公開しました
    RedMicaの最新リリースに追従したDockerイメージです
    https://hub.docker.com/r/futuremine/redmica
    #docker #redmine #redmica #futuremine
  TEXT

  REDMINE_TEXT = <<~TEXT.chomp
    🆕 futuremine/redmine 6.1.3 を公開しました
    公式Redmineイメージをベースに、Futuremine Technologiesが改善を加えたDockerイメージです
    https://hub.docker.com/r/futuremine/redmine
    #docker #redmine #futuremine
  TEXT

  # [DIB-REQ-F20] latestタグを更新した場合は、説明文の行の後に1行加わる
  REDMICA_LATEST_TEXT = <<~TEXT.chomp
    🆕 futuremine/redmica 4.1.5 を公開しました
    RedMicaの最新リリースに追従したDockerイメージです
    latestタグを更新しました👍
    https://hub.docker.com/r/futuremine/redmica
    #docker #redmine #redmica #futuremine
  TEXT

  REDMINE_LATEST_TEXT = <<~TEXT.chomp
    🆕 futuremine/redmine 6.1.3 を公開しました
    公式Redmineイメージをベースに、Futuremine Technologiesが改善を加えたDockerイメージです
    latestタグを更新しました👍
    https://hub.docker.com/r/futuremine/redmine
    #docker #redmine #futuremine
  TEXT

  def post(env: ACTIONS_ENV, pushed: DOCKERHUB_415, product: "redmica", version: "4.1.5", latest_updated: false, **kw)
    XPoster.post(product: product, version: version, pushed: pushed, latest_updated: latest_updated,
                 env: env, nonce: NONCE, timestamp: TIMESTAMP, **kw)
  end

  def oauth_params(header)
    assert header.start_with?("OAuth "), header
    header.delete_prefix("OAuth ").split(", ").to_h do |pair|
      key, value = pair.split("=", 2)
      [key, value.delete_prefix('"').delete_suffix('"')]
    end
  end

  def refute_leaks(text)
    SECRETS.each_value { |secret| refute_includes text, secret }
    refute_includes text, "OAuth "
    refute_includes text, "oauth_signature"
  end

  # ---- 本文 ----

  def test_build_text_redmica
    assert_equal REDMICA_TEXT, XPoster.build_text("redmica", "futuremine/redmica", "4.1.5", latest_updated: false)
  end

  def test_build_text_redmine
    assert_equal REDMINE_TEXT, XPoster.build_text("redmine", "futuremine/redmine", "6.1.3", latest_updated: false)
  end

  def test_build_text_redmica_with_latest_updated
    assert_equal REDMICA_LATEST_TEXT, XPoster.build_text("redmica", "futuremine/redmica", "4.1.5", latest_updated: true)
  end

  def test_build_text_redmine_with_latest_updated
    assert_equal REDMINE_LATEST_TEXT, XPoster.build_text("redmine", "futuremine/redmine", "6.1.3", latest_updated: true)
  end

  # ---- OAuth 1.0a 署名 ----

  # X公式ドキュメント「Creating a signature」の例と同じ入力で、記載の署名になること
  def test_authorization_header_matches_x_docs_signature_example
    credentials = {
      consumer_key: "xvz1evFS4wEEPTGEFPHBog",
      consumer_secret: "kAcSOqF21Fu85e7zjz7ZN2U4ZRhfV3WpwPAoE3Z7kBw",
      token: "370773112-GmHxMAgYyLbNEtIKZeRNFsMKPR9EyMZeS9weJAEb",
      token_secret: "LswwdoUaIvS8ltyTt5jkRh4J50vUPVVHtR2YPi5kE",
    }
    header = XPoster.authorization_header(
      "POST", "https://api.twitter.com/1.1/statuses/update.json", credentials,
      nonce: "kYjzVBB8Y0ZFabxSWbWovY3uYSQ2pTgmZeNu2VS4cg", timestamp: 1_318_622_958,
      params: { "status" => "Hello Ladies + Gentlemen, a signed OAuth request!", "include_entities" => "true" }
    )

    params = oauth_params(header)
    assert_equal "hCtSmYh%2BiHYCEqBWrE7C7hYmtUk%3D", params["oauth_signature"]
    assert_equal({
      "oauth_consumer_key" => "xvz1evFS4wEEPTGEFPHBog",
      "oauth_nonce" => "kYjzVBB8Y0ZFabxSWbWovY3uYSQ2pTgmZeNu2VS4cg",
      "oauth_signature_method" => "HMAC-SHA1",
      "oauth_timestamp" => "1318622958",
      "oauth_token" => "370773112-GmHxMAgYyLbNEtIKZeRNFsMKPR9EyMZeS9weJAEb",
      "oauth_version" => "1.0",
    }, params.except("oauth_signature"))
    assert_equal params.keys.sort, params.keys, "キーの昇順で並ぶ"
    refute params.key?("status"), "署名対象の追加パラメータはヘッダに含めない"
  end

  # 本機能の送信（JSON本文。追加パラメータなし）と同じ形での署名
  def test_authorization_header_for_tweets_endpoint_signs_oauth_params_only
    header = XPoster.authorization_header("POST", ENDPOINT, CREDENTIALS, nonce: NONCE, timestamp: TIMESTAMP)

    params = oauth_params(header)
    assert_equal "8Xp7iqD8n%2FPbWm3VHlfwGAItruA%3D", params["oauth_signature"]
    assert_equal "ck-AAAA", params["oauth_consumer_key"]
    assert_equal "at-BBBB", params["oauth_token"]
    refute_includes header, "cs-CCCC"
    refute_includes header, "ats-DDDD"
  end

  # ---- 送信 ----

  def test_post_sends_signed_json_to_tweets_endpoint_and_returns_url
    posts = []
    result = nil
    XPoster.stub(:http_post, ->(uri, json, authorization) { posts << [uri, json, authorization]; CREATED }) do
      out, err = capture_io { result = post }
      assert_match(/Xへ投稿しました/, out)
      refute_leaks(out + err)
    end

    assert_equal 1, posts.size
    uri, json, authorization = posts.first
    assert_equal ENDPOINT, uri.to_s
    assert_equal({ "text" => REDMICA_TEXT }, JSON.parse(json))
    assert_equal XPoster.authorization_header("POST", ENDPOINT, CREDENTIALS, nonce: NONCE, timestamp: TIMESTAMP), authorization
    assert_equal XPoster::Result.new(status: :posted, url: "https://x.com/i/web/status/1864000000000000001"), result
  end

  def test_post_uses_dockerhub_entry_among_multiple_registries
    pushed = [{ registry: "GHCR", image: "ghcr.io/someone/redmine:6.1.3" },
              { registry: "Docker Hub", image: "acme/redmine:6.1.3" }]
    texts = []
    XPoster.stub(:http_post, ->(_uri, json, _auth) { texts << JSON.parse(json)["text"]; CREATED }) do
      capture_io { post(product: "redmine", version: "6.1.3", pushed: pushed) }
    end

    assert_equal [REDMINE_TEXT.gsub("futuremine/redmine", "acme/redmine")], texts
  end

  def test_post_sends_latest_line_only_when_latest_updated
    texts = []
    XPoster.stub(:http_post, ->(_uri, json, _auth) { texts << JSON.parse(json)["text"]; CREATED }) do
      capture_io do
        post(latest_updated: true)
        post(latest_updated: false)
      end
    end

    assert_equal [REDMICA_LATEST_TEXT, REDMICA_TEXT], texts
  end

  def test_post_generates_fresh_nonce_and_current_timestamp_when_omitted
    headers = []
    XPoster.stub(:http_post, ->(_uri, _json, authorization) { headers << oauth_params(authorization); CREATED }) do
      capture_io do
        2.times { XPoster.post(product: "redmica", version: "4.1.5", pushed: DOCKERHUB_415, latest_updated: false, env: ACTIONS_ENV) }
      end
    end

    assert_equal 2, headers.size
    refute_equal headers[0]["oauth_nonce"], headers[1]["oauth_nonce"]
    headers.each do |params|
      assert_match(/\A[0-9a-f]{32}\z/, params["oauth_nonce"])
      assert_in_delta Time.now.to_i, params["oauth_timestamp"].to_i, 5
    end
  end

  def test_post_returns_posted_without_url_when_id_is_missing
    [[201, "{}"], [201, JSON.generate(data: {})], [200, "not json"]].each do |response|
      result = nil
      XPoster.stub(:http_post, ->(*) { response }) do
        capture_io { result = post }
      end
      assert_equal XPoster::Result.new(status: :posted, url: nil), result, response.inspect
    end
  end

  # ---- 投稿しない条件 ----

  def test_post_skips_local_run
    [ACTIONS_ENV.except("GITHUB_ACTIONS"), ACTIONS_ENV.merge("GITHUB_ACTIONS" => "false")].each do |env|
      XPoster.stub(:http_post, ->(*) { flunk "送信してはいけない" }) do
        out, err = capture_io { assert_equal XPoster::Result.new(status: :skipped, url: nil), post(env: env) }
        assert_match(/ローカル実行.*スキップ/, out)
        assert_empty err
      end
    end
  end

  def test_post_skips_without_dockerhub_push
    [[], GHCR_415].each do |pushed|
      XPoster.stub(:http_post, ->(*) { flunk "送信してはいけない" }) do
        out, err = capture_io { assert_equal XPoster::Result.new(status: :skipped, url: nil), post(pushed: pushed) }
        assert_match(/Docker Hub.*スキップ/, out, pushed.inspect)
        assert_empty err
      end
    end
  end

  def test_post_skips_when_all_credentials_unset
    blank = SECRETS.transform_values { "" }
    [{ "GITHUB_ACTIONS" => "true" }, { "GITHUB_ACTIONS" => "true" }.merge(blank)].each do |env|
      XPoster.stub(:http_post, ->(*) { flunk "送信してはいけない" }) do
        out, err = capture_io { assert_equal XPoster::Result.new(status: :skipped, url: nil), post(env: env) }
        assert_match(/認証情報が未設定.*スキップ/, out)
        assert_empty err
      end
    end
  end

  def test_post_warns_missing_variable_names_when_credentials_partially_set
    env = ACTIONS_ENV.merge("X_CONSUMER_SECRET" => "", "X_ACCESS_TOKEN_SECRET" => nil).compact
    XPoster.stub(:http_post, ->(*) { flunk "送信してはいけない" }) do
      out, err = capture_io { assert_equal XPoster::Result.new(status: :skipped, url: nil), post(env: env) }
      assert_match(/警告/, err)
      assert_includes err, "X_CONSUMER_SECRET"
      assert_includes err, "X_ACCESS_TOKEN_SECRET"
      refute_match(/X_CONSUMER_KEY|X_ACCESS_TOKEN[^_]/, err, "設定済みの変数名は出さない")
      refute_leaks(out + err)
    end
  end

  # ---- 失敗時 ----

  def test_post_warns_on_non_2xx_with_title_and_detail_without_raising
    body = JSON.generate(title: "Forbidden", detail: "You are not allowed to create a Tweet with duplicate content.",
                         type: "about:blank", status: 403)
    XPoster.stub(:http_post, ->(*) { [403, body] }) do
      out, err = capture_io { assert_equal XPoster::Result.new(status: :failed, url: nil), post }
      assert_match(/警告.*HTTP 403.*Forbidden.*duplicate content/, err)
      refute_leaks(out + err)
    end
  end

  def test_post_truncates_long_error_detail
    detail = "x" * 500
    XPoster.stub(:http_post, ->(*) { [429, JSON.generate(title: "Too Many Requests", detail: detail)] }) do
      _out, err = capture_io { assert_equal :failed, post.status }
      assert_match(/HTTP 429/, err)
      refute_includes err, detail
      assert_operator err.length, :<, 300, "応答由来の部分は200文字までに切り詰める"
    end
  end

  def test_post_warns_status_only_when_error_body_is_not_json
    XPoster.stub(:http_post, ->(*) { [503, "<html>Service Unavailable</html>"] }) do
      _out, err = capture_io { assert_equal :failed, post.status }
      assert_match(/警告.*HTTP 503/, err)
      refute_includes err, "<html>"
    end
  end

  def test_post_swallows_exception_with_class_name_only
    error = SocketError.new("Failed to open TCP connection to api.x.com:443 (ck-AAAA)")
    XPoster.stub(:http_post, ->(*) { raise error }) do
      out, err = capture_io { assert_equal XPoster::Result.new(status: :failed, url: nil), post }
      assert_match(/警告.*SocketError/, err)
      refute_includes err, "Failed to open TCP connection"
      refute_leaks(out + err)
    end
  end

  def test_post_swallows_error_while_building_request
    XPoster.stub(:authorization_header, ->(*, **) { raise ArgumentError, "broken" }) do
      XPoster.stub(:http_post, ->(*) { flunk "送信してはいけない" }) do
        _out, err = capture_io { assert_equal :failed, post.status }
        assert_match(/警告.*ArgumentError/, err)
      end
    end
  end
end
