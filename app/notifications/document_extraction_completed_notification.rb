class DocumentExtractionCompletedNotification < Noticed::Event
  deliver_by :slack, class: "SlackDeliveryMethod", if: -> { ENV["SLACK_WEBHOOK_URL"].present? }  # Always send to Slack for internal monitoring

  def message
    user_name = params[:notification_data][:user_name] || params[:user]&.name || "Unknown User"
    filename = params[:filename] || "Unknown File"
    text_length = params[:text_length] || 0
    scanned = params[:scanned] ? "scanned" : "text-based"

    "✅ Document extraction completed successfully!\n" \
    "• User: #{user_name}\n" \
    "• File: #{filename}\n" \
    "• Type: #{scanned} document\n" \
    "• Text Length: #{text_length} characters\n" \
    "• AI analysis will start automatically"
  end

  def url
    "#{ENV['FRONTEND_URL']}/user_uploads/#{params[:user_upload_id]}"
  end
end
