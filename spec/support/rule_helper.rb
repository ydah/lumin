# frozen_string_literal: true

module RuleHelper
  Annotation = Data.define(:line, :column, :width, :rule, :message)

  def lint(code, config: {}, enabled_rules: [])
    rules = Lumin::Registry.all.keys.to_h { |name| [name, { "enabled" => false }] }
    enabled_rules.each { |name| rules[name] = { "enabled" => true } }
    config.each { |rule, values| rules[rule] = values }
    settings = { "rules" => rules }
    source = Astel::SourceFile.from_string(code, path: "example.rb")
    Lumin::Worker.new(config: Lumin::Config.from_hash(settings)).lint_source(source)
  end

  def expect_offense(code, rule: nil, config: {})
    source, annotations = parse_annotations(code)
    enabled = annotations.map(&:rule)
    enabled << rule if rule
    offenses = lint(source, config: config, enabled_rules: enabled.compact)
    return expect_simple_offense(offenses, rule) if annotations.empty?

    expect(offenses.length).to eq(annotations.length)
    annotations.each do |annotation|
      expect(offenses).to include(an_offense_matching(annotation))
    end
    offenses.first
  end

  def expect_correction(code, corrected, rule: nil, config: {})
    source, = parse_annotations(code)
    offense = expect_offense(code, rule: rule, config: config)
    rewriter = Astel::Rewriter.new(Astel::SourceFile.from_string(source, path: "example.rb"))
    offense.correction.call(rewriter)
    expect(rewriter.rewrite).to eq(corrected)
  end

  private

  def parse_annotations(annotated)
    source_lines = []
    annotations = []
    annotated.lines.each do |line|
      match = line.chomp.match(/\A(\s*)(\^+)\s+([^\s:]+(?:\/[^\s:]+)+):\s*(.+)\z/)
      unless match
        source_lines << line
        next
      end

      raise ArgumentError, "offense annotation must follow a source line" if source_lines.empty?

      annotations << Annotation.new(
        line: source_lines.length,
        column: match[1].length,
        width: match[2].length,
        rule: match[3],
        message: match[4]
      )
    end
    [source_lines.join, annotations]
  end

  def expect_simple_offense(offenses, rule)
    expect(rule).not_to be_nil
    expect(offenses.map(&:rule_name)).to include(rule)
    offenses.find { |offense| offense.rule_name == rule }
  end

  def an_offense_matching(annotation)
    satisfy do |offense|
      location = offense.location
      offense.rule_name == annotation.rule &&
        offense.message == annotation.message &&
        location.start_line == annotation.line &&
        location.start_column == annotation.column &&
        location.end_column - location.start_column == annotation.width
    end
  end
end
