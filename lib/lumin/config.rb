# frozen_string_literal: true

require "digest"
require "json"
require_relative "error"
require_relative "registry"

module Lumin
  class Config
    class ConfigError < Error; end

    DEFAULTS = {
      "target_ruby" => "3.3",
      "include" => ["**/*.rb"],
      "exclude" => ["vendor/**/*"],
      "rules" => {}
    }.freeze
    TOP_LEVEL_KEYS = (DEFAULTS.keys + ["inherit_from"]).freeze
    RULE_CONTROL_KEYS = %w[enabled autocorrect].freeze

    attr_reader :data, :digest, :path

    def self.load(path = ".lumin.yml", registry: Registry)
      data = File.file?(path) ? Loader.new.load_file(File.expand_path(path)) : DEFAULTS
      new(data, path: File.expand_path(path), registry: registry)
    end

    def self.from_hash(data = nil, registry: Registry, **values)
      data ||= values
      new(deep_merge(DEFAULTS, stringify_keys(data)), path: nil, registry: registry)
    end

    def self.deep_merge(base, override)
      base.merge(override) do |_key, left, right|
        left.is_a?(Hash) && right.is_a?(Hash) ? deep_merge(left, right) : right
      end
    end

    def self.stringify_keys(value)
      case value
      when Hash then value.to_h { |key, child| [key.to_s, stringify_keys(child)] }
      when Array then value.map { |child| stringify_keys(child) }
      else value
      end
    end

    def initialize(data, path:, registry: Registry)
      @data = self.class.deep_merge(DEFAULTS, self.class.stringify_keys(data))
      @path = path
      Validator.new(@data, registry).validate!
      @data = deep_freeze(@data)
      @digest = Digest::SHA256.hexdigest(JSON.generate(canonical(@data)))
    end

    def target_ruby
      data.fetch("target_ruby")
    end

    def include_patterns
      data.fetch("include")
    end

    def exclude_patterns
      data.fetch("exclude")
    end

    def rule_config(name)
      data.fetch("rules").fetch(name, {}).transform_keys(&:to_sym)
    end

    def enabled_rules(registry = Registry)
      registry.all.filter_map do |name, rule_class|
        settings = rule_config(name)
        [name, rule_class, settings] unless settings[:enabled] == false
      end
    end

    private

    def deep_freeze(value)
      case value
      when Hash then value.each { |key, child| key.freeze; deep_freeze(child) }
      when Array then value.each { |child| deep_freeze(child) }
      end
      value.freeze
    end

    def canonical(value)
      case value
      when Hash then value.keys.sort.to_h { |key| [key, canonical(value[key])] }
      when Array then value.map { |child| canonical(child) }
      else value
      end
    end
  end
end

require_relative "config/loader"
require_relative "config/validator"
