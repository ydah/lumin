# frozen_string_literal: true

source "https://rubygems.org"

gemspec
gem "astel", path: "../astel" if File.directory?(File.expand_path("../astel", __dir__))
gem "prism", ENV.fetch("PRISM_VERSION") if ENV["PRISM_VERSION"]

gem "irb"
gem "benchmark"
gem "rake", "~> 13.0"
gem "rspec", "~> 3.0"
