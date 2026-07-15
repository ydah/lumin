# frozen_string_literal: true

require "open3"
require "tmpdir"

root = File.expand_path("..", __dir__)
rubygems = [Gem.ruby, "-rrubygems/gem_runner", "-e", "Gem::GemRunner.new.run(ARGV)", "--"]

Dir.mktmpdir("lumin-package") do |directory|
  package = File.join(directory, "lumin.gem")
  home = File.join(directory, "gems")
  build = Open3.capture3(*rubygems, "build", File.join(root, "lumin.gemspec"), "--output", package, chdir: root)
  abort(build.fetch(1)) unless build.fetch(2).success?

  install = Open3.capture3(
    *rubygems, "install", "--local", "--ignore-dependencies", "--no-document", "--install-dir", home, package
  )
  abort(install.fetch(1)) unless install.fetch(2).success?

  environment = {
    "GEM_HOME" => home,
    "GEM_PATH" => ([home] + Gem.path).join(File::PATH_SEPARATOR),
    "RUBYOPT" => nil,
    "RUBYLIB" => nil
  }
  executable = File.join(home, "bin", Gem.win_platform? ? "lumin.bat" : "lumin")
  smoke = Open3.capture3(environment, executable, "--version")
  abort(smoke.fetch(1)) unless smoke.fetch(2).success? && smoke.fetch(0).strip == "0.1.0"
end
