# frozen_string_literal: true

RSpec.describe Lumin::ParallelExecutor do
  let(:config) do
    Lumin::Config.from_hash(
      "rules" => {
        "Style/FrozenStringLiteral" => { "enabled" => false },
        "Style/LineLength" => { "enabled" => false }
      }
    )
  end

  def ruby_files(directory, count = 4)
    count.times.map do |index|
      path = File.join(directory, "file_#{index}.rb")
      File.write(path, "def method_missing(name); end\n")
      path
    end
  end

  it "uses the thread fallback when fork is unavailable" do
    Dir.mktmpdir do |directory|
      files = ruby_files(directory)
      expected = Lumin::Worker.new(config: config).call(files.first).offenses.first.rule_name
      allow(Process).to receive(:respond_to?).and_call_original
      allow(Process).to receive(:respond_to?).with(:fork).and_return(false)

      results = described_class.new(config: config, registry: Lumin::Registry, count: 2).call(files)

      expect(results.flat_map(&:offenses).map(&:rule_name)).to eq(Array.new(4, expected))
    end
  end

  it "turns abrupt worker exits into file results and continues" do
    skip "fork is unavailable" unless Process.respond_to?(:fork)

    crashing_worker = Class.new do
      def initialize(config:, registry:); end

      def call(_path, **_options)
        exit! 7
      end
    end

    Dir.mktmpdir do |directory|
      files = ruby_files(directory, 3)
      results = described_class.new(
        config: config,
        registry: Lumin::Registry,
        count: 2,
        worker_class: crashing_worker
      ).call(files)

      expect(results.map(&:path)).to match_array(files)
      expect(results.map(&:error)).to all(start_with("worker process ended"))
      expect(results.map(&:content_digest)).to all(be_nil)
      expect(results.map(&:fingerprint)).to all(be_nil)
    end
  end
end
