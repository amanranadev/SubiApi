module Ai
  class EvidenceResolver
    def initialize(canonical_text, pdf_path_or_file: nil)
      @canonical_text = canonical_text
      @location_resolver = pdf_path_or_file ? PdfLocationResolver.new(pdf_path_or_file, canonical_text) : nil
    end

    def resolve_evidence_for_fact(fact, extractor: nil)
      return [] unless fact

      evidence_anchors = []

      raw_text_span = fact[:raw_text_span] || fact[:evidence] || ""
      return [] if raw_text_span.nil? || raw_text_span.strip.empty?

      quote = extract_quote_from_span(raw_text_span, fact[:value])
      return [] if quote.nil? || quote.strip.empty?

      if @location_resolver
        resolver_result = @location_resolver.resolve_quote_to_location(
          quote,
          context_before: extract_context_before(raw_text_span),
          context_after: extract_context_after(raw_text_span)
        )

        if resolver_result
          anchor = EvidenceAnchor.from_resolver_result(resolver_result, extractor: extractor || fact[:source])
          evidence_anchors << anchor if anchor
        end
      end

      if evidence_anchors.empty?
        page = fact[:page] || estimate_page_from_fact(fact)
        anchor = EvidenceAnchor.create_tier_b(
          page: page,
          quote: quote,
          context_before: extract_context_before(raw_text_span),
          context_after: extract_context_after(raw_text_span),
          extractor: extractor || fact[:source]
        )
        evidence_anchors << anchor
      end

      evidence_anchors
    end

    def resolve_evidence_for_match(match_data, text, extractor: nil, page: nil)
      return [] unless match_data

      quote = match_data[0] || match_data.to_s
      return [] if quote.nil? || quote.strip.empty?

      char_start = match_data.begin(0)
      char_end = match_data.end(0)

      if @location_resolver
        resolver_result = @location_resolver.resolve_char_range_to_location(char_start, char_end)
        if resolver_result
          anchor = EvidenceAnchor.from_resolver_result(resolver_result, extractor: extractor)
          return [ anchor ] if anchor
        end
      end

      context_before = extract_context_from_text(text, char_start, :before)
      context_after = extract_context_from_text(text, char_end, :after)

      page ||= estimate_page_from_position(char_start)

      anchor = EvidenceAnchor.create_tier_b(
        page: page,
        quote: quote,
        context_before: context_before,
        context_after: context_after,
        extractor: extractor
      )

      [ anchor ]
    end

    private

    def extract_quote_from_span(span, value)
      return nil if span.nil? || span.strip.empty?

      value_str = value.to_s.strip
      return nil if value_str.empty?

      normalized_span = normalize_for_search(span)
      normalized_value = normalize_for_search(value_str)

      if normalized_span.include?(normalized_value)
        start_pos = normalized_span.index(normalized_value)
        end_pos = start_pos + normalized_value.length

        original_start = map_normalized_to_original(span, normalized_span, start_pos)
        original_end = map_normalized_to_original(span, normalized_span, end_pos)

        span[original_start...original_end]&.strip
      else
        span[0..[ 200, span.length ].min].strip
      end
    end

    def normalize_for_search(text)
      return "" if text.nil?
      text.downcase.gsub(/\s+/, " ")
    end

    def map_normalized_to_original(original, normalized, normalized_pos)
      return 0 if normalized_pos <= 0
      return original.length if normalized_pos >= normalized.length

      original_pos = 0
      normalized_pos.times do |i|
        while original_pos < original.length &&
              normalize_for_search(original[original_pos]) != normalized[i]
          original_pos += 1
        end
        original_pos += 1
      end

      original_pos
    end

    def extract_context_before(span, window: 80)
      return nil if span.nil? || span.length <= window
      span[0...[ window, span.length ].min].strip
    end

    def extract_context_after(span, window: 80)
      return nil if span.nil? || span.length <= window
      span[-[ window, span.length ].min..-1].strip
    end

    def extract_context_from_text(text, position, direction, window: 80)
      return nil if text.nil? || position.nil?

      if direction == :before
        start = [ position - window, 0 ].max
        text[start...position].strip
      else
        end_pos = [ position + window, text.length ].min
        text[position...end_pos].strip
      end
    end

    def estimate_page_from_fact(fact)
      fact[:page] || 1
    end

    def estimate_page_from_position(position)
      return 1 if position.nil? || @canonical_text.nil?

      chars_per_page = @canonical_text.length / 10.0
      page = (position / chars_per_page).ceil
      [ 1, [ page, 20 ].min ].max
    end
  end
end
