module Ai
  class TextExtractionUtility
    require_relative "money_parsing"

    FORM_HEADER = /\bForm\s+(?<code>\d{2}[A-Z]{0,2})\b/i

    def self.split_forms(text)
      chunks = {}
      matches = text.to_enum(:scan, FORM_HEADER).map { Regexp.last_match }.to_a
      return chunks if matches.empty?

      matches.each_with_index do |m, idx|
        code = m[:code].upcase
        start_i = m.begin(0)
        end_i = idx + 1 < matches.size ? matches[idx + 1].begin(0) : text.length
        chunks[code] = text[start_i...end_i]
      end

      chunks
    end

    def self.window_around(text, idx, before: 400, after: 600)
      s = [ idx - before, 0 ].max
      e = [ idx + after, text.length ].min
      text[s...e]
    end

    def self.extract_near_label(text, label_regex, type:, form_text: nil)
      search_text = form_text || text
      m = search_text.match(label_regex)
      return { window: nil, raw_candidates: [], label_match: nil } unless m

      win = window_around(search_text, m.begin(0))
      candidates = extract_candidates_by_type(win, type)

      {
        window: win,
        raw_candidates: candidates,
        label_match: m[0]
      }
    end

    def self.extract_candidates_by_type(window, type, context_window: nil)
      return [] unless window

      case type
      when :money
        candidates = window.scan(/\$?\s*\b\d{1,3}(?:[,\s]\d{3})+(?:[.,]\d{2})?\b|\$?\s*\b\d{4,}(?:[.,]\d{2})?\b/).map(&:to_s)
        filter_address_numbers(candidates, context_window || window)
      when :name
        window.scan(/\b[A-Z][a-z]+(?:\s+[A-Z][a-z]+){1,3}\b/).map(&:to_s)
      when :org
        # Match organization names: capitalized words, may include &, ., -, spaces
        # Also handle cases like "eXp Realty 4484" by stopping at trailing numbers
        candidates = window.scan(/\b[A-Z][A-Za-z&.,\- ]{2,60}(?:\s+\d+)?\b/).map(&:to_s)
        # Strip trailing numbers (like MLS office numbers)
        candidates.map { |c| c.sub(/\s+\d+\s*$/, "").strip }
      else
        []
      end
    end

    def self.extract_candidates_by_type_with_context(window, type, context_window)
      extract_candidates_by_type(window, type, context_window: context_window)
    end

    def self.filter_address_numbers(candidates, window)
      return candidates if candidates.empty?

      candidates.reject do |candidate|
        normalized = normalize_money(candidate)
        num = normalized.to_f

        # Use MoneyParsing to check if this looks like currency
        parsed = MoneyParsing.parse_currency_candidate(candidate)

        # If MoneyParsing rejects it (returns nil), filter it out
        if parsed.nil?
          true
        else
          # Additional check: if it's in street context, filter it out
          candidate_pos = window.index(candidate)
          next false unless candidate_pos

          context_after = window[candidate_pos + candidate.length, 100] || ""
          context_before = window[[ candidate_pos - 50, 0 ].max, 50] || ""
          full_context = context_before + candidate + context_after

          MoneyParsing.street_context?(full_context)
        end
      end
    end

    def self.normalize_money(str)
      s = str.to_s
      s = s.gsub(/[^\d.,]/, "")
      s = s.tr(",", "")
      s
    end

    def self.valid_money?(s, min: 1000)
      v = normalize_money(s)
      return false if v.empty?
      num = v.to_f
      num >= min
    end

    def self.valid_name?(s)
      return false if s.include?("_____")
      return false if s.count("_") > 0
      tokens = s.split
      tokens.length >= 2
    end

    def self.valid_org?(s)
      return false if s.include?("_____")
      letters = s.count("A-Za-z")
      return false if letters < 3

      # Reject if it looks like included items (appliances)
      return false if s.match?(/washer|dryer|dishwasher|refrigerator|stove|microwave|fireplace|satellite|security|hot tub|camera|speaker|TV|generator/i)

      # Reject if it contains checkbox markers
      return false if s.match?(/✘|☒|☐|✓|✔/)

      # Reject if it's just punctuation/underscores
      return false if s.match?(/^[;_\s]+$/)

      true
    end

    def self.score_candidate(c, idx_in_list, type:)
      score = 0
      score += 50 if type == :money && valid_money?(c)
      score += 50 if type == :name && valid_name?(c)
      score += 40 if type == :org && valid_org?(c)
      score -= idx_in_list
      score -= 20 if c.match?(/[☐■]/)
      score -= 30 if c.match?(/_{3,}/)

      if type == :money
        normalized = normalize_money(c)
        num = normalized.to_f

        if c.match?(/[,]/)
          score += 30
        end

        if c.match?(/\$/)
          score += 20
        end

        if num >= 100_000
          score += 25
        elsif num >= 50_000
          score += 15
        elsif num < 20_000 && num >= 10_000
          score -= 10
        end
      end

      score
    end

    def self.select_best_candidate(candidates, type:)
      return nil if candidates.empty?

      scored = candidates.map.with_index do |c, idx|
        {
          candidate: c,
          score: score_candidate(c, idx, type: type)
        }
      end

      best = scored.max_by { |s| s[:score] }
      return nil if best[:score] <= 0

      best[:candidate]
    end

    def self.extract_with_label_anchor(text, label_regex, type:, form_text: nil, min_value: nil)
      search_text = form_text || text
      m = search_text.match(label_regex)
      return nil unless m

      label_pos = m.begin(0)
      label_end = m.end(0)

      # PRIORITY 1: Same-line extraction (most reliable for PSA table layouts)
      # Extract the remainder of the line containing the label
      line_start = search_text.rindex(/\n/, label_pos) || 0
      line_end = search_text.index(/\n/, label_end) || search_text.length
      same_line = search_text[line_start...line_end]

      # Look for money/name/org on the same line AFTER the label
      same_line_after_label = same_line[label_pos - line_start..-1] || ""
      # For address filtering, use a wider context window
      context_window = window_around(search_text, label_pos, before: 100, after: 100)
      same_line_candidates = extract_candidates_by_type_with_context(same_line_after_label, type, context_window)

      if same_line_candidates.any? && type == :money
        # For money, prefer same-line candidates
        best = select_best_candidate(same_line_candidates, type: type)
        if best
          normalized = normalize_money(best)
          min = min_value || 1000
          if valid_money?(normalized, min: min)
            return {
              value: normalized,
              evidence_text: same_line,
              label_match: m[0],
              confidence: 0.95, # Higher confidence for same-line matches
              method: "same_line_extraction",
              candidates: same_line_candidates
            }
          end
        end
      end

      # PRIORITY 2: Fallback to window-based extraction
      result = extract_near_label(text, label_regex, type: type, form_text: form_text)
      return nil if result[:raw_candidates].empty?

      candidates = result[:raw_candidates]
      best = select_best_candidate(candidates, type: type)

      if best && type == :money
        normalized = normalize_money(best)
        min = min_value || 1000
        return nil unless valid_money?(normalized, min: min)
        best = normalized
      end

      {
        value: best,
        evidence_text: result[:window],
        label_match: result[:label_match],
        confidence: best ? 0.9 : 0.0,
        method: "label_window_text",
        candidates: candidates
      }
    end
  end
end
