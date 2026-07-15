# frozen_string_literal: true

require "optparse"

module Lumin
  class CLI
    FORMATTER_FEATURES = {
      "text" => "formatters/text",
      "json" => "formatters/json",
      "github" => "formatters/github"
    }.freeze
    autoload :FORMATTERS, File.expand_path("cli_formatters", __dir__)

    def self.start(argv = ARGV, stdout: $stdout, stderr: $stderr)
      new(stdout: stdout, stderr: stderr).run(argv)
    end

    def initialize(stdout:, stderr:)
      @stdout = stdout
      @stderr = stderr
    end

    def run(argv)
      options = default_options
      arguments = argv.dup
      parser = option_parser(options)
      parser.parse!(arguments)
      if options[:help]
        @stdout.puts(options[:help])
        return 0
      end
      return print_version if options[:version]
      raise OptionParser::InvalidOption, "--dry-run requires --fix" if options[:dry_run] && !options[:fix]

      load_runtime
      execute(options, arguments)
    rescue OptionParser::ParseError, ArgumentError => error
      @stderr.puts("lumin: #{error.message}")
      2
    rescue StandardError => error
      @stderr.puts("lumin: internal error: #{error.class}: #{error.message}")
      2
    end

    private

    def execute(options, arguments)
      config = Config.load(options[:config])
      runner = Runner.new(
        config: config,
        parallel: options[:parallel],
        cache: options[:cache],
        cache_dir: options[:cache_dir]
      )
      if options[:clear_cache]
        runner.clear_cache
        return 0
      end

      result = runner.run(arguments, fix: options[:fix], unsafe: options[:unsafe], dry_run: options[:dry_run])
      result.diffs.each { |diff| @stdout.puts(diff) }
      unless options[:dry_run]
        formatted = formatter(options[:format]).new.format(result.offenses)
        @stdout.puts(formatted) unless formatted.empty?
      end
      result.warnings.each { |warning| @stderr.puts("warning: #{warning}") }
      result.errors.each { |error| @stderr.puts(error) }
      return 2 unless result.errors.empty?

      result.offenses.empty? ? 0 : 1
    rescue Config::ConfigError => error
      @stderr.puts("lumin: #{error.message}")
      2
    end

    def default_options
      {
        config: ".lumin.yml",
        format: "text",
        parallel: nil,
        cache: true,
        cache_dir: nil,
        clear_cache: false,
        fix: false,
        unsafe: false,
        dry_run: false,
        help: nil,
        version: false
      }
    end

    def option_parser(options)
      OptionParser.new do |parser|
        parser.banner = "Usage: lumin [options] [paths...]"
        parser.on("-c", "--config PATH", "configuration file") { |value| options[:config] = value }
        parser.on("-f", "--format NAME", FORMATTER_FEATURES.keys, "output format") do |value|
          options[:format] = value
        end
        parser.on("--parallel[=N]", Integer, "number of worker processes") do |value|
          options[:parallel] = value || processor_count
        end
        parser.on("--no-parallel", "disable parallel execution") { options[:parallel] = false }
        parser.on("--[no-]cache", "enable or disable result cache") { |value| options[:cache] = value }
        parser.on("--cache-dir PATH", "cache directory") { |value| options[:cache_dir] = value }
        parser.on("--clear-cache", "remove cached results") { options[:clear_cache] = true }
        parser.on("--fix", "apply safe corrections") { options[:fix] = true }
        parser.on("--fix-unsafe", "apply safe and unsafe corrections") do
          options[:fix] = true
          options[:unsafe] = true
        end
        parser.on("--dry-run", "show corrections as a unified diff") { options[:dry_run] = true }
        parser.on("-v", "--version", "print the version") { options[:version] = true }
        parser.on("-h", "--help", "show this help") do
          options[:help] = parser.to_s
        end
      end
    end

    def print_version
      require_relative "version"
      @stdout.puts(VERSION)
      0
    end

    def processor_count
      require "etc"
      Etc.nprocessors
    end

    def load_runtime
      require_relative "../lumin"
    end

    def formatter(name)
      require_relative FORMATTER_FEATURES.fetch(name)
      Formatters.const_get(name.capitalize, false)
    end
  end
end
