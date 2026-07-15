# frozen_string_literal: true

require_relative "lib/lumin/version"

Gem::Specification.new do |spec|
  spec.name = "lumin"
  spec.version = Lumin::VERSION
  spec.authors = ["Yudai Takada"]
  spec.email = ["t.yudai92@gmail.com"]

  spec.summary = "A fast, Prism-native Ruby linter"
  spec.description = "Lumin provides configurable lint rules, parallel execution, caching, and safe autocorrection."
  spec.homepage = "https://rubygems.org/gems/lumin"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"

  spec.metadata["rubygems_mfa_required"] = "true"

  gemspec = File.basename(__FILE__)
  spec.files = IO.popen(%w[git ls-files -z], chdir: __dir__, err: IO::NULL) do |ls|
    ls.readlines("\x0", chomp: true).reject do |f|
      (f == gemspec) ||
        f.start_with?(*%w[bin/ Gemfile .gitignore .rspec spec/ script/ .github/])
    end
  end
  spec.bindir = "exe"
  spec.executables = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = ["lib"]

  spec.add_dependency "astel", "~> 0.1"
end
