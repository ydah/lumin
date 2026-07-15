# frozen_string_literal: true

RSpec.describe Lumin::Registry do
  it "registers named rules from a plugin namespace" do
    original = described_class.all.values
    plugin = Module.new
    rules = Module.new
    plugin.const_set(:Rules, rules)
    stub_const("SpecPlugin", plugin)
    rule_class = Class.new(Lumin::Rule) do
      on :call_node do |node|
        add_offense(node.message_loc, message: "avoid foo") if node.name == :foo
      end
    end
    rules.const_set(:NoFoo, rule_class)
    described_class.reset!

    Lumin.register_plugin(SpecPlugin::Rules)

    expect(described_class.all).to include("SpecPlugin/Rules/NoFoo" => rule_class)
    config = Lumin::Config.from_hash(
      { "rules" => { "SpecPlugin/Rules/NoFoo" => { "enabled" => true } } },
      registry: described_class
    )
    source = Astel::SourceFile.from_string("foo\n", path: "plugin.rb")
    offenses = Lumin::Worker.new(config: config, registry: described_class).lint_source(source)
    expect(offenses.map(&:rule_name)).to include("SpecPlugin/Rules/NoFoo")
  ensure
    described_class.reset!
    original&.each { |registered| described_class.register(registered) }
  end
end
