# frozen_string_literal: true

if ENV["COVERAGE"]
  require "bundler/setup"
  require "simplecov"
end

require "minitest/autorun"

Dir[File.join(__dir__, "test_*.rb")].sort.each { |f| load f }
