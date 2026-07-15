# frozen_string_literal: true

require "digest"
require_relative "offense"
require_relative "registry"
require_relative "source_snapshot"

module Lumin
  class Worker
    FileResult = Data.define(
      :path, :offenses, :corrected, :diff, :warnings, :error, :content_digest, :fingerprint
    )

    attr_reader :config

    def initialize(config:, registry: Registry)
      @config = config
      @registry = registry
      @rules = build_rules
      @dispatcher = build_dispatcher
    end

    def call(path, fix: false, unsafe: false, dry_run: false)
      if fix
        require_relative "autocorrector"
        result = Autocorrector.new(self).call(path, unsafe: unsafe, dry_run: dry_run)
        return FileResult.new(
          path: path,
          offenses: result.offenses,
          corrected: result.corrected,
          diff: result.diff,
          warnings: result.warnings,
          error: nil,
          content_digest: result.content_digest,
          fingerprint: result.fingerprint
        )
      end

      snapshot = SourceSnapshot.read(path)
      source = Astel::SourceFile.from_string(
        snapshot.source, path: path, version: @config.target_ruby
      )
      FileResult.new(
        path: path,
        offenses: lint_source(source),
        corrected: false,
        diff: nil,
        warnings: [],
        error: nil,
        content_digest: Digest::SHA256.hexdigest(snapshot.source),
        fingerprint: snapshot.fingerprint
      )
    rescue StandardError => error
      FileResult.new(
        path: path,
        offenses: [],
        corrected: false,
        diff: nil,
        warnings: [],
        error: "#{error.class}: #{error.message}",
        content_digest: nil,
        fingerprint: nil
      )
    end

    def lint_source(source)
      return syntax_offenses(source) unless source.valid?

      @rules.each { |rule| rule.begin_source(source) }
      @dispatcher.run(source.ast)
      @rules.flat_map(&:offenses)
    end

    private

    def build_rules
      @config.enabled_rules(@registry).map do |_name, rule_class, settings|
        rule_class.new(settings.reject { |key, _value| key == :enabled })
      end
    end

    def build_dispatcher
      dispatcher = Astel::Dispatcher.new
      @rules.each do |rule|
        rule.class.subscriptions.map(&:first).uniq.each do |node_type|
          dispatcher.on(node_type) { |node| rule.dispatch(node_type, node) }
        end
      end
      dispatcher
    end

    def syntax_offenses(source)
      source.errors.map do |error|
        Offense.new(
          path: source.path,
          location: error.location,
          rule_name: "Lint/Syntax",
          message: error.message
        )
      end
    end
  end
end
