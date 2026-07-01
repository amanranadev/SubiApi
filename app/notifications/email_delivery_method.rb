class EmailDeliveryMethod < Noticed::DeliveryMethod
  def deliver
    mailer_class, method_name = determine_mailer_and_method
    mailer = mailer_class.constantize

    params_hash = {
      user: recipient,
      recipient: recipient
    }.merge(notification.params)

    Rails.logger.info "Sending notification email: mailer=#{mailer_class}##{method_name} recipient=#{recipient&.email} notification=#{notification.class.name}"

    message = mailer.public_send(method_name, params_hash)
    message.deliver_now

    Rails.logger.info "Notification email sent successfully: mailer=#{mailer_class}##{method_name} recipient=#{recipient&.email}"
  rescue => e
    Rails.logger.error "Error sending email notification: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
    raise
  end

  private

  def determine_mailer_and_method
    case notification.class.name
    when /PsaProcessingStartedNotification/
      [ "PsaProcessingMailer", :processing_started ]
    when /PsaProcessingCompletedNotification/
      [ "PsaProcessingMailer", :processing_completed ]
    else
      raise "Unknown notification class: #{notification.class.name}"
    end
  end
end
