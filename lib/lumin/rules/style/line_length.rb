# frozen_string_literal: true

require_relative "../../rule"

module Lumin
  module Rules
    module Style
      class LineLength < Rule
        MSG = "line is too long"
        CHARACTER_BOUNDARY_PATTERN = /\G/
        default_config max: 120
        validate_config do |settings|
          "max must be greater than zero" if settings.fetch(:max, 120) <= 0
        end

        on_new_source do |source|
          code = source.source
          max = Integer(config.fetch(:max))

          if code.ascii_only?
            inspect_ascii_lines(code, max)
          else
            inspect_multibyte_lines(code, max)
          end
        end

        private

        def inspect_ascii_lines(code, max)
          byte_offset = 0
          line_number = 1
          source_bytesize = code.bytesize

          while byte_offset < source_bytesize
            newline = code.index("\n", byte_offset)
            raw_end_byte = newline || source_bytesize
            trailing_cr = raw_end_byte > byte_offset && code.getbyte(raw_end_byte - 1) == 0x0D
            content_end_byte = raw_end_byte - (trailing_cr ? 1 : 0)
            content_length = content_end_byte - byte_offset

            if content_length > max
              add_line_offense(byte_offset + max, content_end_byte, line_number, content_length, max)
            end

            byte_offset = newline ? newline + 1 : source_bytesize
            line_number += 1
          end
        end

        def inspect_multibyte_lines(code, max)
          byte_offset = 0
          line_number = 1

          code.each_line do |line|
            line_bytesize = line.bytesize
            has_newline = line.getbyte(line_bytesize - 1) == 0x0A
            content_bytesize = line_bytesize - (has_newline ? 1 : 0)
            trailing_cr = content_bytesize.positive? && line.getbyte(content_bytesize - 1) == 0x0D
            content_bytesize -= 1 if trailing_cr
            content_length = line.length - (has_newline ? 1 : 0) - (trailing_cr ? 1 : 0)

            if content_length > max
              start_offset = if content_bytesize == content_length
                               byte_offset + max
                             elsif !line.valid_encoding?
                               byte_offset + invalid_encoding_cutoff(line, max)
                             else
                               boundary = CHARACTER_BOUNDARY_PATTERN.match(line, max)
                               byte_offset + boundary.byteoffset(0).fetch(1)
                             end
              add_line_offense(
                start_offset, byte_offset + content_bytesize, line_number, content_length, max
              )
            end

            byte_offset += line_bytesize
            line_number += 1
          end
        end

        def invalid_encoding_cutoff(line, max)
          bytesize = 0
          characters = 0
          line.each_char do |character|
            break if characters == max

            bytesize += character.bytesize
            characters += 1
          end
          bytesize
        end

        def add_line_offense(start_offset, end_offset, line_number, content_length, max)
          add_offense(
            Astel::Location.new(
              start_offset: start_offset,
              end_offset: end_offset,
              start_line: line_number,
              start_column: max,
              end_line: line_number,
              end_column: content_length
            ),
            message: "#{MSG} [#{content_length}/#{max}]"
          )
        end
      end
    end
  end
end
