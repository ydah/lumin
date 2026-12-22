# frozen_string_literal: true

RSpec.describe Lumin::Autocorrector do
  module CorrectionRules
    class First < Lumin::Rule
      on_new_source do |source|
        next if source.source.include?("# first")

        add_offense(source.bof, message: "first") do |rewriter|
          rewriter.replace(0...source.source.bytesize, "# first\n#{source.source}")
        end
      end
    end

    class Second < Lumin::Rule
      on_new_source do |source|
        next if source.source.include?("# second")

        add_offense(source.bof, message: "second") do |rewriter|
          rewriter.replace(0...source.source.bytesize, "# second\n#{source.source}")
        end
      end
    end

    class Unsafe < Lumin::Rule
      safe false

      on_new_source do |source|
        next if source.source.include?("# unsafe")

        add_offense(source.bof, message: "unsafe") { |rewriter| rewriter.insert_before(source.bof, "# unsafe\n") }
      end
    end
  end

  Lumin::Registry.reset!
  Lumin::Registry.register(Lumin::Rules::Style::FrozenStringLiteral)
  Lumin::Registry.register(Lumin::Rules::Style::LineLength)
  Lumin::Registry.register(Lumin::Rules::Lint::NoMethodMissing)

  def registry_for(*classes)
    rules = classes.to_h { |rule_class| [Lumin::Registry.name_for(rule_class), rule_class] }
    Class.new do
      define_singleton_method(:all) { rules }
    end
  end

  def correction_config
    Lumin::Config.from_hash(
      "rules" => {
        "Style/LineLength" => { "enabled" => false },
        "Lint/NoMethodMissing" => { "enabled" => false }
      }
    )
  end

  it "writes a parseable correction and reaches zero offenses" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "sample.rb")
      File.write(path, "value = 'text'\n")
      worker = Lumin::Worker.new(config: correction_config)

      result = described_class.new(worker).call(path)

      expect(result.corrected).to be(true)
      expect(result.offenses).to be_empty
      expect(File.read(path)).to start_with("# frozen_string_literal: true")
      expect(result.content_digest).to eq(Digest::SHA256.file(path).hexdigest)
      expect(result.fingerprint).to eq(Lumin::SourceSnapshot.fingerprint(path))
      expect(Astel::SourceFile.parse(path: path)).to be_valid
    end
  end

  it "prints a unified diff without changing the file in dry-run mode" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "sample.rb")
      File.write(path, "value = 1\n")
      worker = Lumin::Worker.new(config: correction_config)

      result = described_class.new(worker).call(path, dry_run: true)

      expect(result.diff).to include("--- #{path}", "+# frozen_string_literal: true")
      expect(File.read(path)).to eq("value = 1\n")
    end
  end

  it "resolves conflicting corrections by linting the rewritten source again" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "sample.rb")
      File.write(path, "value = 1\n")
      registry = registry_for(CorrectionRules::First, CorrectionRules::Second)
      config = Lumin::Config.from_hash({}, registry: registry)
      worker = Lumin::Worker.new(config: config, registry: registry)

      result = described_class.new(worker).call(path)

      expect(result.offenses).to be_empty
      expect(result.warnings).to include(/skipped conflicting correction/)
      expect(File.read(path)).to include("# first", "# second")
    end
  end

  it "applies unsafe corrections only when requested" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "sample.rb")
      File.write(path, "value = 1\n")
      registry = registry_for(CorrectionRules::Unsafe)
      config = Lumin::Config.from_hash({}, registry: registry)
      worker = Lumin::Worker.new(config: config, registry: registry)

      safe_result = described_class.new(worker).call(path)
      unsafe_result = described_class.new(worker).call(path, unsafe: true)

      expect(safe_result.corrected).to be(false)
      expect(unsafe_result.corrected).to be(true)
      expect(File.read(path)).to start_with("# unsafe")
    end
  end
end
