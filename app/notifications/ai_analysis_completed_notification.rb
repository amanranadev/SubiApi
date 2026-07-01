class AiAnalysisCompletedNotification < Noticed::Event
  deliver_by :slack, class: "SlackDeliveryMethod", if: -> { ENV["SLACK_WEBHOOK_URL"].present? }  # Always send to Slack for internal monitoring

  def message
    user_name = params[:notification_data][:user_name] || params[:user]&.name || "Unknown User"
    filename = params[:filename] || "Unknown File"
    processing_time = params[:processing_time] || "Unknown"

    "🤖 AI analysis completed successfully!\n" \
    "• User: #{user_name}\n" \
    "• File: #{filename}\n" \
    "• Processing Time: #{processing_time}\n" \
    "• Transaction data extracted and cached\n" \
    "• Document is ready for use"
  end

  def url
    "#{ENV['FRONTEND_URL']}/user_uploads/#{params[:user_upload_id]}"
  end
end
