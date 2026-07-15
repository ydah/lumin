# frozen_string_literal: true

RSpec.describe Lumin::Offense do
  it "is a marshalable value object that does not serialize correction closures" do
    offense = described_class.new(
      path: "one.rb",
      location: Astel::Location.point(offset: 0, line: 1, column: 0),
      rule_name: "Test/Rule",
      message: "message",
      correctable: true,
      correction: ->(_rewriter) {}
    )

    loaded = Marshal.load(Marshal.dump(offense))

    expect(loaded).to eq(offense)
    expect(loaded).to be_correctable
    expect(loaded.correction).to be_nil
    expect(loaded.with_path("two.rb").path).to eq("two.rb")
  end
end
