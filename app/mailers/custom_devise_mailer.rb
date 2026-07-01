class CustomDeviseMailer < Devise::Mailer
  include Devise::Controllers::UrlHelpers
  default template_path: "devise/mailer"
  default from: "hello@oksubi.com"

  def reset_password_instructions(record, token, opts = {})
    @token = token
    @resource = record

    # Customize the email subject to be more specific and less spam-like
    opts[:subject] = "Reset your SUBI password - Action required"

    # Add additional headers to improve deliverability
    headers["X-Priority"] = "1"
    headers["X-MSMail-Priority"] = "High"
    headers["Importance"] = "High"
    headers["List-Unsubscribe"] = "<mailto:hello@oksubi.com?subject=Unsubscribe>"

    super
  end

  def welcome_email(record, opts = {})
    @resource = record

    # Customize the email subject
    opts[:subject] = "Welcome to SUBI! 🎉"

    # Add additional headers to improve deliverability
    headers["X-Priority"] = "3"
    headers["X-MSMail-Priority"] = "Normal"
    headers["Importance"] = "Normal"
    headers["List-Unsubscribe"] = "<mailto:hello@oksubi.com?subject=Unsubscribe>"

    # Set the template to use
    # Explicitly set from address to ensure it's not nil
    mail(
      to: @resource.email,
      from: "hello@oksubi.com",
      subject: opts[:subject]
    ) do |format|
      format.html { render "welcome_email" }
      format.text { render "welcome_email" }
    end
  end
end
