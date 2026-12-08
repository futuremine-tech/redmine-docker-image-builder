# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../scripts/lib/version_parser"

class TestVersionParser < Minitest::Test
  REDMICA_VERSION_RB = <<~RUBY
    module RedMica
      module VERSION
        MAJOR = 4
        MINOR = 1
        TINY  = 1
      end
    end
  RUBY

  REDMINE_VERSION_RB = <<~RUBY
    module Redmine
      module VERSION
        MAJOR = 6
        MINOR = 1
        TINY  = 2
      end
    end
  RUBY

  def setup
    @dir = Dir.mktmpdir
    FileUtils.mkdir_p(File.join(@dir, "lib/redmica"))
    FileUtils.mkdir_p(File.join(@dir, "lib/redmine"))
    File.write(File.join(@dir, "lib/redmica/version.rb"), REDMICA_VERSION_RB)
    File.write(File.join(@dir, "lib/redmine/version.rb"), REDMINE_VERSION_RB)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_parse_returns_redmica_version
    result = VersionParser.parse(@dir)
    assert_equal "4.1.1", result[:redmica]
  end

  def test_parse_returns_redmine_version
    result = VersionParser.parse(@dir)
    assert_equal "6.1.2", result[:redmine]
  end

  def test_raises_when_file_missing
    FileUtils.rm(File.join(@dir, "lib/redmica/version.rb"))
    assert_raises(RuntimeError) { VersionParser.parse(@dir) }
  end

  def test_raises_when_major_missing
    File.write(File.join(@dir, "lib/redmica/version.rb"), "module RedMica; end")
    assert_raises(RuntimeError) { VersionParser.parse(@dir) }
  end
end
