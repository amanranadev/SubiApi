class ProcessingCancelledNotification < Noticed::Event
  deliver_by :slack, class: "SlackDeliveryMethod", if: -> { ENV["SLACK_WEBHOOK_URL"].present? }

  def message
    user_name = params[:notification_data][:user_name] || params[:user]&.name || "Unknown User"
    filename = params[:filename] || "Unknown File"

    "❌ Upload processing cancelled\n" \
    "• User: #{user_name}\n" \
    "• File: #{filename}\n" \
    "• Upload ID: #{params[:user_upload_id]}"
  end

  def url
    "#{ENV['FRONTEND_URL']}/user_uploads/#{params[:user_upload_id]}"
  end
end
