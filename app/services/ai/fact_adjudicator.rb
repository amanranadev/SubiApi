module Ai
  # Resolves conflicting duplicates using deterministic priority rules
  # Records losers in conflicts[] with evidence for auditability
  class FactAdjudicator
    def initialize
      @conflicts = []
    end

    attr_reader :conflicts

    # Adjudicate facts: resolve duplicates, apply priority rules, return canonical facts list
    def adjudicate_facts(facts)
      # Group facts by (form_code, field_key)
      grouped = facts.group_by { |f| [ f[:form_code], f[:field_key] ] }

      canonical_facts = []

      grouped.each do |(form_code, field_key), candidates|
        if candidates.length == 1
          # No conflict, use as-is
          canonical_facts << candidates.first
        else
          # Multiple candidates - apply adjudication rules
          winner, losers = resolve_conflict(candidates, form_code, field_key)
          canonical_facts << winner if winner

          # Record conflicts
          if losers.any? && winner
            @conflicts << {
              field_key: field_key,
              form_code: form_code,
              winner: winner,
              losers: losers,
              reason: winner[:adjudication_reason]
            }
          end
        end
      end

      canonical_facts
    end

    private

    def resolve_conflict(candidates, form_code, field_key)
      # Score each candidate based on priority rules
      scored = candidates.map do |candidate|
        score = calculate_score(candidate, form_code, field_key)
        [ candidate, score ]
      end

      # Sort by score (highest first)
      scored.sort_by! { |_, score| -score }

      winner = scored.first[0]
      losers = scored[1..-1].map { |c, _| c }

      # Add adjudication reason to winner
      if winner
        winner[:adjudication_reason] = determine_reason(winner, losers, form_code, field_key)
      end

      [ winner, losers ]
    end

    def calculate_score(candidate, form_code, field_key)
      score = 0

      # Rule 0: CRITICAL - Lock trigger facts - cannot be overwritten unless override has higher precedence AND higher evidence score
      # Trigger facts are extracted deterministically and should be protected
      if candidate[:source] == "trigger_facts_extractor"
        score += 500  # Very high score to protect trigger facts
      end

      # Rule 0.1: CRITICAL - Null/empty values should NEVER win over actual values
      # This prevents null values from header_extraction from beating real extracted values
      if candidate[:value].nil? || candidate[:value].to_s.strip.empty? || candidate[:value].to_s.match?(/^_{3,}$|^null$/i)
        score -= 200  # Heavy penalty for null/empty values
      end

      # Rule 1: Filled-in value beats default parenthetical
      if candidate[:value] && !candidate[:value].to_s.match?(/^_{3,}$|^null$/i)
        if candidate[:source] == "filled_field" || candidate[:source] == "header_extraction"
          score += 100
        elsif candidate[:source] == "default_fallback"
          score -= 50
        end
      end

      # Rule 2: Specific Term / filled blank beats generic clause
      if candidate[:field_label]&.match?(/Specific Term|¶\d+/)
        score += 50
      end

      # Rule 3: Form 21 beats addenda duplicates for overlapping fields
      if form_code == "21" && candidate[:form_code] == "21"
        score += 30
      elsif form_code != "21" && candidate[:form_code] != "21"
        # Addenda fields should come from their own form
        score += 20 if candidate[:form_code] == form_code
      end

      # Rule 4: Higher evidence quality beats lower
      # BUT: Only if the candidate has a non-null value
      if candidate[:value] && !candidate[:value].to_s.strip.empty? && !candidate[:value].to_s.match?(/^_{3,}$|^null$/i)
        case candidate[:source]
        when "header_extraction", "filled_field"
          score += 40
        when "primary_fact_extraction"
          score += 35  # Primary fact extraction is high quality
        when "evidence_index"
          score += 20
        when "clause_extraction"
          score += 15
        when "llm_fallback"
          score += 10
        when "default_fallback"
          score -= 10
        end
      end

      # Rule 5: Exact anchor phrase + numeric capture beats fuzzy
      if candidate[:raw_text_span] && candidate[:raw_text_span].length < 200
        score += 10  # Tighter span = more precise
      end

      # Rule 6: Prefer earlier pages / header page context
      if candidate[:page] == 1
        score += 5
      elsif candidate[:page] && candidate[:page] < 3
        score += 2
      end

      # Rule 7: Higher confidence (only if value exists)
      if candidate[:value] && !candidate[:value].to_s.strip.empty?
        score += (candidate[:confidence] || 0.5) * 20
      end

      # Rule 8: Domain-specific tie-breakers for deadline constraints
      if candidate[:constraint]
        constraint = candidate[:constraint]

        # Candidate with explicit "business days" wins over implicit
        if constraint[:day_type] == "business"
          score += 15
        end

        # Candidate whose trigger dependency exists and is high-confidence wins
        # (This is checked elsewhere, but we boost score here)
        if constraint[:trigger_type] && constraint[:trigger_type] != "unknown"
          score += 10
        end

        # Candidate with explicit inclusive/exclusive wins over ambiguous
        if constraint[:inclusive] != nil
          score += 5
        end
      end

      # Rule 9: Candidate sourced from correct form section wins
      # (Already handled by Rule 3, but we can add more specificity)
      if candidate[:form_code] == form_code && candidate[:form_number] == form_code
        score += 5
      end

      # Rule 10: Candidate with stronger label proximity wins
      # (Measured by raw_text_span length - shorter = more precise)
      if candidate[:raw_text_span] && candidate[:raw_text_span].length < 150
        score += 8
      elsif candidate[:raw_text_span] && candidate[:raw_text_span].length < 300
        score += 4
      end

      score
    end

    def determine_reason(winner, losers, form_code, field_key)
      reasons = []

      # Trigger facts are protected
      if winner[:source] == "trigger_facts_extractor"
        reasons << "trigger fact (protected, deterministically extracted)"
      end

      if winner[:source] == "filled_field" || winner[:source] == "header_extraction"
        reasons << "filled-in value"
      end

      if winner[:form_code] == "21" && losers.any? { |l| l[:form_code] != "21" }
        reasons << "Form 21 takes precedence over addenda"
      end

      if winner[:source] != "default_fallback" && losers.any? { |l| l[:source] == "default_fallback" }
        reasons << "explicit value beats default"
      end

      if winner[:confidence] && losers.any? { |l| (l[:confidence] || 0) < winner[:confidence] }
        reasons << "higher confidence (#{winner[:confidence]})"
      end

      if winner[:page] == 1 && losers.any? { |l| l[:page] != 1 }
        reasons << "found on page 1 (header context)"
      end

      # Domain-specific reasons for constraints
      if winner[:constraint]
        constraint = winner[:constraint]
        if constraint[:day_type] == "business" && losers.any? { |l| !l[:constraint] || l[:constraint][:day_type] != "business" }
          reasons << "explicit business days specified"
        end
        if constraint[:inclusive] != nil && losers.any? { |l| !l[:constraint] || l[:constraint][:inclusive] == nil }
          reasons << "explicit inclusive/exclusive specified"
        end
      end

      reasons.any? ? reasons.join(", ") : "highest adjudication score"
    end
  end
end
