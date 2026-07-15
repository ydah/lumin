# frozen_string_literal: true

require "yaml"

module Lumin
  class Config
    class Loader
      def initialize
        @loading = []
      end

      def load_file(path)
        expanded = File.expand_path(path)
        if @loading.include?(expanded)
          raise ConfigError, "configuration inheritance cycle: #{expanded}"
        end

        @loading << expanded
        raw = YAML.safe_load_file(expanded, permitted_classes: [], permitted_symbols: [], aliases: false) || {}
        raise ConfigError, "configuration root must be a mapping" unless raw.is_a?(Hash)

        raw = Config.stringify_keys(raw)
        inherited = Array(raw.delete("inherit_from")).reduce({}) do |merged, reference|
          Config.deep_merge(merged, load_file(resolve(reference, File.dirname(expanded))))
        end
        Config.deep_merge(inherited, raw)
      rescue Psych::Exception => error
        raise ConfigError, "cannot load #{expanded}: #{error.message}"
      ensure
        @loading.delete(expanded) if expanded
      end

      private

      def resolve(reference, directory)
        raise ConfigError, "inherit_from entries must be strings" unless reference.is_a?(String)

        candidate = File.expand_path(reference, directory)
        return candidate if File.file?(candidate)

        specification = Gem::Specification.find_by_name(reference)
        gem_config = [File.join(specification.full_gem_path, ".lumin.yml"),
                      File.join(specification.full_gem_path, "config", "lumin.yml")].find { |path| File.file?(path) }
        return gem_config if gem_config

        raise ConfigError, "#{reference} does not provide a Lumin configuration"
      rescue Gem::MissingSpecError
        raise ConfigError, "cannot resolve inherited configuration: #{reference}"
      end
    end
  end
end
