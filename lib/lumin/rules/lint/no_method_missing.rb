# frozen_string_literal: true

require_relative "../../rule"

module Lumin
  module Rules
    module Lint
      class NoMethodMissing < Rule
        MSG = "avoid defining method_missing"
        PATTERN = Astel::NodePattern.compile("(def_node name: :method_missing)")

        on :def_node do |node|
          add_offense(node.name_loc, message: MSG) if PATTERN.match?(node)
        end
      end
    end
  end
end
