# frozen_string_literal: true

return if Rails.env.production? || Rails.env.test?

Rails.application.config.after_initialize do
  ActiveSupport::Notifications.subscribe("deliver.action_mailer") do |_name, _start, _finish, _id, payload|
    begin
      mail = payload[:mail]
      next unless mail.present? && mail.respond_to?(:to) && mail.respond_to?(:from) && mail.respond_to?(:subject)

      to = begin
        mail_to = mail.to
        mail_to.is_a?(Array) ? mail_to.join(", ") : mail_to.to_s
      rescue
        "unknown"
      end

      from = begin
        mail_from = mail.from
        mail_from.is_a?(Array) ? mail_from.join(", ") : mail_from.to_s
      rescue
        "unknown"
      end

      subject = begin
        mail.subject.to_s
      rescue
        "unknown"
      end

      message_id = payload[:message_id] || "unknown"

      Rails.logger.info "Email sent successfully: to=#{to} from=#{from} subject=#{subject.inspect} message_id=#{message_id}"
    rescue => e
      Rails.logger.warn "Error logging email delivery: #{e.message}"
    end
  end
end
