# frozen_string_literal: true

require "minitest/autorun"
require "json"
require_relative "../scripts/lib/docker_hub"

# [DIB-REQ-F08] [DIB-REQ-F10] Docker Hub APIクライアント
# 外部I/O（HTTP通信）である DockerHub.http_request のみをstubし、URL組み立て・ページング・
# ステータスコードの解釈・JSONの組み立ては実物のコードで実行する。
class TestDockerHub < Minitest::Test
  BASE = "https://hub.docker.com"

  # requests に [method, url, headers, body] を記録し、responses（url => [status, body]）から応答を返す
  def with_http(responses)
    requests = []
    handler = lambda do |method, url, headers: {}, body: nil|
      requests << [method, url, headers, body]
      responses.fetch(url) { raise "想定外のURL: #{url}" }
    end
    DockerHub.stub(:http_request, handler) { yield requests }
    requests
  end

  def page(names, next_url)
    JSON.generate("count" => names.size, "next" => next_url, "results" => names.map { |n| { "name" => n } })
  end

  # ---- list_tags ----

  def test_list_tags_follows_pagination_until_next_is_null
    url1 = "#{BASE}/v2/namespaces/futuremine/repositories/redmica/tags?page_size=100"
    url2 = "#{BASE}/v2/namespaces/futuremine/repositories/redmica/tags?page=2&page_size=100"
    result = nil
    requests = with_http(url1 => [200, page(%w[4.1.4 latest], url2)], url2 => [200, page(%w[3.2.0], nil)]) do
      result = DockerHub.list_tags("futuremine", "redmica")
    end

    assert_equal %w[4.1.4 latest 3.2.0], result
    assert_equal [[:get, url1], [:get, url2]], requests.map { |r| r[0, 2] }
  end

  def test_list_tags_returns_empty_when_repository_not_found
    url = "#{BASE}/v2/namespaces/someone/repositories/redmica/tags?page_size=100"
    result = nil
    with_http(url => [404, '{"message":"object not found"}']) { result = DockerHub.list_tags("someone", "redmica") }

    assert_equal [], result
  end

  def test_list_tags_raises_on_server_error
    url = "#{BASE}/v2/namespaces/futuremine/repositories/redmica/tags?page_size=100"
    error = assert_raises(RuntimeError) do
      with_http(url => [500, "error"]) { DockerHub.list_tags("futuremine", "redmica") }
    end
    assert_match(/500/, error.message)
  end

  def test_list_tags_refuses_next_url_on_other_host
    url = "#{BASE}/v2/namespaces/futuremine/repositories/redmica/tags?page_size=100"
    error = assert_raises(RuntimeError) do
      with_http(url => [200, page(%w[4.1.4], "https://evil.example.com/next")]) { DockerHub.list_tags("futuremine", "redmica") }
    end
    assert_match(/evil\.example\.com/, error.message)
  end

  def test_list_tags_rejects_invalid_namespace_without_request
    requests = with_http({}) do
      assert_raises(ArgumentError) { DockerHub.list_tags("futuremine/../x", "redmica") }
    end
    assert_empty requests
  end

  def test_list_tags_rejects_invalid_repo_without_request
    requests = with_http({}) do
      assert_raises(ArgumentError) { DockerHub.list_tags("futuremine", "redmica?x=1") }
    end
    assert_empty requests
  end

  # ---- login ----

  def test_login_posts_identifier_and_secret_and_returns_access_token
    url = "#{BASE}/v2/auth/token"
    token = nil
    requests = with_http(url => [200, '{"access_token":"jwt-token"}']) { token = DockerHub.login("user1", "pat-secret") }

    assert_equal "jwt-token", token
    method, req_url, _headers, body = requests.first
    assert_equal :post, method
    assert_equal url, req_url
    assert_equal({ "identifier" => "user1", "secret" => "pat-secret" }, JSON.parse(body))
  end

  def test_login_raises_without_leaking_secret_on_failure
    url = "#{BASE}/v2/auth/token"
    error = assert_raises(RuntimeError) do
      with_http(url => [401, '{"message":"unauthorized"}']) { DockerHub.login("user1", "pat-secret") }
    end
    assert_match(/401/, error.message)
    refute_match(/pat-secret/, error.message)
  end

  # ---- update_full_description ----

  def test_update_full_description_patches_repository_with_bearer_token
    url = "#{BASE}/v2/repositories/futuremine/redmica/"
    requests = with_http(url => [200, "{}"]) do
      assert_nil DockerHub.update_full_description("futuremine", "redmica", "jwt-token", "# README")
    end

    method, req_url, headers, body = requests.first
    assert_equal :patch, method
    assert_equal url, req_url
    assert_equal "Bearer jwt-token", headers["Authorization"]
    assert_equal({ "full_description" => "# README" }, JSON.parse(body))
  end

  def test_update_full_description_raises_on_failure
    url = "#{BASE}/v2/repositories/futuremine/redmica/"
    error = assert_raises(RuntimeError) do
      with_http(url => [403, "forbidden"]) { DockerHub.update_full_description("futuremine", "redmica", "jwt-token", "# README") }
    end
    assert_match(/403/, error.message)
  end

  def test_update_full_description_rejects_invalid_namespace_without_request
    requests = with_http({}) do
      assert_raises(ArgumentError) { DockerHub.update_full_description("a b", "redmica", "jwt-token", "# README") }
    end
    assert_empty requests
  end
end
