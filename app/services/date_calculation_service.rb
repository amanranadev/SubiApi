class DateCalculationService
  def self.compute_date_from_rule(conditional_obj, pend_date: nil, close_date: nil, timezone: "America/Los_Angeles")
    return nil unless conditional_obj.is_a?(Hash)

    trigger_event = conditional_obj["triggerEvent"] || conditional_obj["trigger_event"]
    offset_days = conditional_obj["offsetDays"] || conditional_obj["offset_days"]
    offset_rule = conditional_obj["offsetRule"] || conditional_obj["offset_rule"]

    return nil unless trigger_event && offset_days && offset_rule

    # Coerce offset_days to integer to prevent string comparison issues
    offset_days = offset_days.to_i

    base_date = determine_base_date(trigger_event, pend_date, close_date)
    return nil unless base_date

    # Default to inclusive counting for Rule A with <= 5 days to match CSV expectations
    offset_rule = conditional_obj["offsetRule"] || conditional_obj["offset_rule"]
    offset_days = conditional_obj["offsetDays"] || conditional_obj["offset_days"]
    default_count_from = if offset_rule.to_s.upcase == "A" && offset_days.to_i <= 5
      "inclusive"
    else
      "exclusive"
    end
    count_from = conditional_obj["countFrom"] || default_count_from
    exclude_holidays = conditional_obj.fetch("excludeHolidays", false)

    computed_date = case offset_rule.to_s.upcase
    when "A"
      compute_rule_a_date(base_date, offset_days, timezone, count_from: count_from, exclude_holidays: exclude_holidays)
    when "B"
      compute_rule_b_date(base_date, offset_days, timezone, exclude_holidays: exclude_holidays)
    when "D"
      compute_rule_d_date(base_date, offset_days, timezone, exclude_holidays: exclude_holidays)
    else
      nil
    end

    computed_date&.strftime("%m-%d-%Y")
  end

  def self.determine_base_date(trigger_event, pend_date, close_date)
    case trigger_event.to_s.downcase
    when "mutual acceptance", "mutualacceptance"
      parse_date(pend_date) if pend_date
    when "closing", "closing date", "closingdate"
      parse_date(close_date) if close_date
    else
      nil
    end
  end

  def self.parse_date(date_str, context_year: nil)
    return nil if date_str.nil?

    if date_str.is_a?(Date)
      # Only reject if year is clearly wrong (not just suspicious)
      # Allow dates from 1900-2099 to avoid rejecting valid historical dates
      if date_str.year < 1900 || date_str.year > 2099
        Rails.logger.warn("DateCalculationService: Invalid year #{date_str.year} in Date object, rejecting")
        return nil
      end
      # If context_year provided and date is more than 1 year off, try to correct
      if context_year && (date_str.year - context_year).abs > 1
        corrected = Date.new(context_year, date_str.month, date_str.day)
        Rails.logger.info("DateCalculationService: Corrected year from #{date_str.year} to #{context_year} based on context")
        return corrected
      end
      return date_str
    end

    return nil if date_str.to_s.strip.empty?

    date_str = date_str.to_s
    # Clean spaces from date string (e.g., "11/5/202 5" -> "11/5/2025")
    date_str = date_str.gsub(/\s+/, "")

    # Handle 2-digit years (assume 2000s) - support 1- or 2-digit month/day
    if date_str.match?(/^\d{1,2}-\d{1,2}-(\d{2})$/)
      year_suffix = $1
      # If context_year provided, use it to infer correct century
      if context_year
        century = (context_year / 100) * 100
        inferred_year = century + year_suffix.to_i
        # If inferred year is more than 1 year off from context, adjust
        if (inferred_year - context_year).abs > 1
          inferred_year = context_year
        end
        date_str = date_str.sub(/-(\d{2})$/, "-#{inferred_year}")
      else
        date_str = date_str.sub(/-(\d{2})$/, '-20\1')
      end
    elsif date_str.match?(/^\d{1,2}\/\d{1,2}\/(\d{2})$/)
      year_suffix = $1
      if context_year
        century = (context_year / 100) * 100
        inferred_year = century + year_suffix.to_i
        if (inferred_year - context_year).abs > 1
          inferred_year = context_year
        end
        date_str = date_str.sub(/\/(\d{2})$/, "/#{inferred_year}")
      else
        date_str = date_str.sub(/\/(\d{2})$/, '/20\1')
      end
    end

    # Parse with explicit format (support 1- or 2-digit month/day)
    # This prevents ambiguous dates like "11/5/2025" from being parsed as DD/MM/YYYY
    parsed = nil
    if date_str.match?(/^\d{1,2}-\d{1,2}-\d{4}$/)
      parsed = Date.strptime(date_str, "%m-%d-%Y")
    elsif date_str.match?(/^\d{1,2}\/\d{1,2}\/\d{4}$/)
      parsed = Date.strptime(date_str, "%m/%d/%Y")
    elsif date_str.match?(/^\d{1,2}-\d{1,2}-\d{2}$/)
      # Already normalized 2-digit year earlier to 20xx, but keep safe
      parsed = Date.strptime(date_str, "%m-%d-%Y")
    elsif date_str.match?(/^\d{1,2}\/\d{1,2}\/\d{2}$/)
      parsed = Date.strptime(date_str, "%m/%d/%Y")
    else
      begin
        parsed = Date.parse(date_str)
      rescue
        return nil
      end
    end

    # Validate year
    if parsed.year < 1900 || parsed.year > 2099
      Rails.logger.warn("DateCalculationService: Invalid year #{parsed.year} from string '#{date_str}', rejecting")
      return nil
    end

    # If context_year provided and parsed year is more than 1 year off, try to correct
    if context_year && (parsed.year - context_year).abs > 1
      corrected = Date.new(context_year, parsed.month, parsed.day)
      Rails.logger.info("DateCalculationService: Corrected year from #{parsed.year} to #{context_year} based on context for '#{date_str}'")
      return corrected
    end

    parsed
  end

  def self.compute_rule_a_date(base_date, offset_days, timezone, count_from: "exclusive", exclude_holidays: true)
    base_date = parse_date(base_date) unless base_date.is_a?(Date)
    return nil unless base_date

    offset_days = offset_days.to_i

    # Count from the day AFTER the triggering date/event (per system instructions)
    # Day 1 = base_date + 1, so Day N = base_date + N
    if offset_days <= 5
      if count_from.to_s == "inclusive"
        add_business_days_including(base_date, offset_days, exclude_holidays: exclude_holidays)
      else
        add_business_days_after(base_date, offset_days, exclude_holidays: exclude_holidays)
      end
    else
      # Calendar days: day 1 = base_date + 1, so day N = base_date + N
      result_date = base_date + offset_days
      adjust_to_business_day(result_date, forward: true, exclude_holidays: exclude_holidays)
    end
  end

  def self.compute_rule_b_date(base_date, offset_days, timezone, exclude_holidays: false)
    base_date = parse_date(base_date) unless base_date.is_a?(Date)
    return nil unless base_date

    offset_days = offset_days.to_i

    # Calendar days counted from the day after the base date:
    # Day 1 = base_date + 1, so Day N = base_date + N
    result_date = base_date + offset_days
    adjust_to_business_day(result_date, forward: true, exclude_holidays: exclude_holidays)
  end

  def self.compute_rule_d_date(base_date, offset_days, timezone, exclude_holidays: false)
    base_date = parse_date(base_date) unless base_date.is_a?(Date)
    return nil unless base_date

    result_date = base_date - offset_days
    adjust_to_business_day(result_date, forward: false, exclude_holidays: exclude_holidays)
  end

  def self.add_business_days(start_date, days)
    current_date = start_date
    days_added = 0

    while days_added < days
      if business_day?(current_date)
        days_added += 1
        return current_date if days_added >= days
      end
      current_date += 1
    end

    current_date
  end

  def self.add_business_days_after(base_date, business_days, exclude_holidays: true)
    # Start counting the day AFTER the base date (per system instructions)
    current_date = base_date + 1
    days_added = 0

    while days_added < business_days
      if business_day?(current_date, exclude_holidays: exclude_holidays)
        days_added += 1
        return current_date if days_added == business_days
      end
      current_date += 1
    end

    current_date
  end

  def self.add_business_days_including(base_date, business_days, exclude_holidays: true)
    # Count including the base date if it's a business day (inclusive counting)
    current_date = base_date
    days_added = 0

    while days_added < business_days
      if business_day?(current_date, exclude_holidays: exclude_holidays)
        days_added += 1
        return current_date if days_added == business_days
      end
      current_date += 1
    end

    current_date
  end

  def self.adjust_to_business_day(date, forward: true, exclude_holidays: true)
    while !business_day?(date, exclude_holidays: exclude_holidays)
      date += forward ? 1 : -1
    end
    date
  end

  def self.business_day?(date, exclude_holidays: true)
    return false if date.saturday? || date.sunday?
    return true unless exclude_holidays
    !federal_holiday?(date)
  end

  def self.federal_holiday?(date)
    year = date.year
    holidays = [
      observed_holiday(year, 1, 1),  # New Year's Day
      Date.new(year, 1, third_monday(year, 1)),  # MLK Day (always Monday)
      Date.new(year, 2, third_monday(year, 2)),  # Presidents Day (always Monday)
      Date.new(year, 5, last_monday(year, 5)),  # Memorial Day (always Monday)
      observed_holiday(year, 7, 4),  # Independence Day
      Date.new(year, 9, first_monday(year, 9)),  # Labor Day (always Monday)
      Date.new(year, 10, second_monday(year, 10)),  # Columbus Day (always Monday)
      observed_holiday(year, 11, 11),  # Veterans Day
      Date.new(year, 11, fourth_thursday(year, 11)),  # Thanksgiving (always Thursday)
      observed_holiday(year, 12, 25)  # Christmas
    ]

    holidays.include?(date)
  end

  def self.observed_holiday(year, month, day)
    holiday = Date.new(year, month, day)
    # If holiday falls on Saturday, observe on Friday
    if holiday.saturday?
      holiday - 1
    # If holiday falls on Sunday, observe on Monday
    elsif holiday.sunday?
      holiday + 1
    else
      holiday
    end
  end

  def self.third_monday(year, month)
    first_day = Date.new(year, month, 1)
    first_monday = first_day + (1 - first_day.wday) % 7
    (first_monday + 14).day
  end

  def self.last_monday(year, month)
    last_day = Date.new(year, month, -1)
    # Correct Monday backshift: (wday - 1) % 7
    last_monday = last_day - ((last_day.wday - 1) % 7)
    last_monday.day
  end

  def self.first_monday(year, month)
    first_day = Date.new(year, month, 1)
    first_monday = first_day + (1 - first_day.wday) % 7
    first_monday.day
  end

  def self.second_monday(year, month)
    first_day = Date.new(year, month, 1)
    first_monday = first_day + (1 - first_day.wday) % 7
    (first_monday + 7).day
  end

  def self.fourth_thursday(year, month)
    first_day = Date.new(year, month, 1)
    first_thursday = first_day + (4 - first_day.wday) % 7
    (first_thursday + 21).day
  end
end
