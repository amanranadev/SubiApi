class NotificationMailer < ApplicationMailer
  def trigger_notification(email:, user:, trigger:, notification_data:)
    @user = user
    @trigger = trigger
    @notification_data = notification_data
    @team = trigger.team

    subject = generate_subject(trigger, notification_data)
    mail(
      to: email,
      subject: subject,
      template_name: "trigger_notification_#{trigger.trigger_type}"
    )
  end

  private

  def generate_subject(trigger, notification_data)
    case trigger.trigger_type
    when "transaction_due_date"
      "Transaction Due Date Reminder - #{@team.name}"
    when "task_completion"
      "Task Completed - #{@team.name}"
    when "document_upload"
      "New Document Uploaded - #{@team.name}"
    when "team_activity"
      "Team Activity Update - #{@team.name}"
    else
      "Notification from #{@team.name}"
    end
  end
end
