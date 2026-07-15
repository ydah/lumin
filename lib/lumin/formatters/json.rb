# frozen_string_literal: true

require "json"

module Lumin
  module Formatters
    class Json
      def format(offenses)
        JSON.generate(offenses.map { |offense| serialize(offense) })
      end

      private

      def serialize(offense)
        location = offense.location
        {
          path: offense.path,
          rule: offense.rule_name,
          message: offense.message,
          correctable: offense.correctable?,
          safe: offense.safe,
          location: {
            start_line: location.start_line,
            start_column: location.start_column,
            end_line: location.end_line,
            end_column: location.end_column
          }
        }
      end
    end
  end
end
