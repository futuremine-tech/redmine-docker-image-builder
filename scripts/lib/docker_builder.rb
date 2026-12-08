# frozen_string_literal: true

require "time"
require "shellwords"
require "open3"
require_relative "test_result"

module DockerBuilder
  DOCKERFILE_PATH = File.expand_path("../../Dockerfile", __dir__)
  CODENAME_PATTERN = /\A[a-z]+\z/

  def self.build_test(product, src_dir, redmine_version, test_tag, install_pandoc, apply_mercurial_patch,
                      safe_ruby_version:, debian_codename:, nokogiri_version:)
    puts "テスト用イメージをビルド中: #{test_tag}"
    run!(
      "docker build" \
      " --target test" \
      " --build-arg PRODUCT=#{product}" \
      " --build-arg REDMINE_VERSION=#{redmine_version}" \
      " --build-arg INSTALL_PANDOC=#{install_pandoc}" \
      " --build-arg APPLY_MERCURIAL_PATCH=#{apply_mercurial_patch}" \
      "#{ruby_nokogiri_args(safe_ruby_version, debian_codename, nokogiri_version)}" \
      " --build-arg MAINTAINER=#{Shellwords.escape(ENV["MAINTAINER"].to_s)}" \
      " -t #{test_tag}" \
      " -f #{DOCKERFILE_PATH}" \
      " #{src_dir}"
    )
  end

  def self.build_production(product, src_dir, redmine_version, image_tag, redmica_version, install_pandoc, apply_mercurial_patch,
                            safe_ruby_version:, debian_codename:, nokogiri_version:)
    build_date = Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ")
    puts "本番用イメージをビルド中: #{image_tag}"
    redmica_version_arg = product == "redmica" ? " --build-arg REDMICA_VERSION=#{redmica_version}" : ""
    run!(
      "docker build" \
      " --target production" \
      " --build-arg PRODUCT=#{product}" \
      " --build-arg REDMINE_VERSION=#{redmine_version}" \
      "#{redmica_version_arg}" \
      " --build-arg INSTALL_PANDOC=#{install_pandoc}" \
      " --build-arg APPLY_MERCURIAL_PATCH=#{apply_mercurial_patch}" \
      " --build-arg BUILD_DATE=#{build_date}" \
      "#{ruby_nokogiri_args(safe_ruby_version, debian_codename, nokogiri_version)}" \
      " --build-arg MAINTAINER=#{Shellwords.escape(ENV["MAINTAINER"].to_s)}" \
      " -t #{image_tag}" \
      " -f #{DOCKERFILE_PATH}" \
      " #{src_dir}"
    )
  end

  def self.test(test_tag, keep: false, allowed_failures: [])
    puts "テストを実行中: #{test_tag}"
    output, success = run_capture(
      "docker run --rm" \
      " -e RAILS_ENV=test" \
      " #{test_tag}" \
      " bash -c 'bundle exec rails db:create && bundle exec rails db:migrate && bundle exec rails test:scm:setup:all && bundle exec rake test'"
    )
    report_test_result(TestResult.evaluate(output, success: success, allowed_failures: allowed_failures))
  ensure
    if keep
      puts "テスト用イメージを保持中: #{test_tag}"
    else
      system("docker rmi #{test_tag} 2>/dev/null")
      puts "テスト用イメージを削除: #{test_tag}"
    end
  end

  # [DIB-REQ-F14] 判定結果をログに出し、許容リストに無い失敗があれば中断する
  # [DIB-REQ-F19] 合格時は判定結果を返す（resolved を Discord 通知に使う）
  def self.report_test_result(result)
    result.allowed.each { |id| puts "許容リストにより失敗を許容: #{id}" }
    result.resolved.each do |id|
      puts "許容リストのテストが失敗しませんでした（上流で解消した可能性があります。許容リストから外すか判断してください）: #{id}"
    end
    return result if result.passed

    detail = result.unexpected.empty? ? "失敗したテストを特定できません（テスト出力を確認してください）" : result.unexpected.join(", ")
    raise "テスト失敗（許容リストに無い失敗があります）: #{detail}"
  end

  # ベースイメージ redmine:<redmine_version> の Debian codename を返す [DIB-REQ-F12]
  def self.base_codename(redmine_version)
    image = "redmine:#{redmine_version}"
    output, status = Open3.capture2e("docker", "run", "--rm", "--entrypoint", "cat", image, "/etc/os-release")
    raise "ベースイメージ #{image} の Debian codename を取得できません: #{output.strip}" unless status.success?

    codename = output[/^VERSION_CODENAME=(.*)$/, 1]
    raise "ベースイメージ #{image} の /etc/os-release に VERSION_CODENAME がありません" if codename.nil?

    codename = codename.strip.delete('"')
    raise "ベースイメージ #{image} の Debian codename が不正です: #{codename.inspect}" unless codename.match?(CODENAME_PATTERN)

    codename
  end

  # コマンドを実行し、出力を表示しながら取り込んで [出力, 成否] を返す [DIB-REQ-F14]
  def self.run_capture(cmd)
    output = +""
    status = Open3.popen2e(cmd) do |stdin, out, wait_thr|
      stdin.close
      out.each_line do |line|
        print line
        $stdout.flush
        output << line
      end
      wait_thr.value
    end
    [output, status.success?]
  end

  # [DIB-REQ-F12] [DIB-REQ-F13] Ruby差し替え・Nokogiri固定の build-arg
  def self.ruby_nokogiri_args(safe_ruby_version, debian_codename, nokogiri_version)
    args = if safe_ruby_version
             " --build-arg REPLACE_RUBY=true" \
               " --build-arg SAFE_RUBY_VERSION=#{Shellwords.escape(safe_ruby_version)}" \
               " --build-arg DEBIAN_CODENAME=#{Shellwords.escape(debian_codename.to_s)}"
           else
             " --build-arg REPLACE_RUBY=false"
           end
    "#{args} --build-arg NOKOGIRI_VERSION=#{Shellwords.escape(nokogiri_version)}"
  end

  # [DIB-REQ-F19] push した先（レジストリ・イメージ名）の配列を返す。push しなかった場合は空配列
  def self.push(image_tag)
    pushed = []
    pushed << { registry: "Docker Hub", image: push_dockerhub(image_tag) } if ENV["PUSH_DOCKERHUB"] == "1"
    pushed << { registry: "GHCR", image: push_ghcr(image_tag) } if ENV["PUSH_GHCR"] == "1"
    pushed
  end

  # image_tag（<namespace>/<repo>:<version>）と同じイメージに latest を付けて Docker Hub へ push する。
  # ログインは直前の push で済んでいる前提。
  def self.push_latest(image_tag)
    latest_tag = "#{image_tag.rpartition(':').first}:latest"
    puts "Docker Hubにlatestをpush中: #{latest_tag}"
    run!("docker tag #{image_tag} #{latest_tag}")
    run!("docker push #{latest_tag}")
  end

  def self.push_dockerhub(image_tag)
    username = require_env!("DOCKER_USERNAME")
    password = require_env!("DOCKER_PASSWORD")
    puts "Docker Hubにpush中: #{image_tag}"
    docker_login!(["-u", username], password)
    run!("docker push #{image_tag}")
    image_tag
  end

  def self.push_ghcr(image_tag)
    username = require_env!("GITHUB_USER")
    token    = require_env!("GITHUB_TOKEN")
    ghcr_tag = "ghcr.io/#{username}/#{image_tag.split('/').last}"
    puts "GHCRにpush中: #{ghcr_tag}"
    docker_login!(["ghcr.io", "-u", username], token)
    run!("docker tag #{image_tag} #{ghcr_tag}")
    run!("docker push #{ghcr_tag}")
    ghcr_tag
  end

  # パスワード・トークンは標準入力で渡し、コマンド文字列・例外メッセージに含めない
  def self.docker_login!(args, secret)
    output, status = Open3.capture2e("docker", "login", *args, "--password-stdin", stdin_data: secret)
    raise "コマンド失敗: docker login #{args.join(' ')}: #{output.strip}" unless status.success?
  end

  def self.run!(cmd)
    success = system(cmd)
    raise "コマンド失敗: #{cmd}" unless success
  end

  def self.require_env!(name)
    val = ENV[name]
    raise "環境変数 #{name} が設定されていません" if val.nil? || val.empty?

    val
  end
  private_class_method :run!, :run_capture, :ruby_nokogiri_args, :report_test_result, :require_env!, :push_dockerhub, :push_ghcr, :docker_login!
end
