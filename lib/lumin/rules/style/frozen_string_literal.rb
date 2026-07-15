# frozen_string_literal: true

require_relative "../../rule"

module Lumin
  module Rules
    module Style
      class FrozenStringLiteral < Rule
        MSG = "frozen_string_literal magic comment is missing"
        BOM = "\uFEFF"
        MAGIC_COMMENT_PATTERN =
          /\A#[^\S\n]*frozen_string_literal[^\S\n]*:[^\S\n]*true\b/

        on_new_source do |source|
          code = source.source
          next if magic_comment?(code)

          add_offense(source.bof, message: MSG) do |rewriter|
            offset = code.start_with?(BOM) ? BOM.bytesize : 0
            line = 1
            if code.getbyte(offset) == 0x23 && code.getbyte(offset + 1) == 0x21
              newline = offset + 2
              newline += 1 while newline < code.bytesize && code.getbyte(newline) != 0x0A
              if newline < code.bytesize
                offset = newline + 1
                line = 2
              end
            end
            location = Astel::Location.point(
              offset: offset,
              line: line,
              column: 0
            )
            rewriter.insert_before(location, "# frozen_string_literal: true\n\n")
          end
        end

        private

        def magic_comment?(code)
          lines_checked = 0
          code.each_line do |line|
            candidate = line.start_with?(BOM) ? line.delete_prefix(BOM) : line
            return true if candidate.match?(MAGIC_COMMENT_PATTERN)

            lines_checked += 1
            break if lines_checked == 2
          end

          false
        end
      end
    end
  end
end
