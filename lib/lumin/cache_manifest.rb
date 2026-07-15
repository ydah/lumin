# frozen_string_literal: true

require "json"
require_relative "offense"

module Lumin
  class CacheManifest
    PathEntry = Data.define(:fingerprint, :environment_digest, :key)
    Contents = Data.define(:paths, :offenses)

    VERSION = 2
    DIGEST_PATTERN = /\A[0-9a-f]{64}\z/
    LOCATION_KEYS = %w[start_offset end_offset start_line start_column end_line end_column].freeze

    class << self
      def load(path)
        return empty unless File.file?(path)

        payload = File.open(path, "rb") do |file|
          JSON.parse(file.read, create_additions: false, max_nesting: 20)
        end
        return empty unless payload.is_a?(Hash) && payload["version"] == VERSION

        decode(payload)
      rescue StandardError
        empty
      end

      def serialize(data)
        JSON.generate(
          "version" => VERSION,
          "paths" => data.paths.map { |path, entry| encode_path_entry(path, entry) },
          "offenses" => data.offenses.transform_values do |entries|
            entries.map { |entry| encode_offense(entry) }
          end
        )
      end

      def empty
        Contents.new(paths: {}, offenses: {})
      end

      private

      def encode_path_entry(path, entry)
        {
          "path" => encode_string(path),
          "fingerprint" => entry.fingerprint,
          "environment_digest" => entry.environment_digest,
          "key" => entry.key
        }
      end

      def encode_offense(offense)
        {
          "location" => offense.location.to_h.transform_keys(&:to_s),
          "rule_name" => encode_string(offense.rule_name),
          "message" => encode_string(offense.message),
          "correctable" => offense.correctable?,
          "safe" => offense.safe,
          "source_line" => offense.source_line && encode_string(offense.source_line)
        }
      end

      def decode(payload)
        raw_paths = payload["paths"].is_a?(Array) ? payload["paths"] : []
        raw_offenses = payload["offenses"].is_a?(Hash) ? payload["offenses"] : {}
        Contents.new(paths: decode_paths(raw_paths), offenses: decode_offenses(raw_offenses))
      end

      def decode_paths(raw_paths)
        raw_paths.each_with_object({}) do |value, paths|
          next unless value.is_a?(Hash)

          path = decode_string(value["path"])
          next unless path && !path.b.include?("\0".b)

          entry = decode_path_entry(value)
          paths[path] = entry if entry
        end
      end

      def decode_path_entry(value)
        return unless value.is_a?(Hash)

        fingerprint = value["fingerprint"]
        environment_digest = value["environment_digest"]
        cache_key = value["key"]
        return unless valid_fingerprint?(fingerprint)
        return unless valid_digest?(environment_digest) && valid_digest?(cache_key)

        PathEntry.new(fingerprint: fingerprint.freeze, environment_digest: environment_digest, key: cache_key)
      end

      def decode_offenses(raw_offenses)
        raw_offenses.each_with_object({}) do |(cache_key, values), offenses|
          next unless valid_digest?(cache_key) && values.is_a?(Array)

          entries = values.map { |value| decode_offense(value) }
          offenses[cache_key] = entries if entries.none?(&:nil?)
        end
      end

      def decode_offense(value)
        return unless value.is_a?(Hash)

        location = decode_location(value["location"])
        rule_name = decode_string(value["rule_name"])
        message = decode_string(value["message"])
        correctable = value["correctable"]
        safe = value["safe"]
        source_line = value["source_line"] && decode_string(value["source_line"])
        return unless location && rule_name && message
        return unless boolean?(correctable) && boolean?(safe)
        return if value["source_line"] && !source_line

        Offense.new(
          path: "",
          location: location,
          rule_name: rule_name,
          message: message,
          correctable: correctable,
          safe: safe,
          source_line: source_line
        )
      end

      def decode_location(value)
        return unless value.is_a?(Hash)

        attributes = LOCATION_KEYS.to_h { |key| [key.to_sym, value[key]] }
        return unless attributes.values.all? { |part| part.is_a?(Integer) }
        return unless valid_location?(attributes)

        Astel::Location.new(**attributes)
      end

      def valid_location?(location)
        return false if location[:start_offset].negative? || location[:start_offset] > location[:end_offset]
        return false if location[:start_line] < 1 || location[:end_line] < location[:start_line]
        return false if location[:start_column].negative? || location[:end_column].negative?

        location[:end_line] != location[:start_line] || location[:end_column] >= location[:start_column]
      end

      def valid_fingerprint?(value)
        return false unless value.is_a?(Array) && value.length == 6
        return false unless value.all? { |part| part.is_a?(Integer) }

        size, _mtime, mtime_nsec, _ctime, ctime_nsec, inode = value
        size >= 0 && inode >= 0 && [mtime_nsec, ctime_nsec].all? { |part| part.between?(0, 999_999_999) }
      end

      def valid_digest?(value)
        valid_json_string?(value) && value.match?(DIGEST_PATTERN)
      end

      def boolean?(value)
        value == true || value == false
      end

      def encode_string(value)
        {
          "bytes" => [value.b].pack("m0"),
          "encoding" => value.encoding.name
        }
      end

      def decode_string(value)
        return unless value.is_a?(Hash)

        bytes = value["bytes"]
        encoding_name = value["encoding"]
        return unless valid_json_string?(bytes) && valid_json_string?(encoding_name)

        encoding = Encoding.find(encoding_name)
        return unless encoding.is_a?(Encoding)

        bytes.unpack1("m0").force_encoding(encoding)
      rescue ArgumentError, TypeError
        nil
      end

      def valid_json_string?(value)
        value.is_a?(String) && value.encoding == Encoding::UTF_8 && value.valid_encoding?
      end
    end
  end
end
