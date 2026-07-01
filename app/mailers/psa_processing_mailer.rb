class PsaProcessingMailer < ApplicationMailer
  def processing_started(params = {})
    params = params.to_h.with_indifferent_access if params.respond_to?(:to_h)
    @user = params[:user] || params["user"] || params[:recipient] || params["recipient"]
    @user_upload_id = params[:user_upload_id] || params["user_upload_id"]
    @filename = params[:filename] || params["filename"] || "your document"

    return unless @user

    headers["X-Priority"] = "1"
    headers["X-MSMail-Priority"] = "High"
    headers["Importance"] = "High"
    headers["List-Unsubscribe"] = "<mailto:hello@oksubi.com?subject=Unsubscribe>"

    mail(
      to: @user.email,
      subject: "File Processing Started - #{@filename}"
    )
  end

  def processing_completed(params = {})
    params = params.to_h.with_indifferent_access if params.respond_to?(:to_h)
    @user = params[:user] || params["user"] || params[:recipient] || params["recipient"]
    @user_upload_id = params[:user_upload_id] || params["user_upload_id"]
    @filename = params[:filename] || params["filename"] || "your document"

    return unless @user

    headers["X-Priority"] = "1"
    headers["X-MSMail-Priority"] = "High"
    headers["Importance"] = "High"
    headers["List-Unsubscribe"] = "<mailto:hello@oksubi.com?subject=Unsubscribe>"

    mail(
      to: @user.email,
      subject: "File Processing Completed - #{@filename}"
    )
  end
end
