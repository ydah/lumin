# frozen_string_literal: true

RSpec.describe Lumin::Cache do
  def build_offense(path, message = "message")
    Lumin::Offense.new(
      path: path,
      location: Astel::Location.point(offset: 0, line: 1, column: 0),
      rule_name: "Test/Rule",
      message: message
    )
  end

  def read_manifest(directory)
    JSON.parse(File.binread(File.join(directory, described_class::MANIFEST)))
  end

  def load_manifest(directory)
    Lumin::CacheManifest.load(File.join(directory, described_class::MANIFEST))
  end

  def create_symlink_or_skip(target, link)
    File.symlink(target, link)
  rescue NotImplementedError, Errno::EACCES, Errno::EPERM => error
    skip "symlink creation is unavailable: #{error.class}"
  rescue SystemCallError => error
    raise unless defined?(Errno::ENOTSUP) && error.is_a?(Errno::ENOTSUP)

    skip "symlink creation is unavailable: #{error.class}"
  end

  it "round trips offenses and stores identical content once" do
    Dir.mktmpdir do |directory|
      first_path = File.join(directory, "first.rb")
      second_path = File.join(directory, "second.rb")
      File.write(first_path, "source")
      File.write(second_path, "source")
      config = Lumin::Config.from_hash({})
      cache_dir = File.join(directory, "cache")
      cache = described_class.new(config: config, directory: cache_dir)
      offense = build_offense(first_path)
      cache.put(path: first_path, source: "source", offenses: [offense])
      cache.flush

      expect(cache.fetch(second_path, "source").first.path).to eq(second_path)
      expect(cache.fetch(second_path, "changed")).to be_nil
      cache.put(path: second_path, source: "source", offenses: [offense])
      cache.flush

      payload = read_manifest(cache_dir)
      expect(payload.fetch("paths").size).to eq(2)
      expect(payload.fetch("offenses").size).to eq(1)
      expect(Dir.children(cache_dir)).to contain_exactly("manifest", "manifest.lock")

      reloaded = described_class.new(config: config, directory: cache_dir)
      expect(reloaded.fetch(first_path)).to eq([offense])
      expect(reloaded.fetch(second_path).first.path).to eq(second_path)
    end
  end

  it "changes keys with configuration and clears data under the cache lock" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "cache")
      first = described_class.new(config: Lumin::Config.from_hash({}), directory: cache_dir)
      second = described_class.new(
        config: Lumin::Config.from_hash("rules" => { "Style/LineLength" => { "max" => 80 } }),
        directory: cache_dir
      )

      expect(first.key("source")).not_to eq(second.key("source"))
      source_path = File.join(directory, "source.rb")
      File.write(source_path, "source")
      first.put(path: source_path, source: "source", offenses: [])
      first.flush
      expect(first.clear).to be(true)
      expect(Dir.children(cache_dir)).to contain_exactly("manifest.lock")
    end
  end

  it "removes only Lumin-owned artifacts from a custom cache directory" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "shared")
      source_path = File.join(directory, "source.rb")
      unrelated_file = File.join(cache_dir, "notes.txt")
      unrelated_directory = File.join(cache_dir, "aa")
      legacy_directory = File.join(cache_dir, "ab")
      owned_only_directory = File.join(cache_dir, "cd")
      legacy_file = File.join(legacy_directory, "ab#{'c' * 62}")
      legacy_temporary = File.join(legacy_directory, "ab#{'e' * 62}.123.tmp")
      legacy_note = File.join(legacy_directory, ".DS_Store")
      manifest_temporary = File.join(cache_dir, "manifest.123.tmp")
      FileUtils.mkdir_p(unrelated_directory)
      FileUtils.mkdir_p(legacy_directory)
      FileUtils.mkdir_p(owned_only_directory)
      File.write(source_path, "source\n")
      File.write(unrelated_file, "keep")
      File.write(File.join(unrelated_directory, "project.txt"), "keep")
      File.write(legacy_file, "legacy")
      File.write(legacy_temporary, "legacy temporary")
      File.write(legacy_note, "keep")
      File.write(File.join(owned_only_directory, "cd#{'f' * 62}"), "legacy")
      File.write(manifest_temporary, "temporary")
      cache = described_class.new(config: Lumin::Config.from_hash({}), directory: cache_dir)

      cache.put(path: source_path, source: "source\n", offenses: [])
      cache.flush

      expect(File.read(unrelated_file)).to eq("keep")
      expect(File.read(File.join(unrelated_directory, "project.txt"))).to eq("keep")
      expect(File.exist?(legacy_file)).to be(false)
      expect(File.exist?(legacy_temporary)).to be(false)
      expect(File.read(legacy_note)).to eq("keep")
      expect(File.exist?(owned_only_directory)).to be(false)
      expect(File.exist?(manifest_temporary)).to be(false)

      second_legacy_file = File.join(legacy_directory, "ab#{'d' * 62}")
      File.write(second_legacy_file, "legacy")
      cache.clear

      expect(File.read(unrelated_file)).to eq("keep")
      expect(File.read(File.join(unrelated_directory, "project.txt"))).to eq("keep")
      expect(File.exist?(second_legacy_file)).to be(false)
      expect(File.read(legacy_note)).to eq("keep")
      expect(Dir.children(cache_dir)).to contain_exactly("aa", "ab", "manifest.lock", "notes.txt")
    end
  end

  it "does not follow or remove unrelated symlinks during legacy cleanup" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "cache")
      outside_directory = File.join(directory, "outside")
      source_path = File.join(directory, "source.rb")
      legacy_link = File.join(cache_dir, "ab")
      victim = File.join(outside_directory, "ab#{'c' * 62}")
      temporary_target = File.join(directory, "temporary-target")
      temporary_link = File.join(cache_dir, "manifest.123.tmp")
      FileUtils.mkdir_p(cache_dir)
      FileUtils.mkdir_p(outside_directory)
      File.write(source_path, "source\n")
      File.write(victim, "keep")
      File.write(temporary_target, "keep")
      create_symlink_or_skip(outside_directory, legacy_link)
      create_symlink_or_skip(temporary_target, temporary_link)
      cache = described_class.new(config: Lumin::Config.from_hash({}), directory: cache_dir)

      cache.put(path: source_path, source: "source\n", offenses: [])
      cache.flush

      expect(File.symlink?(legacy_link)).to be(true)
      expect(File.read(victim)).to eq("keep")
      expect(File.symlink?(temporary_link)).to be(true)
      expect(File.read(temporary_target)).to eq("keep")

      cache.clear

      expect(File.symlink?(legacy_link)).to be(true)
      expect(File.read(victim)).to eq("keep")
      expect(File.symlink?(temporary_link)).to be(true)
      expect(File.read(temporary_target)).to eq("keep")
    end
  end

  it "invalidates path entries when file contents or configuration change" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "source.rb")
      cache_dir = File.join(directory, "cache")
      File.write(path, "one\n")
      first_config = Lumin::Config.from_hash({})
      first = described_class.new(config: first_config, directory: cache_dir)
      first.put(path: path, source: "one\n", offenses: [])
      first.flush

      File.write(path, "two and changed\n")
      expect(described_class.new(config: first_config, directory: cache_dir).fetch(path)).to be_nil

      File.write(path, "one\n")
      changed_config = Lumin::Config.from_hash("rules" => { "Style/LineLength" => { "max" => 80 } })
      expect(described_class.new(config: changed_config, directory: cache_dir).fetch(path)).to be_nil
    end
  end

  it "never deserializes old or corrupt payloads and replaces them only after a store" do
    [Marshal.dump({ "legacy" => true }), "not JSON"].each_with_index do |payload, index|
      Dir.mktmpdir do |directory|
        path = File.join(directory, "source_#{index}.rb")
        cache_dir = File.join(directory, "cache")
        manifest_path = File.join(cache_dir, described_class::MANIFEST)
        File.write(path, "source\n")
        FileUtils.mkdir_p(cache_dir)
        File.binwrite(manifest_path, payload)
        cache = described_class.new(config: Lumin::Config.from_hash({}), directory: cache_dir)

        expect(cache.fetch(path)).to be_nil
        expect(cache.flush).to be(false)
        expect(File.binread(manifest_path)).to eq(payload)

        cache.put(path: path, source: "source\n", offenses: [])
        expect(cache.flush).to be(true)
        expect(read_manifest(cache_dir).fetch("version")).to eq(described_class::MANIFEST_VERSION)
      end
    end
  end

  it "does not treat or overwrite an unknown manifest version without a store" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "source.rb")
      cache_dir = File.join(directory, "cache")
      manifest_path = File.join(cache_dir, described_class::MANIFEST)
      File.write(path, "source\n")
      FileUtils.mkdir_p(cache_dir)
      payload = JSON.generate("version" => described_class::MANIFEST_VERSION + 1, "future" => true)
      File.binwrite(manifest_path, payload)
      cache = described_class.new(config: Lumin::Config.from_hash({}), directory: cache_dir)

      expect(cache.fetch(path)).to be_nil
      expect(cache.flush).to be(false)
      expect(File.binread(manifest_path)).to eq(payload)
    end
  end

  it "drops NUL-containing path keys and can replace the malformed manifest" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "cache")
      first_path = File.join(directory, "first.rb")
      second_path = File.join(directory, "second.rb")
      File.write(first_path, "first\n")
      File.write(second_path, "second\n")
      config = Lumin::Config.from_hash({})
      first = described_class.new(config: config, directory: cache_dir)
      first.put(path: first_path, source: "first\n", offenses: [])
      first.flush
      payload = read_manifest(cache_dir)
      malformed_path = payload.fetch("paths").first.dup
      malformed_path["path"] = {
        "bytes" => ["bad\0path"].pack("m0"),
        "encoding" => "UTF-8"
      }
      payload.fetch("paths") << malformed_path
      File.binwrite(File.join(cache_dir, described_class::MANIFEST), JSON.generate(payload))

      second = described_class.new(config: config, directory: cache_dir)
      second.put(path: second_path, source: "second\n", offenses: [])

      expect(second.flush).to be(true)
      expect(load_manifest(cache_dir).paths.keys).to contain_exactly(
        File.expand_path(first_path), File.expand_path(second_path)
      )
      expect(second.send(:current_fingerprint?, "bad\0path", [])).to be(false)
    end
  end

  it "drops invalidly encoded JSON strings and replaces the manifest on flush" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "cache")
      first_path = File.join(directory, "first.rb")
      second_path = File.join(directory, "second.rb")
      File.write(first_path, "first\n")
      File.write(second_path, "second\n")
      config = Lumin::Config.from_hash({})
      first = described_class.new(config: config, directory: cache_dir)
      first.put(
        path: first_path,
        source: "first\n",
        offenses: [build_offense(first_path)]
      )
      first.flush
      payload = read_manifest(cache_dir)
      payload.fetch("paths").first.fetch("path")["bytes"] = "INVALID_PATH_BYTES"
      payload.fetch("offenses").values.first.first.fetch("message")["bytes"] = "INVALID_MESSAGE_BYTES"
      serialized = JSON.generate(payload).b
      serialized.sub!("INVALID_PATH_BYTES".b, "\xFF".b)
      serialized.sub!("INVALID_MESSAGE_BYTES".b, "\xFE".b)
      File.binwrite(File.join(cache_dir, described_class::MANIFEST), serialized)

      second = described_class.new(config: config, directory: cache_dir)
      second.put(path: second_path, source: "second\n", offenses: [])

      expect { second.flush }.not_to raise_error
      expect(load_manifest(cache_dir).paths.keys).to eq([File.expand_path(second_path)])
    end
  end

  it "drops strings with unresolved encodings and recovers on the next flush" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "cache")
      first_path = File.join(directory, "first.rb")
      second_path = File.join(directory, "second.rb")
      File.write(first_path, "first\n")
      File.write(second_path, "second\n")
      config = Lumin::Config.from_hash({})
      first = described_class.new(config: config, directory: cache_dir)
      first.put(path: first_path, source: "first\n", offenses: [build_offense(first_path)])
      first.flush
      payload = read_manifest(cache_dir)
      payload.fetch("offenses").values.first.first.fetch("message")["encoding"] = "internal"
      File.binwrite(File.join(cache_dir, described_class::MANIFEST), JSON.generate(payload))

      second = described_class.new(config: config, directory: cache_dir)
      second.put(path: second_path, source: "second\n", offenses: [])

      expect { second.flush }.not_to raise_error
      expect(load_manifest(cache_dir).paths.keys).to eq([File.expand_path(second_path)])
    end
  end

  it "fails closed when decoding a manifest raises an unexpected error" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "cache")
      source_path = File.join(directory, "source.rb")
      File.write(source_path, "source\n")
      cache = described_class.new(config: Lumin::Config.from_hash({}), directory: cache_dir)
      cache.put(path: source_path, source: "source\n", offenses: [build_offense(source_path)])
      cache.flush
      allow(Astel::Location).to receive(:new).and_raise(TypeError, "decoder failure")

      expect(load_manifest(cache_dir)).to eq(Lumin::CacheManifest.empty)
    end
  end

  it "merges pending updates from concurrent cache instances" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "cache")
      first_path = File.join(directory, "first.rb")
      second_path = File.join(directory, "second.rb")
      File.write(first_path, "first\n")
      File.write(second_path, "second\n")
      config = Lumin::Config.from_hash({})
      first = described_class.new(config: config, directory: cache_dir)
      second = described_class.new(config: config, directory: cache_dir)
      expect(first.fetch(first_path)).to be_nil
      expect(second.fetch(second_path)).to be_nil

      first.put(path: first_path, source: "first\n", offenses: [build_offense(first_path, "first")])
      second.put(path: second_path, source: "second\n", offenses: [build_offense(second_path, "second")])
      first.flush
      second.flush

      reloaded = described_class.new(config: config, directory: cache_dir)
      expect(reloaded.fetch(first_path).first.message).to eq("first")
      expect(reloaded.fetch(second_path).first.message).to eq("second")
      expect(read_manifest(cache_dir).fetch("paths").size).to eq(2)
    end
  end

  it "keeps a newer same-path update when an older pending snapshot flushes last" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "cache")
      path = File.join(directory, "source.rb")
      config = Lumin::Config.from_hash({})
      older = described_class.new(config: config, directory: cache_dir)
      newer = described_class.new(config: config, directory: cache_dir)
      File.write(path, "old\n")
      older.put(
        path: path,
        source: "old\n",
        offenses: [build_offense(path, "old")],
        fingerprint: Lumin::SourceSnapshot.fingerprint(path)
      )
      File.write(path, "new and longer\n")
      newer.put(
        path: path,
        source: "new and longer\n",
        offenses: [build_offense(path, "new")],
        fingerprint: Lumin::SourceSnapshot.fingerprint(path)
      )

      newer.flush
      older.flush

      reloaded = described_class.new(config: config, directory: cache_dir)
      expect(reloaded.fetch(path).first.message).to eq("new")
      expect(read_manifest(cache_dir).fetch("offenses").size).to eq(1)
    end
  end

  it "compacts changed and deleted paths with their unreferenced contents" do
    Dir.mktmpdir do |directory|
      cache_dir = File.join(directory, "cache")
      path = File.join(directory, "source.rb")
      deleted_path = File.join(directory, "deleted.rb")
      config = Lumin::Config.from_hash({})
      cache = described_class.new(config: config, directory: cache_dir)
      File.write(deleted_path, "deleted\n")
      cache.put(path: deleted_path, source: "deleted\n", offenses: [build_offense(deleted_path)])

      3.times do |index|
        source = "version #{index} #{'x' * index}\n"
        File.write(path, source)
        cache.put(path: path, source: source, offenses: [build_offense(path, source)])
        cache.flush
      end
      File.delete(deleted_path)
      source = "final version with a distinct size\n"
      File.write(path, source)
      cache.put(path: path, source: source, offenses: [build_offense(path, source)])
      cache.flush

      payload = read_manifest(cache_dir)
      expect(load_manifest(cache_dir).paths.keys).to eq([File.expand_path(path)])
      expect(payload.fetch("offenses").size).to eq(1)
    end
  end
end
