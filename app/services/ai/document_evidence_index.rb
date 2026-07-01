module Ai
  class DocumentEvidenceIndex
    attr_reader :date_tokens, :number_tokens, :text_segments, :form_boundaries

    def initialize(text_content, coordinates: nil)
      @text_content = text_content
      @coordinates = coordinates
      @date_tokens = []
      @number_tokens = []
      @text_segments = []
      @form_boundaries = []
      @normalized_text = nil
    end

    def build_index
      normalize_text
      extract_date_tokens
      extract_number_tokens
      identify_form_boundaries
      segment_text
      self
    end

    def find_dates_in_context(context_text, window: 120)
      context_lower = context_text.downcase
      @date_tokens.select do |token|
        token[:context_snippet].downcase.include?(context_lower) ||
          context_lower.include?(token[:raw].downcase)
      end
    end

    def find_numbers_in_context(context_text, window: 120)
      context_lower = context_text.downcase
      @number_tokens.select do |token|
        token[:context_snippet].downcase.include?(context_lower) ||
          context_lower.include?(token[:raw].downcase)
      end
    end

    def find_tokens_near_text(search_text, position, type: :number, window: 200)
      search_lower = search_text.downcase
      tokens = type == :date ? @date_tokens : @number_tokens

      tokens.select do |token|
        # Check if token is near the position
        distance = (token[:position] - position).abs
        distance <= window && (
          token[:context_snippet].downcase.include?(search_lower) ||
          search_lower.include?(token[:raw].downcase)
        )
      end
    end

    def get_section_hint(position)
      @form_boundaries.each do |boundary|
        return boundary[:form_name] if position >= boundary[:start] && position <= boundary[:end]
      end
      "Main PSA"
    end

    private

    def normalize_text
      return (@normalized_text = "") if @text_content.nil?

      normalized = @text_content.to_s.dup
      normalized.force_encoding("UTF-8")
      unless normalized.valid_encoding?
        normalized = normalized.encode("UTF-8", invalid: :replace, undef: :replace, replace: " ")
      end

      normalized.gsub!(/Buyer9s/, "Buyer's")
      normalized.gsub!(/Seller9s/, "Seller's")
      normalized.gsub!(/Buyer9/, "Buyer'")
      normalized.gsub!(/Seller9/, "Seller'")

      normalized.gsub!(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/, " ")

      normalized.gsub!(/(\d{1,2}[\/-]\d{1,2}[\/-]\d{2,3})\s+(\d{1,2})\b/, '\1\2')

      normalized.gsub!(/\s+/, " ")
      normalized.gsub!(/_{3,}/, "_____")
      normalized.gsub!(/\(cid:\d+\)/i, "")
      normalized.gsub!(/(\d+)_+/, '\1')
      normalized.gsub!(/_+(\d+)/, '\1')

      normalized.gsub!(/\b(\d+)\s*O\s+days?\b/i, '\1 0 days')
      normalized.gsub!(/\b(\d+)\s*I\s+days?\b/i, '\1 1 days')

      @normalized_text = normalized
    end

    def extract_date_tokens
      date_patterns = [
        /\b(\d{1,2}[\/-]\d{1,2}[\/-]\d{2,4})\b/,
        /\b(\d{1,2}[\/-]\d{1,2}[\/-]\d{2,3}\s+\d{1,2})\b/,
        /\b([A-Z][a-z]+\s+\d{1,2},?\s+\d{4})\b/,
        /\b(\d{1,2}\s+[A-Z][a-z]+\s+\d{4})\b/
      ]

      date_patterns.each do |pattern|
        @normalized_text.scan(pattern) do |match|
          match_data = Regexp.last_match
          raw = match[0]
          position = match_data.begin(0)

          context_start = [ position - 120, 0 ].max
          context_end = [ position + raw.length + 120, @normalized_text.length ].min
          context = @normalized_text[context_start...context_end]

          cleaned_raw = raw.gsub(/\s+/, "")
          parsed = parse_date(cleaned_raw)

          @date_tokens << {
            raw: raw,
            parsed: parsed,
            position: position,
            page: estimate_page(position),
            context_snippet: context.strip,
            section_hint: get_section_hint(position)
          }
        end
      end

      @date_tokens.uniq! { |t| [ t[:raw], t[:position] ] }
    end

    def extract_number_tokens
      number_patterns = [
        /(\d+)\s+days?\b/i,
        /(\d+)\s+business\s+days?\b/i,
        /within\s+(\d+)\s+days?\b/i,
        /(\d+)\s+days?\s+after\b/i,
        /(\d+)\s+days?\s+before\b/i,
        /(\d+)\s+days?\s+prior\s+to\b/i
      ]

      number_patterns.each do |pattern|
        @normalized_text.scan(pattern) do |match|
          match_data = Regexp.last_match
          raw = match[0]
          number = match[1] || match[0].match(/\d+/)[0]
          position = match_data.begin(0)

          context_start = [ position - 120, 0 ].max
          context_end = [ position + raw.length + 120, @normalized_text.length ].min
          context = @normalized_text[context_start...context_end]

          is_business = raw.match?(/business\s+days?/i)

          @number_tokens << {
            raw: raw,
            number: number.to_i,
            position: position,
            page: estimate_page(position),
            context_snippet: context.strip,
            section_hint: get_section_hint(position),
            is_business_days: is_business,
            is_days: raw.match?(/\bdays?\b/i)
          }
        end
      end

      @number_tokens.uniq! { |t| [ t[:raw], t[:position] ] }
    end

    def identify_form_boundaries
      form_pattern = /\n\s*(Form\s+(\d+[A-Z]*))\b/i
      addenda_pattern = /\b(Addenda|Addendum)\b/i
      authentic_sign_pattern = /\bAuthentisign\s+ID:/i

      boundaries = []

      @normalized_text.scan(form_pattern) do |match|
        form_name = match[0]
        form_num = match[1]
        position = Regexp.last_match.begin(0)

        boundaries << {
          form_name: form_name,
          form_number: form_num,
          start: position,
          end: nil
        }
      end

      @normalized_text.scan(addenda_pattern) do |match|
        position = Regexp.last_match.begin(0)
        boundaries << {
          form_name: "Addenda",
          form_number: nil,
          start: position,
          end: nil
        }
      end

      boundaries = boundaries.sort_by { |b| b[:start] }

      boundaries.each_with_index do |boundary, index|
        next_boundary = boundaries[index + 1]
        boundary[:end] = next_boundary ? next_boundary[:start] - 1 : @normalized_text.length
      end

      @form_boundaries = boundaries
    end

    def find_form_end(start_position)
      next_boundary = @form_boundaries.find { |b| b[:start] > start_position }
      if next_boundary
        next_boundary[:start] - 1
      else
        @normalized_text.length
      end
    end

    def segment_text
      if @form_boundaries.empty?
        @text_segments << {
          text: @normalized_text,
          section_type: "Main PSA",
          start: 0,
          end: @normalized_text.length
        }
        return
      end

      last_pos = 0
      @form_boundaries.each do |boundary|
        if boundary[:start] > last_pos
          @text_segments << {
            text: @normalized_text[last_pos...boundary[:start]],
            section_type: last_pos == 0 ? "Main PSA" : "Transition",
            start: last_pos,
            end: boundary[:start]
          }
        end

        @text_segments << {
          text: @normalized_text[boundary[:start]...boundary[:end]],
          section_type: boundary[:form_name],
          start: boundary[:start],
          end: boundary[:end]
        }

        last_pos = boundary[:end]
      end

      if last_pos < @normalized_text.length
        @text_segments << {
          text: @normalized_text[last_pos..-1],
          section_type: "Transition",
          start: last_pos,
          end: @normalized_text.length
        }
      end
    end

    def parse_date(date_str)
      return nil if date_str.nil?

      date_str = date_str.to_s.strip
      date_str = date_str.gsub(/\s+/, "")

      if date_str.match?(/^\d{1,2}[\/-]\d{1,2}[\/-]\d{2,4}$/)
        parts = date_str.split(/[\/-]/)
        month = parts[0].to_i
        day = parts[1].to_i
        year = parts[2].to_i

        if year < 100
          year += 2000
        elsif year >= 100 && year < 1000
          year += 1000
        end

        begin
          parsed = Date.new(year, month, day)
          if parsed.year < 1900 || parsed.year > 2099
            Rails.logger.warn("DocumentEvidenceIndex: Invalid year #{parsed.year} in date #{date_str}, rejecting")
            return nil
          end
          parsed
        rescue => e
          Rails.logger.warn("DocumentEvidenceIndex: Failed to parse date #{date_str}: #{e.message}")
          nil
        end
      elsif date_str.match?(/^[A-Z][a-z]+\s+\d{1,2},?\s+\d{4}$/)
        begin
          parsed = Date.parse(date_str)
          if parsed.year < 1900 || parsed.year > 2099
            Rails.logger.warn("DocumentEvidenceIndex: Invalid year #{parsed.year} in date #{date_str}, rejecting")
            return nil
          end
          parsed
        rescue => e
          Rails.logger.warn("DocumentEvidenceIndex: Failed to parse date #{date_str}: #{e.message}")
          nil
        end
      else
        nil
      end
    end

    def estimate_page(position)
      return 1 if @coordinates.nil?

      page_breaks = @coordinates[:page_breaks] || []
      page_breaks.each_with_index do |break_pos, idx|
        return idx + 1 if position < break_pos
      end
      page_breaks.length + 1
    end
  end
end
