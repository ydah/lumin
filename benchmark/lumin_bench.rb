# frozen_string_literal: true

require "benchmark"
require "bundler"
require "etc"
require "open3"
require "tmpdir"
require "lumin"

root = File.expand_path(ARGV.fetch(0) { abort("usage: #{$PROGRAM_NAME} PROJECT_ROOT") })
paths = Dir.glob(File.join(root, "**", "*.rb"))
abort("no Ruby files found under #{root}") if paths.empty?

samples = Integer(ENV.fetch("SAMPLES", "3"), 10)
config = Lumin::Config.from_hash({})
measure = lambda do |workers|
  Array.new(samples) do
    Benchmark.realtime do
      Lumin::Runner.new(config: config, parallel: workers, cache: false).run(paths)
    end
  end.sort.fetch(samples / 2)
end

puts "files: #{paths.length}"
available_cpus = Etc.nprocessors
puts "available CPUs: #{available_cpus}"
worker_counts = [1, 4, 8, available_cpus].uniq
timings = worker_counts.to_h do |workers|
  elapsed = measure.call(workers)
  puts format("workers=%d median: %.3fs", workers, elapsed)
  [workers, elapsed]
end

Dir.mktmpdir("lumin-cache") do |cache_dir|
  cold_runner = Lumin::Runner.new(config: config, parallel: false, cache_dir: cache_dir)
  cold = Benchmark.realtime { cold_runner.run(paths) }
  warm_runner = Lumin::Runner.new(config: config, parallel: false, cache_dir: cache_dir)
  warm = Benchmark.realtime { warm_runner.run(paths) }
  puts format("cache cold: %.3fs", cold)
  puts format("cache warm (new runner): %.3fs", warm)
  abort("warm cache is not at least 10x faster") if ENV["VERIFY"] == "1" && warm * 10 >= cold
end

speedup = timings.fetch(1) / timings.fetch(8)
puts format("8-worker speedup: %.2fx", speedup)
if ENV["VERIFY"] == "1" && Etc.nprocessors >= 8 && speedup < 5.0
  abort(format("8-worker speedup is below 5x: %.2fx", speedup))
end

if ENV["RUBOCOP"] == "1"
  rubocop_config = File.expand_path("rubocop.yml", __dir__)
  command = ["rubocop", "--config", rubocop_config, "--cache", "false", "--format", "quiet", *paths]
  status = nil
  rubocop = Benchmark.realtime do
    Bundler.with_unbundled_env do
      _stdout, stderr, status = Open3.capture3(*command)
      abort("RuboCop benchmark failed: #{stderr.lines.first}") unless [0, 1].include?(status.exitstatus)
    end
  end
  fastest_lumin = timings.fetch(available_cpus)
  ratio = rubocop / fastest_lumin
  puts format("RuboCop: %.3fs", rubocop)
  puts format("Lumin vs RuboCop: %.2fx", ratio)
  abort(format("Lumin is less than 10x faster than RuboCop: %.2fx", ratio)) if ENV["VERIFY"] == "1" && ratio < 10
end
