# frozen_string_literal: true

module Lumin
  SourceSnapshot = Data.define(:source, :fingerprint) do
    class ChangedError < StandardError; end

    def self.read(path)
      File.open(path, "rb") do |file|
        before = fingerprint(file.stat)
        source = file.read
        after = fingerprint(file.stat)
        raise ChangedError, "#{path} changed while it was being read" unless before == after

        new(source: source, fingerprint: after)
      end
    end

    def self.fingerprint(path_or_stat)
      stat = path_or_stat.is_a?(File::Stat) ? path_or_stat : File.stat(path_or_stat)
      [
        stat.size,
        stat.mtime.to_i,
        stat.mtime.nsec,
        stat.ctime.to_i,
        stat.ctime.nsec,
        stat.ino
      ].freeze
    end
  end
end
