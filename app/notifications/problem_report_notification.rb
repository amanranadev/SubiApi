class ProblemReportNotification < Noticed::Event
  deliver_by :slack, class: "SlackDeliveryMethod", if: -> { ENV["SLACK_WEBHOOK_URL_REPORTED"].present? }

  def message
    user_name = params[:user]&.name || params[:user]&.email || "Unknown User"
    description = params[:description] || "No description provided"

    "🐛 Problem reported by user!\n" \
    "• User: #{user_name}\n" \
    "• Description: #{description}\n" \
    "• Please review the attached data files"
  end
end
