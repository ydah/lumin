# frozen_string_literal: true

require_relative "formatters/text"
require_relative "formatters/json"
require_relative "formatters/github"

module Lumin
  class CLI
    FORMATTERS = {
      "text" => Formatters::Text,
      "json" => Formatters::Json,
      "github" => Formatters::Github
    }.freeze
  end
end
