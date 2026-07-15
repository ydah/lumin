# frozen_string_literal: true

RSpec.describe Lumin::Runner do
  let(:config) do
    Lumin::Config.from_hash(
      "rules" => {
        "Style/FrozenStringLiteral" => { "enabled" => false },
        "Style/LineLength" => { "max" => 20 }
      }
    )
  end

  it "returns the same offense set in serial and process-parallel modes" do
    Dir.mktmpdir do |directory|
      paths = 4.times.map do |index|
        path = File.join(directory, "file_#{index}.rb")
        File.write(path, "def method_missing(name); #{'x' * 25}; end\n")
        path
      end

      serial = described_class.new(config: config, parallel: false, cache: false).run(paths)
      parallel = described_class.new(config: config, parallel: 2, cache: false).run(paths)

      expect(parallel.errors).to be_empty
      expect(parallel.offenses).to eq(serial.offenses)
    end
  end

  it "preserves serial results across generated source sets" do
    random = Random.new(48_271)
    Dir.mktmpdir do |directory|
      10.times do
        paths = 4.times.map do |index|
          path = File.join(directory, "generated_#{index}.rb")
          method_name = random.rand(2).zero? ? "method_missing" : "value_#{random.rand(100)}"
          width = random.rand(5..40)
          File.write(path, "def #{method_name}(name); #{'x' * width}; end\n")
          path
        end
        serial = described_class.new(config: config, parallel: false, cache: false).run(paths).offenses
        parallel = described_class.new(config: config, parallel: 2, cache: false).run(paths).offenses
        expect(parallel).to eq(serial)
      end
    end
  end

  it "uses cached results on a second run" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "cache")
      path = File.join(directory, "sample.rb")
      File.write(path, "def method_missing(name); end\n")
      runner = described_class.new(config: config, parallel: false, cache_dir: cache_dir)
      first = runner.run([path])

      expect_any_instance_of(Lumin::Worker).not_to receive(:call)
      cache = runner.instance_variable_get(:@cache)
      expect(cache).not_to receive(:put)
      second = described_class.new(config: config, parallel: false, cache_dir: cache_dir).run([path])

      expect(second.offenses).to eq(first.offenses)
    end
  end

  it "caches syntax errors" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "cache")
      path = File.join(directory, "broken.rb")
      File.write(path, "def broken(")
      first = described_class.new(config: config, parallel: false, cache_dir: cache_dir).run([path])

      expect(first.offenses.map(&:rule_name)).to all(eq("Lint/Syntax"))
      expect_any_instance_of(Lumin::Worker).not_to receive(:call)
      second = described_class.new(config: config, parallel: false, cache_dir: cache_dir).run([path])

      expect(second.offenses).to eq(first.offenses)
    end
  end

  it "caches the final source after autocorrection" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "cache")
      path = File.join(directory, "corrected.rb")
      File.write(path, "value = 1\n")
      local_config = Lumin::Config.from_hash(
        "rules" => {
          "Style/LineLength" => { "enabled" => false },
          "Lint/NoMethodMissing" => { "enabled" => false }
        }
      )
      first = described_class.new(
        config: local_config, parallel: false, cache_dir: cache_dir
      ).run([path], fix: true)

      expect(first.offenses).to be_empty
      expect(File.read(path)).to start_with("# frozen_string_literal: true")
      expect_any_instance_of(Lumin::Worker).not_to receive(:call)
      second = described_class.new(
        config: local_config, parallel: false, cache_dir: cache_dir
      ).run([path])

      expect(second.offenses).to be_empty
    end
  end

  it "does not overwrite an external edit made during autocorrection" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "changed_during_fix.rb")
      original = "value = 1\n"
      external = "value = :external_edit\n"
      File.write(path, original)
      local_config = Lumin::Config.from_hash(
        "rules" => {
          "Style/LineLength" => { "enabled" => false },
          "Lint/NoMethodMissing" => { "enabled" => false }
        }
      )
      worker = Lumin::Worker.new(config: local_config)
      edited = false
      allow(worker).to receive(:lint_source).and_wrap_original do |lint_source, source|
        offenses = lint_source.call(source)
        unless edited
          File.write(path, external)
          edited = true
        end
        offenses
      end
      allow(Lumin::Worker).to receive(:new).and_return(worker)

      result = described_class.new(config: local_config, parallel: false, cache: false).run(
        [path], fix: true
      )

      expect(File.read(path)).to eq(external)
      expect(result.errors).to contain_exactly(
        include("Lumin::Autocorrector::CorrectionError", "changed during autocorrection")
      )
    end
  end

  it "stores worker digests without rereading source files" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "sample.rb")
      source = "value = 1\n"
      File.write(path, source)
      runner = described_class.new(
        config: config, parallel: false, cache_dir: File.join(directory, "cache")
      )
      cache = runner.instance_variable_get(:@cache)
      digest = Digest::SHA256.hexdigest(source)
      fingerprint = Lumin::SourceSnapshot.fingerprint(path)
      result = Lumin::Worker::FileResult.new(
        path: path,
        offenses: [],
        corrected: false,
        diff: nil,
        warnings: [],
        error: nil,
        content_digest: digest,
        fingerprint: fingerprint
      )
      allow(cache).to receive(:put)

      expect(File).not_to receive(:binread)
      runner.send(:store_results, [result])

      expect(cache).to have_received(:put).with(
        path: path, content_digest: digest, fingerprint: fingerprint, offenses: []
      )
    end
  end

  it "does not cache offenses when a file changes between processing and storing" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "cache")
      path = File.join(directory, "sample.rb")
      File.write(path, "def method_missing(name); end\n")
      result = Lumin::Worker.new(config: config).call(path)
      runner = described_class.new(config: config, parallel: false, cache_dir: cache_dir)

      File.write(path, "value = 'changed after processing'\n")
      cache = runner.instance_variable_get(:@cache)
      runner.send(:store_results, [result])
      cache.flush

      reloaded = Lumin::Cache.new(config: config, directory: cache_dir)
      expect(reloaded.fetch(path)).to be_nil
      expect(reloaded.fetch(path, "def method_missing(name); end\n")).to be_nil
    end
  end

  it "does not fail when cached paths and offense text contain invalid bytes" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "cache")
      path = File.join(directory, "invalid_é.rb").b
      source = "value = 1\n"
      invalid_message = "message \xFE".b.force_encoding(Encoding::UTF_8)
      invalid_rule = "Test/\xFD".b.force_encoding(Encoding::UTF_8)
      invalid_line = "line \xFC".b.force_encoding(Encoding::UTF_8)
      File.binwrite(path, source)
      offense = Lumin::Offense.new(
        path: path,
        location: Astel::Location.point(offset: 0, line: 1, column: 0),
        rule_name: invalid_rule,
        message: invalid_message,
        source_line: invalid_line
      )
      worker_result = Lumin::Worker::FileResult.new(
        path: path,
        offenses: [offense],
        corrected: false,
        diff: nil,
        warnings: [],
        error: nil,
        content_digest: Digest::SHA256.hexdigest(source),
        fingerprint: Lumin::SourceSnapshot.fingerprint(path)
      )
      worker = instance_double(Lumin::Worker, call: worker_result)
      allow(Lumin::Worker).to receive(:new).and_return(worker)

      result = described_class.new(config: config, parallel: false, cache_dir: cache_dir).run([path])

      expect(result.errors).to be_empty
      restored = Lumin::Cache.new(config: config, directory: cache_dir).fetch(path).fetch(0)
      expect(restored.path).to eq(path)
      expect(restored.path.encoding).to eq(path.encoding)
      expect(restored.message.bytes).to eq(invalid_message.bytes)
      expect(restored.message.encoding).to eq(invalid_message.encoding)
      expect(restored.rule_name.bytes).to eq(invalid_rule.bytes)
      expect(restored.rule_name.encoding).to eq(invalid_rule.encoding)
      expect(restored.source_line.bytes).to eq(invalid_line.bytes)
      expect(restored.source_line.encoding).to eq(invalid_line.encoding)
    end
  end

  describe "worker sizing" do
    def runner_for(parallel)
      described_class.new(config: config, parallel: parallel, cache: false)
    end

    def paths_with_sizes(sizes)
      sizes.each_index.map { |index| "file_#{index}.rb" }.tap do |paths|
        allow(File).to receive(:size) { |path| sizes.fetch(paths.index(path)) }
      end
    end

    before do
      allow(Etc).to receive(:nprocessors).and_return(12)
    end

    it "keeps empty and small automatic workloads serial" do
      runner = runner_for(nil)

      expect(runner.send(:worker_count, [])).to eq(1)
      expect(runner.send(:worker_count, paths_with_sizes([128 * 1024, 128 * 1024]))).to eq(1)
    end

    it "scales automatic workers gradually with total input size" do
      runner = runner_for(nil)

      expect(runner.send(:worker_count, paths_with_sizes(Array.new(4, 100 * 1024)))).to eq(4)
      expect(runner.send(:worker_count, paths_with_sizes(Array.new(8, 200 * 1024)))).to eq(8)
      expect(runner.send(:worker_count, paths_with_sizes(Array.new(20, 200 * 1024)))).to eq(12)
    end

    it "uses one worker when the reported CPU count is zero" do
      runner = runner_for(nil)
      allow(Etc).to receive(:nprocessors).and_return(0)

      expect(runner.send(:worker_count, paths_with_sizes(Array.new(4, 100 * 1024)))).to eq(1)
    end

    it "ignores unavailable files when estimating automatic work" do
      runner = runner_for(nil)
      allow(File).to receive(:size).and_raise(Errno::ENOENT)

      expect(runner.send(:worker_count, ["gone.rb", "also_gone.rb"])).to eq(1)
    end

    it "honors an explicit worker count without applying the automatic heuristic" do
      runner = runner_for(4)
      expect(File).not_to receive(:size)

      expect(runner.send(:worker_count, %w[a.rb b.rb c.rb d.rb])).to eq(4)
      expect(runner.send(:worker_count, %w[a.rb b.rb])).to eq(2)
      expect(runner.send(:worker_count, [])).to eq(1)
    end

    it "forces serial execution when parallelism is disabled" do
      runner = runner_for(false)

      expect(runner.send(:worker_count, %w[a.rb b.rb c.rb])).to eq(1)
    end
  end

  it "honors excluded paths when enumerating directories" do
    Dir.mktmpdir do |directory|
      FileUtils.mkdir_p(File.join(directory, "vendor"))
      File.write(File.join(directory, "app.rb"), "value = 1\n")
      File.write(File.join(directory, "vendor", "ignored.rb"), "value = 1\n")
      local_config = Lumin::Config.from_hash("exclude" => ["#{directory}/vendor/**/*"])

      result = described_class.new(config: local_config, parallel: false, cache: false).run([directory])

      expect(result.files).to contain_exactly(File.join(directory, "app.rb"))
    end
  end

  it "applies relative exclusions to absolute directory arguments" do
    Dir.mktmpdir do |directory|
      FileUtils.mkdir_p(File.join(directory, "vendor"))
      included = File.join(directory, "app.rb")
      File.write(included, "value = 1\n")
      File.write(File.join(directory, "vendor", "ignored.rb"), "value = 1\n")

      result = described_class.new(
        config: Lumin::Config.from_hash({}), parallel: false, cache: false
      ).run([directory])

      expect(result.files).to contain_exactly(included)
    end
  end
end
