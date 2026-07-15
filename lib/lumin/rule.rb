# frozen_string_literal: true

require "astel"
require_relative "offense"
require_relative "registry"

module Lumin
  class Rule
    class << self
      def inherited(subclass)
        super
        Registry.register(subclass)
      end

      def on(node_type, &block)
        raise ArgumentError, "callback is required" unless block

        subscriptions << [node_type.to_sym, block]
      end

      def on_new_source(&block)
        raise ArgumentError, "callback is required" unless block

        source_callbacks << block
      end

      def subscriptions
        @subscriptions ||= []
      end

      def source_callbacks
        @source_callbacks ||= []
      end

      def default_config(values = nil)
        @default_config = symbolize(values).freeze if values
        @default_config ||= {}.freeze
      end

      def safe(value = nil)
        @safe = value unless value.nil?
        @safe.nil? ? true : @safe
      end

      def validate_config(&block)
        @config_validator = block if block
        @config_validator
      end

      def configuration_error(settings)
        validator = validate_config
        validator&.call(settings)
      end

      private

      def symbolize(hash)
        hash.to_h { |key, value| [key.to_sym, value] }
      end
    end

    attr_reader :config, :offenses, :source

    def initialize(config = {})
      @config = self.class.default_config.merge(config.transform_keys(&:to_sym)).freeze
      @offenses = []
      @source = nil
    end

    def begin_source(source)
      @source = source
      @offenses = []
      self.class.source_callbacks.each { |callback| instance_exec(source, &callback) }
      self
    end

    def dispatch(node_type, node)
      self.class.subscriptions.each do |subscribed_type, callback|
        instance_exec(node, &callback) if subscribed_type == node_type
      end
    end

    def add_offense(location, message:, &correction)
      correction = nil if config[:autocorrect] == false
      normalized = Astel::Location.from(location)
      offenses << Offense.new(
        path: source.path,
        location: normalized,
        rule_name: Registry.name_for(self.class),
        message: message,
        correctable: !correction.nil?,
        safe: self.class.safe,
        correction: correction
      )
    end
  end
end
