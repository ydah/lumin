# frozen_string_literal: true

require "open3"
require "rbconfig"

RSpec.describe Lumin::CLI do
  LIBRARY_PATH = File.expand_path("../lib", __dir__)

  def invoke(arguments)
    stdout = StringIO.new
    stderr = StringIO.new
    status = described_class.start(arguments, stdout: stdout, stderr: stderr)
    [status, stdout.string, stderr.string]
  end

  it "returns 1 for offenses and 0 after fixing them" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "sample.rb")
      config = File.join(directory, ".lumin.yml")
      File.write(path, "value = 1\n")
      File.write(config, <<~YAML)
        rules:
          Style/LineLength:
            enabled: false
          Lint/NoMethodMissing:
            enabled: false
      YAML

      status, output, = invoke(["--config", config, "--no-cache", "--no-parallel", path])
      fixed_status, = invoke(["--config", config, "--no-cache", "--no-parallel", "--fix", path])

      expect(status).to eq(1)
      expect(output).to include("Style/FrozenStringLiteral")
      expect(fixed_status).to eq(0)
    end
  end

  it "supports help, version, JSON, and configuration errors" do
    expect(invoke(["--help"]).first).to eq(0)
    expect(invoke(["--version"]).at(1)).to eq("0.1.0\n")
    expect(invoke(["--format", "invalid"]).first).to eq(2)
    expect(invoke(["--dry-run"]).first).to eq(2)
  end

  it "uses the CPU count for bare --parallel without consuming the path" do
    cli = described_class.new(stdout: StringIO.new, stderr: StringIO.new)
    options = cli.send(:default_options)
    arguments = ["--parallel", "sample.rb"]
    allow(Etc).to receive(:nprocessors).and_return(6)

    cli.send(:option_parser, options).parse!(arguments)

    expect(options[:parallel]).to eq(6)
    expect(arguments).to eq(["sample.rb"])
  end

  it "prints only a diff in dry-run mode even when offenses remain" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "sample.rb")
      config = File.join(directory, ".lumin.yml")
      original = "value = 'a long value'\n"
      File.write(path, original)
      File.write(config, <<~YAML)
        rules:
          Style/LineLength:
            max: 5
          Lint/NoMethodMissing:
            enabled: false
      YAML

      status, output, = invoke(["--config", config, "--no-cache", "--no-parallel", "--fix", "--dry-run", path])

      expect(status).to eq(1)
      expect(output).to include("--- #{path}", "+# frozen_string_literal: true")
      expect(output).not_to include("Style/FrozenStringLiteral", "Style/LineLength")
      expect(File.read(path)).to eq(original)
    end
  end

  it "handles help, version, and parse errors without loading the lint runtime" do
    script = <<~'RUBY'
      initial_features = $LOADED_FEATURES.dup
      require "lumin/cli"
      status = Lumin::CLI.start(ARGV, stdout: File.open(File::NULL, "w"), stderr: File.open(File::NULL, "w"))
      loaded_features = $LOADED_FEATURES - initial_features
      puts status
      puts "ASTEL_LOADED=#{loaded_features.any? { |feature| feature.include?("/astel/") }}"
      puts loaded_features.grep(%r{/lumin(?:/|\.rb)}).sort
    RUBY

    {
      ["--help"] => 0,
      ["--version"] => 0,
      ["--unknown"] => 2
    }.each do |arguments, expected_status|
      output, error, process = Open3.capture3(
        RbConfig.ruby, "-I", LIBRARY_PATH, "-e", script, "--", *arguments
      )

      expect(process).to be_success
      expect(error).to be_empty
      expect(output.lines.first.to_i).to eq(expected_status)
      expect(output).to include("ASTEL_LOADED=false")
      expect(output).to include("/lumin/cli.rb")
      expect(output).not_to include(
        "/lumin.rb", "/lumin/runner.rb", "/lumin/cache.rb", "/lumin/formatters/", "/astel"
      )
    end
  end

  it "loads only the selected formatter in a clean process" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "sample.rb")
      config = File.join(directory, "missing.yml")
      File.write(path, "def method_missing(name); end\n")
      script = <<~'RUBY'
        require "lumin/cli"
        status = Lumin::CLI.start(
          ["--config", ARGV[0], "--no-cache", "--no-parallel", "--format", ARGV[2], ARGV[1]]
        )
        warn "STATUS=#{status}"
        deferred = $LOADED_FEATURES.any? { |feature| feature.match?(%r{/lumin/(?:cache|cache_manifest|autocorrector)\.rb}) }
        warn "DEFERRED_RUNTIME_LOADED=#{deferred}"
        $LOADED_FEATURES.grep(%r{/lumin/formatters/}).sort.each { |feature| warn feature }
      RUBY

      %w[text json github].each do |format|
        output, error, process = Open3.capture3(
          RbConfig.ruby, "-I", LIBRARY_PATH, "-e", script, config, path, format
        )

        expect(process).to be_success
        expect(error).to include(
          "STATUS=1", "DEFERRED_RUNTIME_LOADED=false", "/lumin/formatters/#{format}.rb"
        )
        expect(error.scan(%r{/lumin/formatters/\w+\.rb})).to contain_exactly(
          "/lumin/formatters/#{format}.rb"
        )
        expect(output).not_to be_empty
      end
    end
  end

  it "preserves the public API and built-in registration in a clean process" do
    script = <<~'RUBY'
      require "lumin"
      class DirectCleanProcessPlugin < Lumin::Rule; end
      module CleanProcessPlugin
        class Example < Lumin::Rule; end
      end
      Lumin.register_plugin(CleanProcessPlugin)
      names = Lumin::Registry.all.keys
      expected = %w[
        Style/FrozenStringLiteral
        Style/LineLength
        Lint/NoMethodMissing
        DirectCleanProcessPlugin
        CleanProcessPlugin/Example
      ]
      abort "registration order changed: #{names.inspect}" unless names == expected
      expected_constants = %i[Offense Registry Rule Config Cache Autocorrector Worker Runner CLI]
      abort "missing constants" unless expected_constants.all? { |name| Lumin.const_defined?(name, false) }
      abort "formatter API changed" unless Lumin::CLI::FORMATTERS.fetch("text") == Lumin::Formatters::Text
    RUBY

    _output, error, process = Open3.capture3(RbConfig.ruby, "-I", LIBRARY_PATH, "-e", script)

    expect(process).to be_success
    expect(error).to be_empty
  end
end
