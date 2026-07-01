module Ai
  class EvidenceAnchor
    TIER_A = :tier_a
    TIER_B = :tier_b
    TIER_C = :tier_c

    attr_reader :page, :quote, :context_before, :context_after, :rects, :char_range, :anchor_id, :source, :extractor, :tier

    def initialize(page:, quote:, context_before: nil, context_after: nil, rects: nil, char_range: nil, anchor_id: nil, source: nil, extractor: nil, occurrence_index: 0)
      @page = page
      @quote = quote
      @context_before = context_before
      @context_after = context_after
      @rects = rects || []
      @char_range = char_range
      @anchor_id = anchor_id || generate_anchor_id
      @source = source || "pdf_text"
      @extractor = extractor
      @occurrence_index = occurrence_index
      @tier = determine_tier
    end

    def tier_a?
      @tier == TIER_A
    end

    def tier_b?
      @tier == TIER_B
    end

    def tier_c?
      @tier == TIER_C
    end

    def to_hash
      hash = {
        page: @page,
        quote: @quote,
        source: @source,
        anchor_id: @anchor_id
      }

      hash[:context_before] = @context_before if @context_before
      hash[:context_after] = @context_after if @context_after
      hash[:rects] = @rects if @rects.any?
      hash[:char_range] = @char_range if @char_range
      hash[:extractor] = @extractor if @extractor
      hash[:occurrence_index] = @occurrence_index if @occurrence_index > 0

      hash
    end

    def self.from_resolver_result(resolver_result, extractor: nil)
      return nil unless resolver_result

      new(
        page: resolver_result[:page],
        quote: resolver_result[:quote],
        context_before: resolver_result[:context_before],
        context_after: resolver_result[:context_after],
        rects: resolver_result[:rects],
        char_range: resolver_result[:char_range],
        anchor_id: resolver_result[:anchor_id],
        source: resolver_result[:source],
        extractor: extractor
      )
    end

    def self.create_tier_b(page:, quote:, context_before: nil, context_after: nil, occurrence_index: 0, extractor: nil)
      new(
        page: page,
        quote: quote,
        context_before: context_before,
        context_after: context_after,
        occurrence_index: occurrence_index,
        extractor: extractor
      )
    end

    def self.create_tier_c(anchor_id:, char_range:, extractor: nil)
      new(
        page: nil,
        quote: nil,
        anchor_id: anchor_id,
        char_range: char_range,
        extractor: extractor
      )
    end

    private

    def determine_tier
      return TIER_A if @rects&.any? && @page
      return TIER_B if @page && @quote
      TIER_C
    end

    def generate_anchor_id
      if @char_range
        "ev_#{@page || '?'}_#{@char_range[0].to_s.rjust(5, '0')}"
      else
        "ev_#{@page || '?'}_#{Time.now.to_i}"
      end
    end
  end
end
