# frozen_string_literal: true

require "base64"
require "json"
require "net/http"
require "openssl"
require "securerandom"
require "uri"

# ビルド・push成功時のXへの公開投稿 [DIB-REQ-F20]（設計: develop/docs/15-DESIGN-x-post-on-release.md）
#
# 認証情報（X_CONSUMER_KEY・X_CONSUMER_SECRET・X_ACCESS_TOKEN・X_ACCESS_TOKEN_SECRET）と Authorization ヘッダは
# 標準出力・警告・例外メッセージのいずれにも含めない。投稿の失敗はビルドの成否に影響させないため、
# post は例外を外へ出さない。
module XPoster
  # status: :posted / :failed / :skipped
  # url   : 投稿のURL（:posted かつ応答に投稿IDがある場合のみ）
  Result = Struct.new(:status, :url, keyword_init: true)

  ENDPOINT = "https://api.x.com/2/tweets"
  STATUS_URL_PREFIX = "https://x.com/i/web/status/"
  DOCKER_HUB_URL_PREFIX = "https://hub.docker.com/r/"
  # 環境変数名 => credentials のキー（3章）
  CREDENTIAL_ENV = {
    "X_CONSUMER_KEY" => :consumer_key,
    "X_CONSUMER_SECRET" => :consumer_secret,
    "X_ACCESS_TOKEN" => :token,
    "X_ACCESS_TOKEN_SECRET" => :token_secret,
  }.freeze
  # product ごとの説明文・ハッシュタグ（要件 5.12節）
  PRODUCT_TEXTS = {
    "redmica" => {
      description: "RedMicaの最新リリースに追従したDockerイメージです",
      hashtags: "#docker #redmine #redmica #futuremine",
    },
    "redmine" => {
      description: "公式Redmineイメージをベースに、Futuremine Technologiesが改善を加えたDockerイメージです",
      hashtags: "#docker #redmine #futuremine",
    },
  }.freeze
  # latest タグを付け替えた場合に、説明文の行の後に加える行（要件 5.12節、設計 6.1節）
  LATEST_LINE = "latestタグを更新しました👍"
  TIMEOUT_SECONDS = 10
  ERROR_DETAIL_LIMIT = 200

  def self.post(product:, version:, pushed:, latest_updated:, env: ENV, nonce: nil, timestamp: nil)
    skip_reason = skip_reason(env, pushed)
    if skip_reason
      puts skip_reason
      return skipped
    end

    missing = CREDENTIAL_ENV.keys.select { |name| env[name].to_s.empty? }
    if missing.size == CREDENTIAL_ENV.size
      puts "X APIの認証情報が未設定のため、X投稿をスキップします"
      return skipped
    end
    unless missing.empty?
      warn "警告: X APIの認証情報のうち #{missing.join('・')} が未設定のため、X投稿を行いません"
      return skipped
    end

    credentials = CREDENTIAL_ENV.to_h { |name, key| [key, env[name]] }
    dockerhub_repo = dockerhub_entry(pushed)[:image].split(":").first
    json = JSON.generate(text: build_text(product, dockerhub_repo, version, latest_updated: latest_updated))
    authorization = authorization_header("POST", ENDPOINT, credentials,
                                         nonce: nonce || SecureRandom.hex(16), timestamp: timestamp || Time.now.to_i)
    code, body = http_post(URI(ENDPOINT), json, authorization)
    return posted(body) if (200..299).cover?(code)

    warn "警告: X投稿に失敗しました（HTTP #{code}#{error_summary(body)}）"
    Result.new(status: :failed, url: nil)
  rescue StandardError => e
    # 例外メッセージには接続先等が含まれうるため、クラス名だけを出す
    warn "警告: X投稿に失敗しました（#{e.class}）"
    Result.new(status: :failed, url: nil)
  end

  def self.build_text(product, dockerhub_repo, version, latest_updated:)
    texts = PRODUCT_TEXTS.fetch(product)
    [
      "🆕 #{dockerhub_repo} #{version} を公開しました",
      texts[:description],
      (LATEST_LINE if latest_updated),
      "#{DOCKER_HUB_URL_PREFIX}#{dockerhub_repo}",
      texts[:hashtags],
    ].compact.join("\n")
  end

  # OAuth 1.0a（HMAC-SHA1）の Authorization ヘッダを組み立てる（RFC 5849、設計 6.2節）
  def self.authorization_header(method, url, credentials, nonce:, timestamp:, params: {})
    oauth = {
      "oauth_consumer_key" => credentials.fetch(:consumer_key),
      "oauth_nonce" => nonce.to_s,
      "oauth_signature_method" => "HMAC-SHA1",
      "oauth_timestamp" => timestamp.to_s,
      "oauth_token" => credentials.fetch(:token),
      "oauth_version" => "1.0",
    }
    parameter_string = oauth.merge(params.to_h { |k, v| [k.to_s, v.to_s] })
                            .map { |k, v| [percent_encode(k), percent_encode(v)] }
                            .sort
                            .map { |k, v| "#{k}=#{v}" }
                            .join("&")
    base_string = [method.upcase, percent_encode(url), percent_encode(parameter_string)].join("&")
    signing_key = "#{percent_encode(credentials.fetch(:consumer_secret))}&#{percent_encode(credentials.fetch(:token_secret))}"
    signature = Base64.strict_encode64(OpenSSL::HMAC.digest("SHA1", signing_key, base_string))

    "OAuth " + oauth.merge("oauth_signature" => signature)
                    .sort
                    .map { |k, v| %(#{percent_encode(k)}="#{percent_encode(v)}") }
                    .join(", ")
  end

  # 投稿条件（設計 2章の1・2）を満たさない場合はスキップ理由を返す
  def self.skip_reason(env, pushed)
    return "ローカル実行のため、X投稿をスキップします" unless env["GITHUB_ACTIONS"] == "true"
    return "Docker Hubへpushしていないため、X投稿をスキップします" unless dockerhub_entry(pushed)

    nil
  end

  def self.dockerhub_entry(pushed)
    Array(pushed).find { |target| target[:registry] == "Docker Hub" }
  end

  def self.skipped
    Result.new(status: :skipped, url: nil)
  end

  def self.posted(body)
    puts "Xへ投稿しました"
    id = parse_json(body)&.dig("data", "id")
    Result.new(status: :posted, url: id.nil? || id.to_s.empty? ? nil : "#{STATUS_URL_PREFIX}#{id}")
  end

  # Xの応答（problem形式）の title・detail を200文字までにまとめる。JSONでなければ空
  def self.error_summary(body)
    json = parse_json(body)
    return "" unless json.is_a?(Hash)

    text = [json["title"], json["detail"]].compact.map(&:to_s).reject(&:empty?).join(" ")
    return "" if text.empty?

    text = "#{text[0, ERROR_DETAIL_LIMIT - 1]}…" if text.length > ERROR_DETAIL_LIMIT
    ": #{text}"
  end

  def self.parse_json(body)
    json = JSON.parse(body.to_s)
    json.is_a?(Hash) ? json : nil
  rescue JSON::ParserError
    nil
  end

  # RFC 3986 のパーセントエンコード（非予約文字以外を %XX、大文字16進）
  def self.percent_encode(value)
    value.to_s.b.gsub(/[^A-Za-z0-9\-._~]/) { |c| format("%%%02X", c.ord) }
  end

  # X API への POST（外部I/O）。[HTTPステータスコード, 応答本文] を返す
  def self.http_post(uri, json, authorization)
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true,
                                                   open_timeout: TIMEOUT_SECONDS, read_timeout: TIMEOUT_SECONDS) do |http|
      http.post(uri.request_uri, json, "Content-Type" => "application/json", "Authorization" => authorization)
    end
    [response.code.to_i, response.body.to_s]
  end
  private_class_method :skip_reason, :dockerhub_entry, :skipped, :posted, :error_summary, :parse_json,
                       :percent_encode, :http_post
end
