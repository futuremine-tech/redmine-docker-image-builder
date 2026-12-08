# frozen_string_literal: true

require "minitest/autorun"
require_relative "../scripts/lib/fetcher"

class TestFetcher < Minitest::Test
  def test_clone_success
    dest = "/tmp/redmica_v4.1.1"
    Fetcher.stub(:system, true) do
      FileUtils.stub(:rm_rf, nil) do
        result = nil
        Dir.stub(:tmpdir, "/tmp") do
          result = Fetcher.clone("v4.1.1")
        end
        assert_equal dest, result
      end
    end
  end

  def test_clone_raises_on_failure
    Fetcher.stub(:system, false) do
      FileUtils.stub(:rm_rf, nil) do
        Dir.stub(:tmpdir, "/tmp") do
          assert_raises(RuntimeError) { Fetcher.clone("v4.1.1") }
        end
      end
    end
  end
end
