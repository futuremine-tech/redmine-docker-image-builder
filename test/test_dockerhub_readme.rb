# frozen_string_literal: true

require "minitest/autorun"
require_relative "../scripts/lib/dockerhub_readme"

# [DIB-REQ-F10] Docker Hub README の描画・更新
# 外部I/O（Docker Hub API = DockerHub.list_tags / login / update_full_description）のみをstubし、
# ERBテンプレートの描画・最新バージョンの算出は実物のコードで実行する。
class TestDockerhubReadme < Minitest::Test
  def test_render_redmica_uses_namespace_latest_version_and_source_url
    md = DockerhubReadme.render("redmica", namespace: "example", latest_version: "4.1.10",
                                           source_url: "https://github.com/example/builder")

    assert_includes md, "docker pull example/redmica"
    assert_includes md, "latest タグ: `4.1.10`"
    assert_includes md, "ソースコード: https://github.com/example/builder"
    assert_includes md, "https://hub.docker.com/r/example/redmica/tags"
    # 開発元のイメージ（futuremine/*）への参照は「利用イメージの選び方」節にだけ現れる（6.5節の対象外。[DIB-REQ-F18]）
    refute_match(%r{futuremine/}, without_selection_section(md))
  end

  def test_render_redmine_uses_redmine_repository
    md = DockerhubReadme.render("redmine", namespace: "example", latest_version: "7.0.3", source_url: nil)

    assert_includes md, "docker pull example/redmine"
    assert_includes md, "latest タグ: `7.0.3`"
    refute_includes without_selection_section(md), "example/redmica"
  end

  def test_render_omits_latest_line_when_nothing_pushed
    md = DockerhubReadme.render("redmica", namespace: "example", latest_version: nil, source_url: nil)

    refute_includes md, "latest タグ:"
    assert_includes md, "docker pull example/redmica"
  end

  def test_render_omits_source_line_when_url_unset
    md = DockerhubReadme.render("redmica", namespace: "example", latest_version: "4.1.10", source_url: nil)

    refute_includes md, "ソースコード:"
  end

  # [DIB-REQ-F10] source_url未設定の間は、ソースへのリンクだけでなく、
  # ビルドツールのライセンス表記の小見出し全体（GPL文・Copyright表示）を省く。
  def test_render_omits_build_tool_license_section_when_url_unset
    md = DockerhubReadme.render("redmica", namespace: "example", latest_version: "4.1.10", source_url: nil)

    refute_includes md, "イメージのビルドツール"
    refute_includes md, "Futuremine Technologies"
  end

  def test_render_includes_build_tool_license_section_when_url_set
    md = DockerhubReadme.render("redmica", namespace: "example", latest_version: "4.1.10",
                                           source_url: "https://github.com/example/builder")

    assert_includes md, "イメージのビルドツール"
    assert_includes md, "Futuremine Technologies"
    assert_includes md, "ソースコード: https://github.com/example/builder"
  end

  # [DIB-REQ-F17] 同梱ソフトウェア（gosu・pandoc）のライセンス情報明記
  def test_render_includes_gosu_license_redmica
    md = DockerhubReadme.render("redmica", namespace: "example", latest_version: "4.1.10", source_url: nil)

    assert_includes md, "Apache License 2.0"
    assert_includes md, "https://github.com/tianon/gosu/blob/1.17/LICENSE"
  end

  def test_render_includes_gosu_license_redmine
    md = DockerhubReadme.render("redmine", namespace: "example", latest_version: "7.0.3", source_url: nil)

    assert_includes md, "Apache License 2.0"
    assert_includes md, "https://github.com/tianon/gosu/blob/1.17/LICENSE"
  end

  def test_render_includes_pandoc_license_and_source_redmica
    md = DockerhubReadme.render("redmica", namespace: "example", latest_version: "4.1.10", source_url: nil)

    assert_includes md, "https://github.com/jgm/pandoc/blob/3.10.1/COPYRIGHT"
    assert_includes md, "https://github.com/jgm/pandoc/releases/tag/3.10.1"
  end

  def test_render_includes_pandoc_license_and_source_redmine
    md = DockerhubReadme.render("redmine", namespace: "example", latest_version: "7.0.3", source_url: nil)

    assert_includes md, "https://github.com/jgm/pandoc/blob/3.10.1/COPYRIGHT"
    assert_includes md, "https://github.com/jgm/pandoc/releases/tag/3.10.1"
  end

  def test_render_narrows_generic_license_disclaimer_to_exclude_pandoc
    md = DockerhubReadme.render("redmica", namespace: "example", latest_version: "4.1.10", source_url: nil)

    refute_match(/その他のソフトウェア（OS パッケージ、pandoc 等）/, md)
  end

  def test_render_mentions_ruby2shell_instead_of_safe_wording_redmica
    md = DockerhubReadme.render("redmica", namespace: "example", latest_version: "4.1.10", source_url: nil)

    assert_includes md, "Ruby2Shell"
    refute_includes md, "安全なパッチバージョン"
  end

  def test_render_mentions_ruby2shell_instead_of_safe_wording_redmine
    md = DockerhubReadme.render("redmine", namespace: "example", latest_version: "7.0.3", source_url: nil)

    assert_includes md, "Ruby2Shell"
    refute_includes md, "安全なパッチバージョン"
  end

  # redmine版の概要文は「そのまま使っている」と言い切らず、手を加えている範囲を「イメージの内容」節に限定する
  def test_render_redmine_lead_limits_modifications_to_image_contents_section
    md = DockerhubReadme.render("redmine", namespace: "example", latest_version: "7.0.3", source_url: nil)

    refute_includes md, "公式イメージのものをそのまま使っています"
    assert_includes md, "Redmine 本体・gem は公式イメージのものを基本とし、手を加えているのは下記「イメージの内容」に挙げたものに限っています。"
  end

  # redmine版の「イメージの内容」節に、Dockerfileがredmineモードで加える変更が漏れなく挙がっている
  def test_render_redmine_image_contents_lists_all_modifications
    md = DockerhubReadme.render("redmine", namespace: "example", latest_version: "7.0.3", source_url: nil)
    contents = md[/^## イメージの内容\n(.*?)^## /m, 1]

    refute_nil contents
    assert_includes contents, "RubyGems を更新"
    assert_includes contents, "Ruby に同梱される gem のバージョンを再解決"
    assert_includes contents, "テストの期待値を一部補正"
    assert_includes contents, "`config/additional_environment.rb`"
  end

  # redmica版にも共通の付記を入れ、redmineモード固有の項目は挙げない
  def test_render_redmica_image_contents_lists_common_modifications_only
    md = DockerhubReadme.render("redmica", namespace: "example", latest_version: "4.1.10", source_url: nil)
    contents = md[/^## イメージの内容\n(.*?)^## /m, 1]

    refute_nil contents
    assert_includes contents, "RubyGems を更新"
    assert_includes contents, "テストの期待値を一部補正"
    refute_includes contents, "Ruby に同梱される gem のバージョンを再解決"
    refute_includes contents, "additional_environment.rb"
  end

  def test_render_redmica_usage_section_refers_to_official_and_redmica_readme
    usage = section_of(DockerhubReadme.render("redmica", namespace: "example", latest_version: "4.1.10", source_url: nil), "使い方")

    refute_nil usage
    assert_includes usage, "[redmine](https://hub.docker.com/_/redmine)"
    assert_includes usage, "[redmica/redmica](https://hub.docker.com/r/redmica/redmica)"
    assert_match(/README\s*を参照してください/, usage)
  end

  def test_render_redmine_usage_section_refers_to_official_readme
    usage = section_of(DockerhubReadme.render("redmine", namespace: "example", latest_version: "7.0.3", source_url: nil), "使い方")

    refute_nil usage
    assert_includes usage, "[redmine](https://hub.docker.com/_/redmine)"
    assert_match(/README\s*を参照してください/, usage)
    refute_includes usage, "redmica/redmica"
  end

  # [DIB-REQ-F18] 利用イメージの選び方（redmine版・redmica版で共通の観点）
  SELECTION_HEADING = "## 利用イメージの選び方"
  BASE_IMAGE_LINKS = [
    "[futuremine/redmine](https://hub.docker.com/r/futuremine/redmine)",
    "[futuremine/redmica](https://hub.docker.com/r/futuremine/redmica)",
    "[redmine](https://hub.docker.com/_/redmine)",
    "[redmica/redmica](https://hub.docker.com/r/redmica/redmica)"
  ].freeze

  %w[redmine redmica].each do |product|
    define_method("test_render_selection_section_lists_images_in_order_#{product}") do
      md = DockerhubReadme.render(product, namespace: "futuremine", latest_version: nil, source_url: nil)
      section = selection_section(md)

      refute_nil section, "「#{SELECTION_HEADING}」節がありません"
      assert_equal "## ライセンス", md[md.index(SELECTION_HEADING) + 1..][/^## .*$/], "「ライセンス」節の直前に置く"
      assert_includes section, "Redmine の次期バージョンに入る予定の新機能をいち早く取り込んだ、Redmine 互換のディストリビューション"
      positions = BASE_IMAGE_LINKS.map { |link| section.index(link) }
      refute_includes positions, nil, "表に載っていないイメージがあります: #{BASE_IMAGE_LINKS.zip(positions).select { |_, pos| pos.nil? }.map(&:first)}"
      assert_equal positions.sort, positions, "futuremine/redmine → futuremine/redmica → redmine → redmica/redmica の順に並べる"
      assert_includes row_of(section, "[redmica/redmica]"), "v3.1.7 で更新が止まっています"
    end

    define_method("test_render_selection_section_marks_this_page_for_futuremine_#{product}") do
      md = DockerhubReadme.render(product, namespace: "futuremine", latest_version: nil, source_url: nil)
      section = selection_section(md)

      refute_nil section
      assert_includes row_of(section, "[futuremine/#{product}]"), "（このページ）"
      assert_equal 1, section.scan("（このページ）").size
      refute_includes section, "別の提供者"
    end

    define_method("test_render_selection_section_adds_other_provider_rows_#{product}") do
      md = DockerhubReadme.render(product, namespace: "example", latest_version: nil, source_url: nil)
      section = selection_section(md)

      refute_nil section
      own = row_of(section, "[example/#{product}](https://hub.docker.com/r/example/#{product})")
      refute_nil own
      assert_includes own, "（このページ）"
      assert_equal 1, section.scan("（このページ）").size
      redmine_row = section.index("[example/redmine](https://hub.docker.com/r/example/redmine)")
      redmica_row = section.index("[example/redmica](https://hub.docker.com/r/example/redmica)")
      assert_operator section.index("[redmica/redmica]"), :<, redmine_row, "別の提供者の行は公式イメージの後に置く"
      assert_operator redmine_row, :<, redmica_row
      [redmine_row, redmica_row].each do |pos|
        assert_includes section[pos..][/\A[^\n]*/], "futuremine のイメージビルダーを利用した、別の提供者による Docker イメージ"
      end
    end
  end

  # [DIB-REQ-F10] 見出しに括弧書きの補足（「脆弱性対策版」）を付けない
  def test_render_titles_have_no_parenthetical_note
    { "redmine" => "# Redmine Docker イメージ", "redmica" => "# RedMica Docker イメージ" }.each do |product, title|
      md = DockerhubReadme.render(product, namespace: "futuremine", latest_version: "7.0.3", source_url: nil)

      assert_equal title, md.lines.first.chomp, product
      refute_includes md, "脆弱性対策版", product
    end
  end

  # [DIB-REQ-F21] 開発元（Futuremine Technologies）の案内（redmine版・redmica版で共通の観点）
  COMPANY_HEADING = "## Futuremine Technologiesについて"
  COMPANY_INTRO = "Futuremine Technologies は、Redmine を軸に、さまざまな OSS を組み合わせたり開発したりすることで新しい価値の発見に取り組む個人事業主です。" \
                  "Redmine の運用改善・定着の支援や、プラグイン・ツールの開発を行っています。AI 駆動開発の支援なども承ります。"
  COMPANY_CONTACT = "お問合せ・ご相談は、公式サイトのお問合せフォーム、または X にお願いいたします。"
  COMPANY_LINKS = ["- 公式サイト: https://futuremine.jp/", "- X: https://x.com/FuturemineTech"].freeze

  # 開発元の案内の節（テンプレートの末尾に置くため、見出しから末尾まで）。無ければ nil
  def company_section(md)
    md[/^#{Regexp.escape(COMPANY_HEADING)}\n.*\z/m]
  end

  %w[redmine redmica].each do |product|
    define_method("test_render_company_section_for_futuremine_#{product}") do
      md = DockerhubReadme.render(product, namespace: "futuremine", latest_version: nil, source_url: nil)
      section = company_section(md)

      refute_nil section, "「#{COMPANY_HEADING}」節がありません"
      assert_operator md.index("## ライセンス"), :<, md.index(COMPANY_HEADING), "「ライセンス」節の後に置く"
      refute_match(/^## /, section.lines.drop(1).join, "テンプレートの末尾に置く（後ろに別の節を置かない）")
      assert_includes section, COMPANY_INTRO
      assert_includes section, COMPANY_CONTACT
      COMPANY_LINKS.each { |link| assert_includes section.lines.map(&:chomp), link }
    end

    define_method("test_render_company_section_follows_build_tool_license_#{product}") do
      md = DockerhubReadme.render(product, namespace: "futuremine", latest_version: nil, source_url: "https://example.com/builder")
      section = company_section(md)

      refute_nil section
      assert_operator md.index("### イメージのビルドツール（redmine-docker-image-builder）"), :<, md.index(COMPANY_HEADING)
      refute_includes section, "ソースコード: https://example.com/builder", "ビルドツールの小見出しの内容を開発元の案内に含めない"
    end

    define_method("test_render_omits_company_section_for_other_namespace_#{product}") do
      [nil, "https://example.com/builder"].each do |source_url|
        md = DockerhubReadme.render(product, namespace: "example", latest_version: nil, source_url: source_url)

        refute_includes md, COMPANY_HEADING, "source_url=#{source_url.inspect}"
        refute_includes md, "x.com/FuturemineTech", "source_url=#{source_url.inspect}"
        refute_includes md, COMPANY_CONTACT, "source_url=#{source_url.inspect}"
      end
    end
  end

  def test_render_does_not_list_all_tags
    md = DockerhubReadme.render("redmica", namespace: "example", latest_version: "4.1.10", source_url: nil)

    refute_includes md, "4.1.9"
  end

  def test_latest_version_uses_version_order_not_string_order
    DockerHub.stub(:list_tags, ->(_ns, _repo) { %w[latest 4.1.9 4.1.10 3.2.0] }) do
      assert_equal "4.1.10", DockerhubReadme.latest_version("example", "redmica")
    end
  end

  def test_latest_version_is_nil_when_no_version_pushed
    DockerHub.stub(:list_tags, ->(_ns, _repo) { %w[latest] }) do
      assert_nil DockerhubReadme.latest_version("example", "redmica")
    end
  end

  def with_docker_hub(tags:)
    calls = { list_tags: [], login: [], update: [] }
    DockerHub.stub(:list_tags, ->(ns, repo) { calls[:list_tags] << [ns, repo]; tags }) do
      DockerHub.stub(:login, ->(user, pass) { calls[:login] << [user, pass]; "jwt-token" }) do
        DockerHub.stub(:update_full_description, ->(*args) { calls[:update] << args; nil }) do
          yield calls
        end
      end
    end
    calls
  end

  def test_update_dry_run_renders_without_authenticating
    md = nil
    calls = with_docker_hub(tags: %w[latest 4.1.10]) do
      md = DockerhubReadme.update("redmica", namespace: "example", username: nil, password: nil,
                                             source_url: nil, dry_run: true)
    end

    assert_includes md, "latest タグ: `4.1.10`"
    assert_equal [%w[example redmica]], calls[:list_tags]
    assert_empty calls[:login]
    assert_empty calls[:update]
  end

  def test_update_logs_in_and_updates_full_description
    md = nil
    calls = with_docker_hub(tags: %w[latest 7.0.3]) do
      md = DockerhubReadme.update("redmine", namespace: "example", username: "user1", password: "pat-secret",
                                             source_url: nil)
    end

    assert_equal [%w[user1 pat-secret]], calls[:login]
    assert_equal [["example", "redmine", "jwt-token", md]], calls[:update]
    assert_includes md, "latest タグ: `7.0.3`"
  end

  private

  # 指定した見出しの節（見出しから次の見出しの直前まで）。無ければ nil
  def section_of(md, heading)
    md[/^## #{Regexp.escape(heading)}\n.*?(?=^## )/m]
  end

  # 「利用イメージの選び方」節。無ければ nil
  def selection_section(md)
    section_of(md, "利用イメージの選び方")
  end

  # 「利用イメージの選び方」節を除いた本文
  def without_selection_section(md)
    section = selection_section(md)
    section ? md.sub(section, "") : md
  end

  # key を含む表の行（無ければ nil）
  def row_of(section, key)
    section.each_line.find { |line| line.start_with?("|") && line.include?(key) }
  end
end
