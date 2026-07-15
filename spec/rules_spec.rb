# frozen_string_literal: true

RSpec.describe "built-in rules" do
  it "finds and corrects a missing frozen string literal comment" do
    config = { "Style/FrozenStringLiteral" => { "enabled" => true } }

    expect_correction(
      "value = 'text'\n",
      "# frozen_string_literal: true\n\nvalue = 'text'\n",
      rule: "Style/FrozenStringLiteral",
      config: config
    )
  end

  it "places the magic comment after a BOM and a shebang" do
    config = { "Style/FrozenStringLiteral" => { "enabled" => true } }
    bom = "\xEF\xBB\xBFvalue = 1\n".b
    shebang = "#!/usr/bin/env ruby\nvalue = 1\n"

    expect_correction(
      bom,
      "\uFEFF# frozen_string_literal: true\n\nvalue = 1\n",
      rule: "Style/FrozenStringLiteral",
      config: config
    )
    expect_correction(
      shebang,
      "#!/usr/bin/env ruby\n# frozen_string_literal: true\n\nvalue = 1\n",
      rule: "Style/FrozenStringLiteral",
      config: config
    )
  end

  it "places the magic comment correctly for combined BOM and shebang edge cases" do
    config = { "Style/FrozenStringLiteral" => { "enabled" => true } }

    expect_correction(
      "\uFEFF#!/usr/bin/env ruby\nvalue = 1\n",
      "\uFEFF#!/usr/bin/env ruby\n# frozen_string_literal: true\n\nvalue = 1\n",
      rule: "Style/FrozenStringLiteral",
      config: config
    )
    expect_correction(
      "#!/usr/bin/env ruby\r\nvalue = 1\r\n",
      "#!/usr/bin/env ruby\r\n# frozen_string_literal: true\n\nvalue = 1\r\n",
      rule: "Style/FrozenStringLiteral",
      config: config
    )
    expect_correction(
      "#!/usr/bin/env ruby",
      "# frozen_string_literal: true\n\n#!/usr/bin/env ruby",
      rule: "Style/FrozenStringLiteral",
      config: config
    )
    expect_correction(
      "\uFEFF#!/usr/bin/env ruby",
      "\uFEFF# frozen_string_literal: true\n\n#!/usr/bin/env ruby",
      rule: "Style/FrozenStringLiteral",
      config: config
    )
  end

  it "recognizes the magic comment only on either of the first two lines" do
    config = { "Style/FrozenStringLiteral" => { "enabled" => true } }
    accepted = [
      "# frozen_string_literal: true\nvalue = 1\n",
      "#!/usr/bin/env ruby\n# frozen_string_literal : true\nvalue = 1\n",
      "\uFEFF#\tfrozen_string_literal:\ttrue\r\nvalue = 1\n",
      "#!/usr/bin/env ruby\n\uFEFF# frozen_string_literal: true\n"
    ]

    accepted.each do |source|
      expect(lint(source, config: config, enabled_rules: ["Style/FrozenStringLiteral"]))
        .to be_empty
    end

    rejected = [
      "first\nsecond\n# frozen_string_literal: true\n",
      "# frozen_string_literal: trueé\n",
      "# frozen_string_literal: true日\n"
    ]
    rejected.each do |source|
      offenses = lint(
        source,
        config: config,
        enabled_rules: ["Style/FrozenStringLiteral"]
      )
      expect(offenses.map(&:rule_name)).to include("Style/FrozenStringLiteral")
    end
  end

  it "recognizes magic comments in non-UTF-8 Ruby source" do
    ["ISO-8859-1", "Windows-31J"].each do |encoding|
      source = "# frozen_string_literal: true\n# encoding: #{encoding}\nvalue = 1\n".b

      Dir.mktmpdir do |directory|
        path = File.join(directory, "encoded.rb")
        File.binwrite(path, source)
        config = Lumin::Config.from_hash(
          "rules" => {
            "Style/FrozenStringLiteral" => { "enabled" => true },
            "Style/LineLength" => { "enabled" => false },
            "Lint/NoMethodMissing" => { "enabled" => false }
          }
        )

        result = Lumin::Worker.new(config: config).call(path)

        expect(result.error).to be_nil
        expect(result.offenses).to be_empty
      end
    end
  end

  it "short-circuits a magic comment before later invalid bytes" do
    source = "# frozen_string_literal: true\n# bad \xFF\n".b

    Dir.mktmpdir do |directory|
      path = File.join(directory, "invalid-after-comment.rb")
      File.binwrite(path, source)
      config = Lumin::Config.from_hash(
        "rules" => {
          "Style/FrozenStringLiteral" => { "enabled" => true },
          "Style/LineLength" => { "enabled" => false },
          "Lint/NoMethodMissing" => { "enabled" => false }
        }
      )

      result = Lumin::Worker.new(config: config).call(path)

      expect(result.error).to be_nil
      expect(result.offenses).to be_empty
      expect(result.content_digest).to eq(Digest::SHA256.hexdigest(source))
    end
  end

  it "uses the configured character limit for multibyte lines" do
    offense = expect_offense(
      "日本語abc\n",
      rule: "Style/LineLength",
      config: { "Style/LineLength" => { "enabled" => true, "max" => 5 } }
    )

    expect(offense.location.start_column).to eq(5)
    expect(offense.message).to include("[6/5]")
  end

  it "reports exact byte offsets and character columns for all line endings" do
    cases = [
      ["abcdef\n", 5, 6, 1],
      ["abcdef", 5, 6, 1],
      ["abcdef\r", 5, 6, 1],
      ["ok\r\nabcdef\r\n", 9, 10, 2],
      ["abcde\r\r\n", 5, 6, 1],
      ["日本語abc\n", 11, 12, 1],
      ["ok\r\n日本語abc\r\n", 15, 16, 2]
    ]

    cases.each do |source, start_offset, end_offset, line|
      offense = expect_offense(
        source,
        rule: "Style/LineLength",
        config: { "Style/LineLength" => { "enabled" => true, "max" => 5 } }
      )

      expect(offense.location).to have_attributes(
        start_offset: start_offset,
        end_offset: end_offset,
        start_line: line,
        end_line: line,
        start_column: 5,
        end_column: 6
      )
      expect(offense.message).to eq("line is too long [6/5]")
    end
  end

  it "does not report empty or exactly-at-limit lines" do
    config = { "Style/LineLength" => { "enabled" => true, "max" => 5 } }

    ["", "abcde", "abcde\n", "abcde\r\n", "\r\n"].each do |source|
      offenses = lint(source, config: config, enabled_rules: ["Style/LineLength"])
      expect(offenses).to be_empty
    end
  end

  it "reports invalidly encoded long comments without raising" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "invalid-encoding.rb")
      source = "# 日本語abcdef\xFFghi\nvalue = 1\n".b
      File.binwrite(path, source)
      config = Lumin::Config.from_hash(
        "rules" => {
          "Style/FrozenStringLiteral" => { "enabled" => false },
          "Style/LineLength" => { "enabled" => true, "max" => 5 },
          "Lint/NoMethodMissing" => { "enabled" => false }
        }
      )

      result = Lumin::Worker.new(config: config).call(path)
      offense = result.offenses.fetch(0)

      expect(result.error).to be_nil
      expect(result.content_digest).to eq(Digest::SHA256.hexdigest(source))
      expect(result.fingerprint).to eq(Lumin::SourceSnapshot.fingerprint(path))
      expect(offense.location).to have_attributes(
        start_offset: 11,
        end_offset: 21,
        start_column: 5,
        end_column: 15
      )
      expect(offense.message).to eq("line is too long [15/5]")
    end
  end

  it "supports line limits too large for a regular expression repeat" do
    max = 1_000_000
    source = "日" + ("a" * max)
    offense = expect_offense(
      source,
      rule: "Style/LineLength",
      config: { "Style/LineLength" => { "enabled" => true, "max" => max } }
    )

    expect(offense.location).to have_attributes(
      start_offset: max + 2,
      end_offset: max + 3,
      start_column: max,
      end_column: max + 1
    )
  end

  it "counts characters rather than bytes when linting a file" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "multibyte.rb")
      File.binwrite(path, "日本語abc\n")
      config = Lumin::Config.from_hash(
        "rules" => {
          "Style/FrozenStringLiteral" => { "enabled" => false },
          "Style/LineLength" => { "max" => 5 },
          "Lint/NoMethodMissing" => { "enabled" => false }
        }
      )

      offense = Lumin::Worker.new(config: config).call(path).offenses.fetch(0)

      expect(offense.message).to include("[6/5]")
    end
  end

  it "detects method_missing definitions through a node pattern" do
    offense = expect_offense(
      "# frozen_string_literal: true\ndef method_missing(name); end\n",
      rule: "Lint/NoMethodMissing",
      config: { "Lint/NoMethodMissing" => { "enabled" => true } }
    )

    expect(offense.location.start_line).to eq(2)
  end

  it "supports caret-annotated offense expectations" do
    expect_offense(<<~RUBY)
      def method_missing(name)
          ^^^^^^^^^^^^^^ Lint/NoMethodMissing: avoid defining method_missing
      end
    RUBY
  end

  it "reports syntax errors without running regular rules" do
    offenses = lint("def broken(")

    expect(offenses).not_to be_empty
    expect(offenses).to all(have_attributes(rule_name: "Lint/Syntax"))
  end

  it "returns the source digest and fingerprint with syntax errors" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "broken.rb")
      source = "def broken("
      File.write(path, source)

      result = Lumin::Worker.new(config: Lumin::Config.from_hash({})).call(path)

      expect(result.offenses).to all(have_attributes(rule_name: "Lint/Syntax"))
      expect(result.content_digest).to eq(Digest::SHA256.hexdigest(source))
      expect(result.fingerprint).to eq(Lumin::SourceSnapshot.fingerprint(path))
    end
  end

  it "does not return cache identity when source processing raises" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "error.rb")
      File.write(path, "value = 1\n")
      allow(Astel::SourceFile).to receive(:from_string).and_raise(ArgumentError, "parse failed")

      result = Lumin::Worker.new(config: Lumin::Config.from_hash({})).call(path)

      expect(result.error).to eq("ArgumentError: parse failed")
      expect(result.content_digest).to be_nil
      expect(result.fingerprint).to be_nil
    end
  end

  it "uses target_ruby when parsing source files" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "target.rb")
      File.binwrite(path, "proc { it }\n")
      worker = Lumin::Worker.new(config: Lumin::Config.from_hash("target_ruby" => "3.4"))

      expect(Astel::SourceFile).to receive(:from_string)
        .with("proc { it }\n", path: path, version: "3.4")
        .and_call_original
      result = worker.call(path)

      expect(result.error).to be_nil
      expect(result.fingerprint).to eq(Lumin::SourceSnapshot.fingerprint(path))
    end
  end
end
