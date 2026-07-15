# frozen_string_literal: true

module Lumin
  module Formatters
    class Text
      def format(offenses)
        @lines_by_path = {}
        offenses.map { |offense| format_offense(offense) }.join("\n")
      end

      private

      def format_offense(offense)
        location = offense.location
        marker = offense.correctable? ? " [correctable]" : ""
        heading = "#{offense.path}:#{location.start_line}:#{location.start_column + 1}: " \
                  "#{offense.rule_name}: #{offense.message}#{marker}"
        source_line = offense.source_line || source_line_for(offense)
        return heading unless source_line

        width = [location.end_column - location.start_column, 1].max
        "#{heading}\n  #{source_line}\n  #{' ' * location.start_column}#{'^' * width}"
      end

      def source_line_for(offense)
        lines = @lines_by_path[offense.path] ||= File.readlines(offense.path, chomp: true)
        lines[offense.location.start_line - 1]
      rescue SystemCallError, EncodingError
        nil
      end
    end
  end
end
