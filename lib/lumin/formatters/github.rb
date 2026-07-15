# frozen_string_literal: true

module Lumin
  module Formatters
    class Github
      def format(offenses)
        offenses.map do |offense|
          location = offense.location
          properties = "file=#{escape_property(offense.path)},line=#{location.start_line}," \
                       "col=#{location.start_column + 1},title=#{escape_property(offense.rule_name)}"
          "::error #{properties}::#{escape_data(offense.message)}"
        end.join("\n")
      end

      private

      def escape_property(value)
        escape_data(value).gsub(":", "%3A").gsub(",", "%2C")
      end

      def escape_data(value)
        value.to_s.gsub("%", "%25").gsub("\r", "%0D").gsub("\n", "%0A")
      end
    end
  end
end
