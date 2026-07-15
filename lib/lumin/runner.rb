# frozen_string_literal: true

require "etc"
require "pathname"
require_relative "parallel_executor"
require_relative "registry"
require_relative "worker"

module Lumin
  class Runner
    RunResult = Data.define(:offenses, :diffs, :warnings, :errors, :files)
    AUTO_PARALLEL_MIN_BYTES = 256 * 1024
    AUTO_WORKER_SCALE_BYTES = 32 * 1024

    def initialize(config:, registry: Registry, parallel: nil, cache: true, cache_dir: nil)
      @config = config
      @registry = registry
      @parallel = parallel
      @cache_enabled = cache
      @cache_dir = cache_dir
      @cache = build_cache if @cache_enabled
    end

    def clear_cache
      cache.clear
    end

    def run(paths = [], fix: false, unsafe: false, dry_run: false)
      files = enumerate(paths)
      cached_results, pending = load_cached(files, use_cache: @cache_enabled && !fix)
      executed_results = execute(pending, fix: fix, unsafe: unsafe, dry_run: dry_run)
      results = cached_results + executed_results
      if @cache_enabled && !dry_run
        store_results(executed_results)
        cache.flush
      end

      ordered = results.sort_by(&:path)
      RunResult.new(
        offenses: ordered.flat_map(&:offenses).sort_by { |offense| offense_key(offense) }.freeze,
        diffs: ordered.filter_map(&:diff).freeze,
        warnings: ordered.flat_map(&:warnings).freeze,
        errors: ordered.filter_map { |result| "#{result.path}: #{result.error}" if result.error }.freeze,
        files: files.freeze
      )
    end

    private

    def enumerate(paths)
      candidates = if paths.empty?
                     @config.include_patterns.flat_map { |pattern| Dir.glob(pattern, File::FNM_EXTGLOB) }
                   else
                     paths.flat_map { |path| expand_path(path) }
                   end
      candidates.select { |path| File.extname(path) == ".rb" }
                .map { |path| clean_path(path) }
                .reject { |path| excluded?(path) }
                .uniq
                .sort
    end

    def expand_path(path)
      return [path] if File.file?(path)
      return Dir.glob(File.join(path, "**", "*.rb"), File::FNM_EXTGLOB) if File.directory?(path)

      Dir.glob(path, File::FNM_EXTGLOB)
    end

    def clean_path(path)
      return path unless path.include?("/./") || path.include?("/../") || path.include?("//")

      Pathname.new(path).cleanpath.to_s
    end

    def excluded?(path)
      normalized = path.delete_prefix("./")
      @config.exclude_patterns.any? do |pattern|
        matches_pattern?(pattern, normalized)
      end
    end

    def matches_pattern?(pattern, path)
      flags = File::FNM_PATHNAME | File::FNM_EXTGLOB
      return File.fnmatch?(pattern, path, flags) if Pathname.new(pattern).absolute?

      File.fnmatch?(pattern, path, flags) || File.fnmatch?("**/#{pattern}", path.delete_prefix("/"), flags)
    end

    def load_cached(files, use_cache:)
      return [[], files] unless use_cache

      cached = []
      pending = []
      files.each do |path|
        offenses = cache.fetch(path)
        if offenses
          cached << Worker::FileResult.new(
            path: path, offenses: offenses, corrected: false, diff: nil, warnings: [], error: nil,
            content_digest: nil, fingerprint: nil
          )
        else
          pending << path
        end
      rescue StandardError
        pending << path
      end
      [cached, pending]
    end

    def execute(files, fix:, unsafe:, dry_run:)
      count = worker_count(files)
      return serial(files, fix: fix, unsafe: unsafe, dry_run: dry_run) if count == 1

      ParallelExecutor.new(config: @config, registry: @registry, count: count).call(
        files, fix: fix, unsafe: unsafe, dry_run: dry_run
      )
    end

    def worker_count(files)
      return explicit_worker_count(files.length) unless @parallel.nil?

      automatic_worker_count(files)
    end

    def explicit_worker_count(file_count)
      return 1 if @parallel == false || file_count < 2

      requested = [Integer(@parallel), 1].max

      [requested, file_count].min
    end

    def automatic_worker_count(files)
      return 1 if files.length < 2

      workload_bytes = files.sum { |path| file_size(path) }
      return 1 if workload_bytes <= AUTO_PARALLEL_MIN_BYTES

      scaled_count = Math.sqrt(workload_bytes.fdiv(AUTO_WORKER_SCALE_BYTES)).ceil
      available_count = [Etc.nprocessors, 1].max

      [scaled_count, available_count, files.length].min
    end

    def file_size(path)
      File.size(path)
    rescue SystemCallError, ArgumentError
      0
    end

    def serial(files, **options)
      worker = Worker.new(config: @config, registry: @registry)
      files.map { |path| worker.call(path, **options) }
    end

    def store_results(results)
      results.each do |result|
        next if result.error || !result.content_digest || !result.fingerprint

        cache.put(
          path: result.path,
          content_digest: result.content_digest,
          fingerprint: result.fingerprint,
          offenses: result.offenses
        )
      rescue StandardError
        next
      end
    end

    def offense_key(offense)
      [offense.path, offense.location.start_line, offense.location.start_column, offense.rule_name]
    end

    def cache
      @cache ||= build_cache
    end

    def build_cache
      require_relative "cache"
      Cache.new(
        config: @config,
        registry: @registry,
        directory: @cache_dir || Cache.default_directory
      )
    end
  end
end
