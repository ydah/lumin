# frozen_string_literal: true

require "set"
require "thread"
require_relative "error"

module Lumin
  module Registry
    BUILTIN_RULE_NAMES = %w[
      Style/FrozenStringLiteral
      Style/LineLength
      Lint/NoMethodMissing
    ].freeze

    class << self
      def register(rule_class)
        classes << rule_class unless classes.include?(rule_class)
        rule_class
      end

      def all
        load_builtin_rules
        ordered_classes.to_h { |rule_class| [name_for(rule_class), rule_class] }.freeze
      end

      def fetch(name)
        all.fetch(name)
      end

      def name_for(rule_class)
        name = rule_class.name
        raise Error, "anonymous rule classes cannot be registered" unless name

        name.sub(/\ALumin::Rules::/, "").gsub("::", "/")
      end

      def register_namespace(namespace, visited = Set.new)
        return if visited.include?(namespace.object_id)

        visited << namespace.object_id
        namespace.constants(false).each do |constant|
          value = namespace.const_get(constant)
          if value.is_a?(Class) && defined?(Lumin::Rule) && value < Lumin::Rule
            register(value)
          elsif value.is_a?(Module)
            register_namespace(value, visited)
          end
        end
      end

      def reset!
        load_builtin_rules
        builtin_mutex.synchronize do
          @classes = []
          @builtins_loaded = true
        end
      end

      private

      def classes
        @classes ||= []
      end

      def ordered_classes
        builtins, extensions = classes.partition do |rule_class|
          BUILTIN_RULE_NAMES.include?(name_for(rule_class))
        end
        builtins.sort_by! { |rule_class| BUILTIN_RULE_NAMES.index(name_for(rule_class)) }
        builtins.concat(extensions)
      end

      def load_builtin_rules
        return if @builtins_loaded

        builtin_mutex.synchronize do
          return if @builtins_loaded

          require_relative "rule"
          require_relative "rules/style/frozen_string_literal"
          require_relative "rules/style/line_length"
          require_relative "rules/lint/no_method_missing"
          @builtins_loaded = true
        end
      end

      def builtin_mutex
        @builtin_mutex ||= Mutex.new
      end
    end
  end
end
