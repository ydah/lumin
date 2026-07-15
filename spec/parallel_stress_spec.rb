# frozen_string_literal: true

RSpec.describe "parallel consistency" do
  it "matches serial offenses repeatedly" do
    iterations = Integer(ENV.fetch("PARALLEL_STRESS_ITERATIONS", "1"), 10)
    config = Lumin::Config.from_hash(
      "rules" => { "Style/FrozenStringLiteral" => { "enabled" => false }, "Style/LineLength" => { "max" => 20 } }
    )

    Dir.mktmpdir do |directory|
      paths = 4.times.map do |index|
        path = File.join(directory, "file_#{index}.rb")
        File.write(path, "def method_missing(name); #{'x' * (21 + index)}; end\n")
        path
      end
      serial = Lumin::Runner.new(config: config, parallel: false, cache: false).run(paths).offenses

      iterations.times do
        parallel = Lumin::Runner.new(config: config, parallel: 2, cache: false).run(paths).offenses
        expect(parallel).to eq(serial)
      end
    end
  end
end
