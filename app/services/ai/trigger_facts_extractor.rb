module Ai
  class TriggerFactsExtractor
    def initialize(evidence_index, evidence_resolver: nil)
      @evidence_index = evidence_index
      @normalized_text = evidence_index.instance_variable_get(:@normalized_text) || ""
      @evidence_resolver = evidence_resolver
    end

    def extract_triggers(canonical_text)
      triggers = []

      # Extract Closing Date first (to use as context for MA)
      closing_trigger = extract_closing_date(canonical_text)
      triggers << closing_trigger if closing_trigger

      # Extract Mutual Acceptance Date (use closing date as context if available)
      context_year = closing_trigger&.date&.year
      ma_trigger = extract_mutual_acceptance(canonical_text, context_year: context_year)
      triggers << ma_trigger if ma_trigger

      # Extract Offer Date (optional)
      offer_trigger = extract_offer_date(canonical_text)
      triggers << offer_trigger if offer_trigger

      # Extract Effective Date (if present in forms)
      effective_trigger = extract_effective_date(canonical_text)
      triggers << effective_trigger if effective_trigger

      Rails.logger.info("TriggerFactsExtractor: Extracted #{triggers.length} trigger facts: #{triggers.map(&:to_s).join(', ')}")
      triggers
    end

    private

    def extract_mutual_acceptance(canonical_text, context_year: nil)
      candidates = []

      # Strategy 1: Date next to "Mutual Acceptance" label (highest precedence)
      patterns = [
        /mutual\s+acceptance\s+date[:\s]*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i,
        /mutual\s+acceptance[:\s]*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i,
        /(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})[:\s]*mutual\s+acceptance/i
      ]

      patterns.each do |pattern|
        canonical_text.scan(pattern) do |match|
          date_str = match.is_a?(Array) ? match[0] : match
          match_data = Regexp.last_match
          date = DateCalculationService.parse_date(date_str, context_year: context_year)
          next unless date && valid_date?(date)

          window = extract_context_window(match_data, canonical_text, 100)
          confidence = calculate_label_proximity_confidence(window, "mutual acceptance")
          page = estimate_page(match_data.begin(0), canonical_text)

          candidates << {
            date: date,
            confidence: confidence,
            evidence: {
              snippet: window,
              page: page,
              method: "label_proximity"
            },
            source: "trigger_facts_extractor"
          }
        end
      end

      # Strategy 2: Signature block with both parties signed
      signature_trigger = extract_from_signature_block(canonical_text, "mutual_acceptance", context_year: context_year)
      candidates << signature_trigger if signature_trigger

      # Strategy 3: First occurrence near "mutual acceptance" phrase
      if candidates.empty?
        first_occurrence = extract_first_occurrence_near_phrase(canonical_text, "mutual acceptance", context_year: context_year)
        candidates << first_occurrence if first_occurrence
      end

      # Select best candidate based on precedence
      best = select_best_candidate(candidates, "mutual_acceptance")
      return nil unless best

      TriggerFact.new(
        type: :mutual_acceptance,
        date: best[:date],
        evidence: best[:evidence],
        confidence: best[:confidence],
        source: best[:source]
      )
    end

    def extract_closing_date(canonical_text)
      candidates = []

      # Strategy 1: Date next to "Closing Date" label
      patterns = [
        /closing\s+date[:\s]*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i,
        /closing[:\s]*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i,
        /(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})[:\s]*closing\s+date/i
      ]

      patterns.each do |pattern|
        canonical_text.scan(pattern) do |match|
          date_str = match.is_a?(Array) ? match[0] : match
          match_data = Regexp.last_match
          date = DateCalculationService.parse_date(date_str)
          next unless date && valid_date?(date)

          window = extract_context_window(match_data, canonical_text, 100)
          confidence = calculate_label_proximity_confidence(window, "closing date")
          page = estimate_page(match_data.begin(0), canonical_text)

          candidates << {
            date: date,
            confidence: confidence,
            evidence: {
              snippet: window,
              page: page,
              method: "label_proximity"
            },
            source: "trigger_facts_extractor"
          }
        end
      end

      # Strategy 2: Look in header section (first 2000 chars)
      header_text = canonical_text[0, 2000]
      header_match = header_text.match(/closing[:\s]*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i)
      if header_match
        date = DateCalculationService.parse_date(header_match[1])
        if date && valid_date?(date)
          candidates << {
            date: date,
            confidence: 0.75,
            evidence: {
              snippet: header_match[0],
              page: 1,
              method: "header_section"
            },
            source: "trigger_facts_extractor"
          }
        end
      end

      best = select_best_candidate(candidates, "closing")
      return nil unless best

      TriggerFact.new(
        type: :closing,
        date: best[:date],
        evidence: best[:evidence],
        confidence: best[:confidence],
        source: best[:source]
      )
    end

    def extract_offer_date(canonical_text)
      # Optional: Extract offer date if present
      # Look for "Offer Date" or "Date:" in header
      header_text = canonical_text[0, 2000]
      patterns = [
        /offer\s+date[:\s]*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i,
        /date[:\s]*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})[^\/]*offer/i
      ]

      patterns.each do |pattern|
        match = header_text.match(pattern)
        next unless match

        date = DateCalculationService.parse_date(match[1])
        next unless date && valid_date?(date)

        return TriggerFact.new(
          type: :offer_date,
          date: date,
          evidence: {
            snippet: match[0],
            page: 1,
            method: "header_section"
          },
          confidence: 0.7,
          source: "trigger_facts_extractor"
        )
      end

      nil
    end

    def extract_effective_date(canonical_text)
      # Look for "Effective Date" in addenda or forms
      patterns = [
        /effective\s+date[:\s]*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i,
        /(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})[:\s]*effective\s+date/i
      ]

      patterns.each do |pattern|
        canonical_text.scan(pattern) do |match|
          date_str = match.is_a?(Array) ? match[0] : match
          match_data = Regexp.last_match
          date = DateCalculationService.parse_date(date_str)
          next unless date && valid_date?(date)

          window = extract_context_window(match_data, canonical_text, 100)
          page = estimate_page(match_data.begin(0), canonical_text)

          return TriggerFact.new(
            type: :effective_date,
            date: date,
            evidence: {
              snippet: window,
              page: page,
              method: "label_proximity"
            },
            confidence: 0.75,
            source: "trigger_facts_extractor"
          )
        end
      end

      nil
    end

    def extract_from_signature_block(canonical_text, trigger_type, context_year: nil)
      # Look for signature blocks with both parties
      signature_patterns = [
        /(?:buyer|seller).*?signature.*?(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4}).*?(?:buyer|seller).*?signature.*?(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i,
        /signed\s+by\s+all\s+parties.*?(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i
      ]

      signature_patterns.each do |pattern|
        match = canonical_text.match(pattern)
        next unless match

        # For mutual acceptance, prefer the later date (when both parties signed)
        if trigger_type == "mutual_acceptance" && match[2]
          date = DateCalculationService.parse_date(match[2], context_year: context_year)
        else
          date = DateCalculationService.parse_date(match[1], context_year: context_year)
        end

        next unless date && valid_date?(date)

        window = extract_context_window(match, canonical_text, 200)
        page = estimate_page(match.begin(0), canonical_text)

        return {
          date: date,
          confidence: 0.8,
          evidence: {
            snippet: window,
            page: page,
            method: "signature_block"
          },
          source: "trigger_facts_extractor"
        }
      end

      nil
    end

    def extract_first_occurrence_near_phrase(canonical_text, phrase, context_year: nil)
      # Find first occurrence of phrase, then look for nearby dates
      phrase_pos = canonical_text.downcase.index(phrase.downcase)
      return nil unless phrase_pos

      # Look for dates within 200 chars of phrase
      window_start = [ phrase_pos - 100, 0 ].max
      window_end = [ phrase_pos + phrase.length + 100, canonical_text.length ].min
      window = canonical_text[window_start..window_end]

      date_match = window.match(/(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/)
      return nil unless date_match

      date = DateCalculationService.parse_date(date_match[1], context_year: context_year)
      return nil unless date && valid_date?(date)

      {
        date: date,
        confidence: 0.65,
        evidence: {
          snippet: window,
          page: estimate_page(phrase_pos, canonical_text),
          method: "phrase_proximity"
        },
        source: "trigger_facts_extractor"
      }
    end

    def select_best_candidate(candidates, trigger_type)
      return nil if candidates.empty?

      # Sort by confidence, then by method precedence
      candidates.sort_by do |c|
        method_precedence = {
          "label_proximity" => 1,
          "signature_block" => 2,
          "header_section" => 3,
          "phrase_proximity" => 4
        }
        precedence = method_precedence[c[:evidence][:method]] || 99
        [ -c[:confidence], precedence ]
      end.first
    end

    def calculate_label_proximity_confidence(window, label)
      return 0.5 if window.nil?

      window_lower = window.downcase
      label_lower = label.downcase

      # Higher confidence if label appears in window
      if window_lower.include?(label_lower)
        # Boost if label is very close (within 20 chars)
        label_pos = window_lower.index(label_lower)
        date_pos = window.index(/\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4}/)
        if label_pos && date_pos
          distance = (label_pos - date_pos).abs
          return 0.95 if distance < 20
          return 0.85 if distance < 50
          return 0.75
        end
        return 0.8
      end

      0.6
    end

    def extract_context_window(match_data, text, size)
      start_pos = [ match_data.begin(0) - size, 0 ].max
      end_pos = [ match_data.end(0) + size, text.length ].min
      text[start_pos..end_pos]
    end

    def estimate_page(position, text)
      # Rough estimate: assume ~3000 chars per page
      (position / 3000.0).ceil
    end

    def valid_date?(date)
      return false unless date.is_a?(Date)

      # Check year is reasonable (1900-2099)
      return false unless date.year >= 1900 && date.year <= 2099

      # Additional validation: check if date is too far in past (more than 5 years ago)
      # or too far in future (more than 2 years from now)
      current_year = Date.today.year
      if date.year < (current_year - 5)
        Rails.logger.warn("TriggerFactsExtractor: Date #{date.strftime("%m-%d-%Y")} is more than 5 years in the past, may be incorrect")
        # Still allow it but log warning
      end

      if date.year > (current_year + 2)
        Rails.logger.warn("TriggerFactsExtractor: Date #{date.strftime("%m-%d-%Y")} is more than 2 years in the future, may be incorrect")
        # Still allow it but log warning
      end

      true
    end
  end
end
