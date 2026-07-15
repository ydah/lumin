# frozen_string_literal: true

require "astel"

module Lumin
  class Offense
    attr_reader :path, :location, :rule_name, :message, :safe, :source_line, :correction

    def initialize(path:, location:, rule_name:, message:, correctable: false, safe: true, source_line: nil,
                   correction: nil)
      @path = path.to_s.freeze
      @location = Astel::Location.from(location)
      @rule_name = rule_name.to_s.freeze
      @message = message.to_s.freeze
      @correctable = correctable
      @safe = safe
      @source_line = source_line&.freeze
      @correction = correction
    end

    def correctable?
      @correctable
    end

    def with_path(path)
      self.class.new(**to_h.merge(path: path))
    end

    def to_h
      {
        path: path,
        location: location,
        rule_name: rule_name,
        message: message,
        correctable: correctable?,
        safe: safe,
        source_line: source_line
      }
    end

    def ==(other)
      other.is_a?(self.class) && to_h == other.to_h
    end
    alias eql? ==

    def hash
      to_h.hash
    end

    def marshal_dump
      to_h
    end

    def marshal_load(attributes)
      initialize(**attributes)
    end
  end
end
