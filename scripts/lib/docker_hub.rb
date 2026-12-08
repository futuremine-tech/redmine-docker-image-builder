# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

# Docker Hub API クライアント（[DIB-REQ-F08] タグ一覧、[DIB-REQ-F10] README更新）
module DockerHub
  BASE_URL = "https://hub.docker.com"
  NAME_PATTERN = /\A[a-z0-9][a-z0-9._-]*\z/

  # namespace/repo のタグ名一覧を返す。リポジトリが存在しない場合は空配列。
  def self.list_tags(namespace, repo)
    validate_name!(namespace, "namespace")
    validate_name!(repo, "repository")

    url = "#{BASE_URL}/v2/namespaces/#{namespace}/repositories/#{repo}/tags?page_size=100"
    tags = []
    while url
      status, body = http_request(:get, url)
      return [] if status == 404 && tags.empty?
      raise "Docker Hub API error: #{status} (#{namespace}/#{repo} のタグ一覧取得)" unless status == 200

      data = JSON.parse(body)
      tags.concat(data.fetch("results").map { |t| t.fetch("name") })
      url = data["next"]
      raise "Docker Hub API error: 想定外のページングURL #{url}" if url && !url.start_with?("#{BASE_URL}/")
    end
    tags
  end

  # 認証してアクセストークン（JWT）を返す。
  def self.login(username, password)
    status, body = http_request(:post, "#{BASE_URL}/v2/auth/token",
                                headers: { "Content-Type" => "application/json" },
                                body: JSON.generate("identifier" => username, "secret" => password))
    raise "Docker Hub API error: #{status} (認証に失敗しました)" unless status == 200

    JSON.parse(body).fetch("access_token")
  end

  # Repository Overview（full_description）を更新する。
  def self.update_full_description(namespace, repo, token, markdown)
    validate_name!(namespace, "namespace")
    validate_name!(repo, "repository")

    status, _body = http_request(:patch, "#{BASE_URL}/v2/repositories/#{namespace}/#{repo}/",
                                 headers: { "Content-Type" => "application/json", "Authorization" => "Bearer #{token}" },
                                 body: JSON.generate("full_description" => markdown))
    raise "Docker Hub API error: #{status} (#{namespace}/#{repo} のREADME更新)" unless (200..299).cover?(status)

    nil
  end

  def self.validate_name!(value, label)
    raise ArgumentError, "Docker Hubの#{label}として不正な値です: #{value.inspect}" unless value.is_a?(String) && value.match?(NAME_PATTERN)
  end

  # HTTP通信そのもの。戻り値は [ステータスコード(Integer), 本文(String)]
  def self.http_request(method, url, headers: {}, body: nil)
    uri = URI(url)
    request_class = { get: Net::HTTP::Get, post: Net::HTTP::Post, patch: Net::HTTP::Patch }.fetch(method)
    request = request_class.new(uri)
    headers.each { |k, v| request[k] = v }
    request.body = body if body

    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 30, read_timeout: 60) do |http|
      http.request(request)
    end
    [response.code.to_i, response.body.to_s]
  end
  private_class_method :validate_name!, :http_request
end
