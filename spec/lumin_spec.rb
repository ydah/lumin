# frozen_string_literal: true

RSpec.describe Lumin do
  it "has a version number and built-in rules" do
    expect(Lumin::VERSION).to eq("0.1.0")
    expect(Lumin::Registry.all.keys).to contain_exactly(
      "Style/FrozenStringLiteral", "Style/LineLength", "Lint/NoMethodMissing"
    )
  end
end
