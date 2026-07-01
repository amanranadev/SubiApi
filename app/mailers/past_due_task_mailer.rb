class PastDueTaskMailer < ApplicationMailer
  def notification(tasks:, transaction:, user:, email:)
    @tasks = Array(tasks)
    @transaction = transaction
    @user = user
    @task_count = @tasks.count

    if @task_count == 1
      @task = @tasks.first
      @days_overdue = (Date.current - @task.due_date.to_date).to_i
      subject = "⚠️ Past Due Task: #{@task.name} - #{@transaction.address}"
    else
      total_days_overdue = @tasks.sum { |t| (Date.current - t.due_date.to_date).to_i }
      @avg_days_overdue = (total_days_overdue.to_f / @task_count).round
      subject = "⚠️ #{@task_count} Past Due Tasks - #{@transaction.address}"
    end

    # Add additional headers to improve deliverability (same as CustomDeviseMailer)
    headers["X-Priority"] = "1"
    headers["X-MSMail-Priority"] = "High"
    headers["Importance"] = "High"
    headers["List-Unsubscribe"] = "<mailto:hello@oksubi.com?subject=Unsubscribe>"

    mail(
      to: email,
      subject: subject
    )
  end
end
