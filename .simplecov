# frozen_string_literal: true

SimpleCov.start do
  coverage_dir ENV.fetch("SIMPLECOV_COVERAGE_DIR", "coverage")
  track_files "scripts/**/*.rb"
  add_filter "/test/"
end
