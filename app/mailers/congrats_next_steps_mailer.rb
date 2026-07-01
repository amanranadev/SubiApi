class CongratsNextStepsMailer < ApplicationMailer
  def send_congrats(transaction:, to_email:, cc_emails: [], recipient_role:)
    @transaction = transaction
    @user = transaction.user
    @recipient_role = recipient_role
    @address = transaction.address.presence || "your property"
    @closing_date = format_date_long(transaction.close_date)
    @earnest_money_due_date = find_task_date(transaction, "earnest money")
    @inspection_due_date = find_task_date(transaction, "inspection")
    @agent_name = @user.full_name.presence || "Your agent"

    display_name = @agent_name
    mail_options = {
      to: to_email,
      subject: "Congrats & Next Steps - #{@address}",
      from: "\"#{display_name}\" <hello@oksubi.com>",
      reply_to: @user.email.presence || "hello@oksubi.com"
    }
    mail_options[:cc] = cc_emails if cc_emails.any?

    # BCC the sender so they receive a copy of the email they sent
    sender_email = @user.email
    if sender_email.present?
      cc_list = cc_emails.map { |e| e.to_s.downcase.strip }
      already_included = to_email.to_s.downcase.strip == sender_email.downcase.strip ||
                         cc_list.include?(sender_email.downcase.strip)
      mail_options[:bcc] = sender_email unless already_included
    end

    mail(mail_options)
  end

  private

  def format_date_long(date)
    return "" if date.blank?
    date.strftime("%B %-d, %Y")
  end

  def find_task_date(transaction, keyword)
    task = transaction.transaction_tasks
                      .where("LOWER(name) LIKE ? OR LOWER(description) LIKE ?", "%#{keyword}%", "%#{keyword}%")
                      .order(due_date: :asc)
                      .first
    return "" unless task&.due_date.present?
    task.due_date.strftime("%B %-d, %Y")
  end
end
