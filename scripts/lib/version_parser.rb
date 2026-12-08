# frozen_string_literal: true

module VersionParser
  def self.parse(src_dir)
    redmica = parse_version_file(File.join(src_dir, "lib/redmica/version.rb"))
    redmine = parse_version_file(File.join(src_dir, "lib/redmine/version.rb"))
    { redmica: redmica, redmine: redmine }
  end

  def self.parse_version_file(path)
    raise "バージョンファイルが見つかりません: #{path}" unless File.exist?(path)

    content = File.read(path)
    major = extract_const(content, "MAJOR", path)
    minor = extract_const(content, "MINOR", path)
    tiny  = extract_const(content, "TINY",  path)

    "#{major}.#{minor}.#{tiny}"
  end

  def self.extract_const(content, name, path)
    m = content.match(/^\s*#{name}\s*=\s*(\d+)/)
    raise "#{name} が取得できません: #{path}" unless m

    m[1]
  end
  private_class_method :extract_const, :parse_version_file
end
