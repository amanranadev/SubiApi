class ContactMailer < ApplicationMailer
  def send_message(to:, subject:, body:, from_user:, cc: nil)
    @body = body
    @from_user = from_user

    display_name = from_user.full_name.presence || "Subi"
    mail_options = {
      to: to,
      subject: subject,
      from: "\"#{display_name}\" <hello@oksubi.com>",
      reply_to: from_user.email.presence || "hello@oksubi.com"
    }

    mail_options[:cc] = cc if cc.present? && cc.any?

    # BCC the sender so they receive a copy of the email they sent
    sender_email = from_user.email
    if sender_email.present?
      cc_list = Array(cc).map { |e| e.to_s.downcase.strip }
      already_included = to.to_s.downcase.strip == sender_email.downcase.strip ||
                         cc_list.include?(sender_email.downcase.strip)
      mail_options[:bcc] = sender_email unless already_included
    end

    mail(mail_options)
  end
end
