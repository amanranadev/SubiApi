class TaskReminderMailer < ApplicationMailer
  def notification(task:, user:, email:, days_until_due:)
    @task = task
    @user = user
    @transaction = task.parent_transaction
    @days_until_due = days_until_due

    subject = generate_subject(days_until_due)

    # Add additional headers to improve deliverability (same as CustomDeviseMailer)
    headers["X-Priority"] = "3"
    headers["X-MSMail-Priority"] = "Normal"
    headers["Importance"] = "Normal"
    headers["List-Unsubscribe"] = "<mailto:hello@oksubi.com?subject=Unsubscribe>"

    mail(
      to: email,
      subject: subject
    )
  end

  private

  def generate_subject(days_until_due)
    if days_until_due == 1
      "📅 Task Due Tomorrow: #{@task.name} - #{@transaction.address}"
    else
      "📅 Task Due in #{days_until_due} Days: #{@task.name} - #{@transaction.address}"
    end
  end
end
