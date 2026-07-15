# frozen_string_literal: true

RSpec.describe "formatters" do
  let(:offense) do
    Lumin::Offense.new(
      path: "sample.rb",
      location: Astel::Location.new(
        start_offset: 0, end_offset: 3, start_line: 2, start_column: 1, end_line: 2, end_column: 4
      ),
      rule_name: "Test/Rule",
      message: "bad value",
      correctable: true,
      source_line: " value"
    )
  end

  it "renders text with an excerpt" do
    output = Lumin::Formatters::Text.new.format([offense])

    expect(output).to include("sample.rb:2:2", "Test/Rule", "^^^")
  end

  it "renders machine-readable JSON" do
    output = JSON.parse(Lumin::Formatters::Json.new.format([offense]))

    expect(output.dig(0, "location", "start_line")).to eq(2)
    expect(output.dig(0, "correctable")).to be(true)
  end

  it "renders GitHub annotations" do
    output = Lumin::Formatters::Github.new.format([offense])

    expect(output).to eq("::error file=sample.rb,line=2,col=2,title=Test/Rule::bad value")
  end
end
