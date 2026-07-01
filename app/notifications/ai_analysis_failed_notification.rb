class AiAnalysisFailedNotification < Noticed::Event
  deliver_by :slack, class: "SlackDeliveryMethod", if: -> { ENV["SLACK_WEBHOOK_URL"].present? }  # Always send to Slack for internal monitoring

  def message
    user_name = params[:notification_data][:user_name] || params[:user]&.name || "Unknown User"
    filename = params[:filename] || "Unknown File"
    error_message = params[:error_message] || "Unknown error"

    "💥 AI analysis failed!\n" \
    "• User: #{user_name}\n" \
    "• File: #{filename}\n" \
    "• Error: #{error_message}\n" \
    "• Text extraction may have succeeded\n" \
    "• Please check the logs and retry AI analysis"
  end

  def url
    "#{ENV['FRONTEND_URL']}/user_uploads/#{params[:user_upload_id]}"
  end
end
