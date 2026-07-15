# frozen_string_literal: true

require_relative "lumin/version"
require_relative "lumin/error"

module Lumin
  autoload :Offense, File.expand_path("lumin/offense", __dir__)
  autoload :Registry, File.expand_path("lumin/registry", __dir__)
  autoload :Rule, File.expand_path("lumin/rule", __dir__)
  autoload :Config, File.expand_path("lumin/config", __dir__)
  autoload :SourceSnapshot, File.expand_path("lumin/source_snapshot", __dir__)
  autoload :CacheManifest, File.expand_path("lumin/cache_manifest", __dir__)
  autoload :Cache, File.expand_path("lumin/cache", __dir__)
  autoload :Autocorrector, File.expand_path("lumin/autocorrector", __dir__)
  autoload :Worker, File.expand_path("lumin/worker", __dir__)
  autoload :ParallelExecutor, File.expand_path("lumin/parallel_executor", __dir__)
  autoload :Runner, File.expand_path("lumin/runner", __dir__)
  autoload :CLI, File.expand_path("lumin/cli", __dir__)

  module Formatters
    autoload :Text, File.expand_path("lumin/formatters/text", __dir__)
    autoload :Json, File.expand_path("lumin/formatters/json", __dir__)
    autoload :Github, File.expand_path("lumin/formatters/github", __dir__)
  end

  module Rules
    module Style
      autoload :FrozenStringLiteral, File.expand_path("lumin/rules/style/frozen_string_literal", __dir__)
      autoload :LineLength, File.expand_path("lumin/rules/style/line_length", __dir__)
    end

    module Lint
      autoload :NoMethodMissing, File.expand_path("lumin/rules/lint/no_method_missing", __dir__)
    end
  end

  def self.register_plugin(namespace)
    Registry.register_namespace(namespace)
  end
end
