# frozen_string_literal: true

RSpec.describe Lumin::Config do
  it "loads defaults and computes a stable digest independent of key order" do
    first = described_class.from_hash("target_ruby" => "3.4", "exclude" => ["tmp/**/*"])
    second = described_class.from_hash("exclude" => ["tmp/**/*"], "target_ruby" => "3.4")

    expect(first.target_ruby).to eq("3.4")
    expect(first.digest).to eq(second.digest)
  end

  it "deeply inherits configuration from paths" do
    Dir.mktmpdir do |directory|
      base = File.join(directory, "base.yml")
      child = File.join(directory, "child.yml")
      File.write(base, <<~YAML)
        rules:
          Style/LineLength:
            max: 90
      YAML
      File.write(child, <<~YAML)
        inherit_from: base.yml
        rules:
          Style/LineLength:
            autocorrect: false
      YAML

      config = described_class.load(child)

      expect(config.rule_config("Style/LineLength")).to include(max: 90, autocorrect: false)
    end
  end

  it "loads inherited configuration exposed by a gem" do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, ".lumin.yml"), <<~YAML)
        rules:
          Style/LineLength:
            max: 88
      YAML
      gem_spec = instance_double(Gem::Specification, full_gem_path: directory)
      allow(Gem::Specification).to receive(:find_by_name).with("lumin-config-example").and_return(gem_spec)
      root = File.join(directory, "root.yml")
      File.write(root, "inherit_from: lumin-config-example\n")

      expect(described_class.load(root).rule_config("Style/LineLength")[:max]).to eq(88)
    end
  end

  it "applies defaults after merging every inherited configuration" do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "first.yml"), "include:\n  - one/**/*.rb\n")
      File.write(File.join(directory, "second.yml"), "exclude:\n  - tmp/**/*\n")
      root = File.join(directory, "root.yml")
      File.write(root, "inherit_from:\n  - first.yml\n  - second.yml\n")

      config = described_class.load(root)

      expect(config.include_patterns).to eq(["one/**/*.rb"])
      expect(config.exclude_patterns).to eq(["tmp/**/*"])
    end
  end

  it "rejects unknown keys, nested settings, and inheritance cycles" do
    expect { described_class.from_hash("incldue" => []) }
      .to raise_error(Lumin::Config::ConfigError, /unknown configuration key/)
    expect { described_class.from_hash("rules" => { "Style/LineLength" => { "max" => { "bad" => 1 } } }) }
      .to raise_error(Lumin::Config::ConfigError, /scalar values/)

    Dir.mktmpdir do |directory|
      path = File.join(directory, "cycle.yml")
      File.write(path, "inherit_from: cycle.yml\n")
      expect { described_class.load(path) }.to raise_error(Lumin::Config::ConfigError, /cycle/)
    end
  end

  it "suggests a built-in rule for a misspelling" do
    expect { described_class.from_hash("rules" => { "Style/LineLenght" => {} }) }
      .to raise_error(Lumin::Config::ConfigError, /did you mean Style\/LineLength/)
  end

  it "rejects invalid control values and rule-specific parameter types" do
    expect do
      described_class.from_hash("rules" => { "Style/LineLength" => { "enabled" => "false" } })
    end.to raise_error(Lumin::Config::ConfigError, /enabled must be true or false/)
    expect do
      described_class.from_hash("rules" => { "Style/LineLength" => { "max" => "120" } })
    end.to raise_error(Lumin::Config::ConfigError, /max must be a Integer/)
    expect do
      described_class.from_hash("rules" => { "Style/LineLength" => { "max" => 0 } })
    end.to raise_error(Lumin::Config::ConfigError, /greater than zero/)
  end

  it "validates target Ruby versions through Prism" do
    expect(described_class.from_hash("target_ruby" => "3.4").target_ruby).to eq("3.4")
    expect { described_class.from_hash("target_ruby" => "3.2") }
      .to raise_error(Lumin::Config::ConfigError, /3.3 or newer/)
    expect { described_class.from_hash("target_ruby" => "future") }
      .to raise_error(Lumin::Config::ConfigError, /unsupported target_ruby/)
  end
end
