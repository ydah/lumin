# frozen_string_literal: true

require "did_you_mean"
require "prism"

module Lumin
  class Config
    class Validator
      def initialize(data, registry)
        @data = data
        @registry = registry
      end

      def validate!
        validate_top_level
        validate_rules
      end

      private

      attr_reader :data, :registry

      def validate_top_level
        unknown = data.keys - TOP_LEVEL_KEYS
        raise ConfigError, "unknown configuration key: #{unknown.first}" unless unknown.empty?

        raise ConfigError, "target_ruby must be a string" unless data["target_ruby"].is_a?(String)
        validate_target_ruby(data["target_ruby"])
        validate_string_array("include", data["include"])
        validate_string_array("exclude", data["exclude"])
        raise ConfigError, "rules must be a mapping" unless data["rules"].is_a?(Hash)
      end

      def validate_rules
        data["rules"].each do |name, settings|
          rule_class = registry.all[name]
          raise ConfigError, unknown_rule_message(name) unless rule_class
          raise ConfigError, "configuration for #{name} must be a mapping" unless settings.is_a?(Hash)

          validate_rule_settings(name, settings, rule_class)
        end
      end

      def validate_rule_settings(name, settings, rule_class)
        allowed = RULE_CONTROL_KEYS + rule_class.default_config.keys.map(&:to_s)
        unknown = settings.keys - allowed
        raise ConfigError, "unknown setting #{unknown.first} for #{name}" unless unknown.empty?

        settings.each do |key, value|
          validate_leaf(name, value)
          validate_control(name, key, value)
          validate_parameter_type(name, key, value, rule_class)
        end

        message = rule_class.configuration_error(settings.transform_keys(&:to_sym))
        raise ConfigError, "#{name} #{message}" if message
      end

      def validate_target_ruby(value)
        version = Gem::Version.new(value)
        raise ConfigError, "target_ruby must be 3.3 or newer" if version < Gem::Version.new("3.3")

        prism_version = value.match?(/\A\d+\.\d+\z/) ? "#{value}.0" : value
        Prism.parse("", version: prism_version)
      rescue ArgumentError
        raise ConfigError, "unsupported target_ruby: #{value.inspect}"
      end

      def validate_string_array(name, value)
        valid = value.is_a?(Array) && value.all? { |entry| entry.is_a?(String) }
        raise ConfigError, "#{name} must be an array of strings" unless valid
      end

      def validate_leaf(name, value)
        valid = value.nil? || value.is_a?(String) || value.is_a?(Numeric) ||
                value == true || value == false ||
                (value.is_a?(Array) && value.all? { |entry| !entry.is_a?(Hash) && !entry.is_a?(Array) })
        raise ConfigError, "#{name} settings must contain only scalar values or arrays" unless valid
      end

      def validate_control(name, key, value)
        return unless RULE_CONTROL_KEYS.include?(key)
        return if value == true || value == false

        raise ConfigError, "#{name} #{key} must be true or false"
      end

      def validate_parameter_type(name, key, value, rule_class)
        default = rule_class.default_config[key.to_sym]
        return if default.nil? || RULE_CONTROL_KEYS.include?(key) || compatible_type?(value, default)

        raise ConfigError, "#{name} #{key} must be a #{default.class}"
      end

      def compatible_type?(value, default)
        return value == true || value == false if default == true || default == false
        return value.is_a?(Integer) if default.is_a?(Integer)
        return value.is_a?(Numeric) if default.is_a?(Numeric)

        value.is_a?(default.class)
      end

      def unknown_rule_message(name)
        suggestion = DidYouMean::SpellChecker.new(dictionary: registry.all.keys).correct(name).first
        suffix = suggestion ? "; did you mean #{suggestion}?" : ""
        "unknown rule: #{name}#{suffix}"
      end
    end
  end
end
