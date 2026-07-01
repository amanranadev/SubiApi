require "icalendar"
require "icalendar/tzinfo"

class IcalFeedService
  attr_reader :user

  def initialize(user)
    @user = user
  end

  def generate
    cal = Icalendar::Calendar.new

    # Set calendar properties
    cal.prodid = "-//SUBI//Task Calendar//EN"
    cal.x_wr_calname = "SUBI Tasks - #{user.full_name}"
    cal.x_wr_caldesc = "Task deadlines from SUBI"

    # Add timezone (default to America/Los_Angeles)
    tzid = "America/Los_Angeles"
    tz = TZInfo::Timezone.get(tzid)
    cal.add_timezone(tz.ical_timezone(Time.zone.now))

    # Get all tasks for the user
    tasks = TransactionTask
      .joins(parent_transaction: :user)
      .where(parent_transaction: { user_id: user.id })
      .where.not(due_date: nil)

    tasks.each do |task|
      cal.event do |e|
        e.uid = "task-#{task.id}@subi.com"
        e.dtstart = Icalendar::Values::Date.new(task.due_date)
        e.summary = task_summary(task)
        e.description = task_description(task)

        # Add status
        if task.completed?
          e.status = "COMPLETED"
        else
          e.status = "CONFIRMED"
        end

        # Add categories based on status
        categories = []
        categories << task.status.to_s.humanize if task.status.present?
        categories << "Transaction: #{task.parent_transaction.address}" if task.parent_transaction.address.present?
        e.categories = categories unless categories.empty?

        # Add alarm for incomplete tasks
        unless task.completed?
          e.alarm do |a|
            a.action = "DISPLAY"
            a.description = "Task Due: #{task.name}"
            a.trigger = "-PT24H" # 24 hours before
          end
        end
      end
    end

    cal.to_ical
  end

  private

  def task_summary(task)
    status_emoji = case task.calculated_status
    when :PAST_DUE then "🔴"
    when :COMING_UP then "🟡"
    when :ON_TRACK then "🟢"
    when :COMPLETED then "✅"
    else ""
    end

    "#{status_emoji} #{task.name}"
  end

  def task_description(task)
    transaction_id = task.parent_transaction.id
    transaction_link = "#{ENV['FRONTEND_URL'] || 'https://app.oksubi.com'}/transactions/details/#{transaction_id}"

    lines = []
    lines << "Task: #{task.name}"
    lines << "Description: #{task.description}" if task.description.present?
    lines << "Transaction: #{task.parent_transaction.address}" if task.parent_transaction.address.present?
    lines << "Type: #{task.parent_transaction.transaction_category.humanize}" if task.parent_transaction.transaction_category.present?
    lines << "Status: #{task.calculated_status.to_s.humanize}"
    lines << "Completed: #{task.completed? ? 'Yes' : 'No'}"
    lines << ""
    lines << "View transaction: #{transaction_link}"

    lines.join("\n")
  end
end
