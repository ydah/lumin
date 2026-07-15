# frozen_string_literal: true

require "digest"
require "tempfile"
require "astel"
require_relative "error"
require_relative "source_snapshot"

module Lumin
  class Autocorrector
    class CorrectionError < Error; end

    Result = Data.define(:offenses, :corrected, :diff, :warnings, :content_digest, :fingerprint)

    def initialize(worker, max_iterations: 5)
      @worker = worker
      @max_iterations = max_iterations
    end

    def call(path, unsafe: false, dry_run: false)
      snapshot = SourceSnapshot.read(path)
      original = snapshot.source
      current = original
      warnings = []
      iterations = 0
      source = parse(current, path)

      @max_iterations.times do
        iterations += 1
        break unless source.valid?

        offenses = @worker.lint_source(source)
        corrections = offenses.select { |offense| offense.correctable? && (offense.safe || unsafe) }
        break if corrections.empty?

        rewriter = Astel::Rewriter.new(source)
        corrections.each do |offense|
          begin
            offense.correction.call(rewriter)
          rescue Astel::Rewriter::ConflictError
            warnings << "#{path}: skipped conflicting correction for #{offense.rule_name}"
          end
        end
        break if rewriter.edits.empty?

        rewritten = rewriter.rewrite
        break if rewritten == current

        parsed = parse(rewritten, path)
        raise CorrectionError, "autocorrection produced invalid Ruby for #{path}" unless parsed.valid?

        current = rewritten
        source = parsed
      end

      final_offenses = @worker.lint_source(source)
      remaining = final_offenses.any? { |offense| offense.correctable? && (offense.safe || unsafe) }
      if iterations == @max_iterations && remaining
        warnings << "#{path}: autocorrection did not converge after #{@max_iterations} iterations"
      end
      corrected = current != original
      fingerprint = if corrected && !dry_run
                      write_atomically(path, current, expected_fingerprint: snapshot.fingerprint)
                    elsif corrected
                      nil
                    else
                      snapshot.fingerprint
                    end
      Result.new(
        offenses: final_offenses,
        corrected: corrected,
        diff: corrected && dry_run ? unified_diff(path, original, current) : nil,
        warnings: warnings.uniq.freeze,
        content_digest: Digest::SHA256.hexdigest(current),
        fingerprint: fingerprint
      )
    end

    private

    def parse(source, path)
      Astel::SourceFile.from_string(source, path: path, version: @worker.config.target_ruby)
    end

    def write_atomically(path, content, expected_fingerprint:)
      stat = File.stat(path)
      Tempfile.create([".lumin", ".rb"], File.dirname(File.expand_path(path))) do |file|
        file.binmode
        file.write(content)
        file.flush
        file.fsync
        File.chmod(stat.mode, file.path)
        file.close
        unless SourceSnapshot.fingerprint(path) == expected_fingerprint
          raise CorrectionError, "#{path} changed during autocorrection; refusing to overwrite it"
        end
        File.rename(file.path, path)
      end
      written_fingerprint(path, content)
    end

    def written_fingerprint(path, content)
      snapshot = SourceSnapshot.read(path)
      snapshot.fingerprint if snapshot.source == content
    rescue SourceSnapshot::ChangedError, SystemCallError
      nil
    end

    def unified_diff(path, before, after)
      before_lines = before.lines
      after_lines = after.lines
      output = +"--- #{path}\n+++ #{path}\n"
      output << "@@ -1,#{before_lines.length} +1,#{after_lines.length} @@\n"
      before_lines.each do |line|
        output << "-#{line}"
        output << "\n" unless line.end_with?("\n")
      end
      after_lines.each do |line|
        output << "+#{line}"
        output << "\n" unless line.end_with?("\n")
      end
      output
    end
  end
end
