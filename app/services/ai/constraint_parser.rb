module Ai
  class ConstraintParser
    def self.parse_clause_constraint(clause_text, field_key, field_config, trigger_type: nil)
      return nil unless clause_text

      clause_normalized = clause_text.downcase.gsub(/\s+/, " ")

      # Extract offset days
      offset_match = clause_normalized.match(/(\d{1,2})\s+days?/)
      return nil unless offset_match

      offset_days = offset_match[1].to_i

      # Determine day_type: "business days" vs "days" (calendar)
      day_type = if clause_normalized.include?("business days") || clause_normalized.include?("businessday")
        "business"
      else
        "calendar"
      end

      # Determine inclusive/exclusive
      inclusive = if clause_normalized.include?("within")
        true  # "within X days" is inclusive
      elsif clause_normalized.include?("by") || clause_normalized.include?("no later than")
        false  # "by X days" or "no later than" is exclusive
      elsif clause_normalized.include?("after")
        false  # "after X days" is exclusive (start next day)
      else
        # Default: check field_config for hints
        # Rule A with <= 5 days defaults to inclusive per system instructions
        if field_config[:offset_rule] == "A" && offset_days <= 5
          true
        else
          false
        end
      end

      # Determine anchor behavior
      anchor = if clause_normalized.include?("after")
        "day_after_trigger"  # "after mutual acceptance" = start next day
      elsif clause_normalized.include?("on") || clause_normalized.include?("of")
        "day_of_trigger"  # "on the X day of" = same day
      elsif clause_normalized.include?("by") || clause_normalized.include?("no later than")
        "end_of_day"  # "by X days" = end of that day
      else
        "day_after_trigger"  # Default: start next day
      end

      # Determine trigger type
      resolved_trigger_type = trigger_type
      unless resolved_trigger_type
        if clause_normalized.include?("mutual acceptance")
          resolved_trigger_type = "mutual_acceptance"
        elsif clause_normalized.include?("closing") || clause_normalized.include?("closing date")
          resolved_trigger_type = "closing"
        elsif clause_normalized.include?("receipt")
          resolved_trigger_type = "receipt"
        else
          # Fall back to field_config trigger_event
          trigger_event = field_config[:trigger_event] || "mutual_acceptance"
          resolved_trigger_type = trigger_event.to_s.downcase.gsub(/\s+/, "_")
        end
      end

      # Determine direction
      direction = if clause_normalized.include?("before")
        "before"
      else
        "after"
      end

      # Determine constraint type
      constraint_type = if clause_normalized.include?("by the") && clause_normalized.match?(/by\s+the\s+\d+/)
        "absolute_date"  # "by the 15th day of..."
      elsif clause_normalized.include?("no later than")
        "deadline"
      else
        "offset"
      end

      {
        type: constraint_type,
        offset_days: offset_days,
        day_type: day_type,
        anchor: anchor,
        trigger_type: resolved_trigger_type,
        direction: direction,
        inclusive: inclusive,
        source_text: clause_text[0..200]  # Store snippet for debugging
      }
    end
  end
end
