# frozen_string_literal: true

require "digest"
require "fileutils"
require_relative "cache_manifest"
require_relative "registry"
require_relative "source_snapshot"
require_relative "version"

module Lumin
  class Cache
    PathEntry = CacheManifest::PathEntry

    MANIFEST = "manifest".freeze
    LOCK_FILE = "manifest.lock".freeze
    MANIFEST_VERSION = CacheManifest::VERSION
    LEGACY_DIRECTORY_PATTERN = /\A[0-9a-f]{2}\z/
    MANIFEST_TEMPORARY_PATTERN = /\A#{Regexp.escape(MANIFEST)}\.\d+\.tmp\z/

    attr_reader :directory

    def self.default_directory
      base = ENV["XDG_CACHE_HOME"]
      base = File.join(Dir.home, ".cache") if base.nil? || base.empty?
      File.join(base, "lumin")
    end

    def initialize(config:, registry: Registry, directory: self.class.default_directory)
      @config = config
      @registry = registry
      @directory = File.expand_path(directory)
      @environment_digest = build_environment_digest
      @manifest = nil
      @pending_paths = {}
      @pending_offenses = {}
    end

    def fetch(path, source = nil)
      expanded_path = File.expand_path(path)
      entry = @pending_paths.fetch(expanded_path) { manifest.paths[expanded_path] }
      if valid_entry?(entry, path)
        cached = cached_offenses(entry.key)
        return rebase(cached, path) if cached
      end
      return unless source

      cached = cached_offenses(key(source))
      rebase(cached, path) if cached
    end

    def put(path:, offenses:, source: nil, content_digest: nil, fingerprint: nil)
      current_fingerprint = SourceSnapshot.fingerprint(path)
      return false if fingerprint && fingerprint != current_fingerprint

      cache_key = key_for_digest(content_digest || digest_source(source))
      @pending_offenses[cache_key] = offenses
      @pending_paths[File.expand_path(path)] = PathEntry.new(
        fingerprint: current_fingerprint,
        environment_digest: @environment_digest,
        key: cache_key
      )
      offenses
    end

    def flush
      return false if @pending_paths.empty?

      with_lock do
        merged = merge_pending(CacheManifest.load(manifest_path))
        compacted = compact(merged)
        atomic_write(manifest_path) { |file| file.write(CacheManifest.serialize(compacted)) }
        remove_legacy_entries
        @manifest = compacted
        @pending_paths.clear
        @pending_offenses.clear
      end
      true
    end

    def clear
      with_lock do
        FileUtils.rm_f(manifest_path)
        remove_legacy_entries
        @manifest = CacheManifest.empty
        @pending_paths.clear
        @pending_offenses.clear
      end
      true
    end

    def key(source)
      key_for_digest(Digest::SHA256.hexdigest(source))
    end

    private

    def key_for_digest(content_digest)
      Digest::SHA256.hexdigest(content_digest + @environment_digest)
    end

    def digest_source(source)
      raise ArgumentError, "source or content_digest is required" unless source

      Digest::SHA256.hexdigest(source)
    end

    def build_environment_digest
      enabled = @config.enabled_rules(@registry).map(&:first).sort.join("\0")
      Digest::SHA256.hexdigest([@config.digest, VERSION, enabled].join("\0"))
    end

    def manifest
      @manifest ||= CacheManifest.load(manifest_path)
    end

    def merge_pending(latest)
      paths = latest.paths.dup
      @pending_paths.each do |path, entry|
        paths[path] = entry if current_fingerprint?(path, entry.fingerprint)
      end
      CacheManifest::Contents.new(paths: paths, offenses: latest.offenses.merge(@pending_offenses))
    end

    def compact(data)
      paths = data.paths.select do |path, entry|
        data.offenses.key?(entry.key) && current_fingerprint?(path, entry.fingerprint)
      end
      referenced_keys = paths.each_value.to_h { |entry| [entry.key, true] }
      offenses = data.offenses.select { |cache_key, _entries| referenced_keys.key?(cache_key) }
      CacheManifest::Contents.new(paths: paths, offenses: offenses)
    end

    def valid_entry?(entry, path)
      entry.is_a?(PathEntry) &&
        entry.environment_digest == @environment_digest &&
        current_fingerprint?(path, entry.fingerprint)
    end

    def current_fingerprint?(path, fingerprint)
      SourceSnapshot.fingerprint(path) == fingerprint
    rescue ArgumentError, SystemCallError
      false
    end

    def cached_offenses(cache_key)
      @pending_offenses.fetch(cache_key) { manifest.offenses[cache_key] }
    end

    def rebase(offenses, path)
      offenses.map { |offense| offense.with_path(path) }
    end

    def with_lock
      FileUtils.mkdir_p(directory)
      File.open(lock_path, File::RDWR | File::CREAT, 0o600) do |lock|
        lock.flock(File::LOCK_EX)
        yield
      ensure
        lock.flock(File::LOCK_UN)
      end
    end

    def atomic_write(target)
      temporary = "#{target}.#{Process.pid}.tmp"
      File.open(temporary, "wb", 0o600) { |file| yield file }
      File.rename(temporary, target)
    ensure
      FileUtils.rm_f(temporary) if defined?(temporary) && temporary
    end

    def remove_legacy_entries
      Dir.children(directory).each do |child|
        path = File.join(directory, child)
        status = File.lstat(path)
        if child.match?(LEGACY_DIRECTORY_PATTERN) && status.directory?
          remove_legacy_content_files(path, child)
        elsif child.match?(MANIFEST_TEMPORARY_PATTERN) && status.file?
          FileUtils.rm_f(path)
        end
      end
    rescue SystemCallError
      nil
    end

    def remove_legacy_content_files(directory_path, prefix)
      pattern = /\A#{prefix}[0-9a-f]{62}(?:\.\d+\.tmp)?\z/
      Dir.children(directory_path).each do |entry|
        path = File.join(directory_path, entry)
        FileUtils.rm_f(path) if entry.match?(pattern) && File.lstat(path).file?
      end
      Dir.rmdir(directory_path) if Dir.empty?(directory_path)
    end

    def manifest_path
      File.join(directory, MANIFEST)
    end

    def lock_path
      File.join(directory, LOCK_FILE)
    end
  end
end
