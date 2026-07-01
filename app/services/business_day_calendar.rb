class BusinessDayCalendar
  CALENDARS = {
    wa_nwmls: :wa_nwmls,
    federal: :federal
  }.freeze

  attr_reader :calendar_type

  def initialize(calendar_type: :wa_nwmls)
    @calendar_type = calendar_type.to_sym
  end

  def self.for(calendar_type)
    new(calendar_type: calendar_type)
  end

  def business_day?(date)
    return false if date.saturday? || date.sunday?
    !holiday?(date)
  end

  def holiday?(date)
    case @calendar_type
    when :wa_nwmls
      wa_nwmls_holiday?(date)
    when :federal
      federal_holiday?(date)
    else
      federal_holiday?(date)  # Default to federal holidays
    end
  end

  def add_business_days(start_date, days, direction: :forward)
    current_date = start_date
    days_added = 0

    while days_added < days
      if direction == :forward
        current_date += 1
      else
        current_date -= 1
      end

      if business_day?(current_date)
        days_added += 1
        return current_date if days_added >= days
      end
    end

    current_date
  end

  def add_business_days_after(base_date, days)
    # Start counting the day AFTER the base date
    current_date = base_date + 1
    days_added = 0

    while days_added < days
      if business_day?(current_date)
        days_added += 1
        return current_date if days_added == days
      end
      current_date += 1
    end

    current_date
  end

  def add_business_days_including(base_date, days)
    # Count including the base date if it's a business day (inclusive counting)
    current_date = base_date
    days_added = 0

    while days_added < days
      if business_day?(current_date)
        days_added += 1
        return current_date if days_added == days
      end
      current_date += 1
    end

    current_date
  end

  def adjust_to_business_day(date, direction: :forward)
    while !business_day?(date)
      date += direction == :forward ? 1 : -1
    end
    date
  end

  private

  def wa_nwmls_holiday?(date)
    # WA NWMLS uses federal holidays
    # Can be extended with WA-specific holidays if needed
    federal_holiday?(date)
  end

  def federal_holiday?(date)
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

  def observed_holiday(year, month, day)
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

  def third_monday(year, month)
    first_day = Date.new(year, month, 1)
    first_monday = first_day + (1 - first_day.wday) % 7
    (first_monday + 14).day
  end

  def last_monday(year, month)
    last_day = Date.new(year, month, -1)
    last_monday = last_day - ((last_day.wday - 1) % 7)
    last_monday.day
  end

  def first_monday(year, month)
    first_day = Date.new(year, month, 1)
    first_monday = first_day + (1 - first_day.wday) % 7
    first_monday.day
  end

  def second_monday(year, month)
    first_day = Date.new(year, month, 1)
    first_monday = first_day + (1 - first_day.wday) % 7
    (first_monday + 7).day
  end

  def fourth_thursday(year, month)
    first_day = Date.new(year, month, 1)
    first_thursday = first_day + (4 - first_day.wday) % 7
    (first_thursday + 21).day
  end
end
