class SlackDeliveryMethod < Noticed::DeliveryMethod
  def deliver
    if Rails.env.development?
      Rails.logger.info "Skipping Slack notification in development environment"
      return
    end

    webhook_url = get_webhook_url

    unless webhook_url.present?
      Rails.logger.error "#{webhook_env_var} not configured - skipping Slack notification"
      return
    end

    message = build_slack_message
    send_slack_notification(message, webhook_url)

    if problem_report?
      send_additional_data_messages(webhook_url)
    end
  end

  private

  def get_webhook_url
    if problem_report?
      ENV["SLACK_WEBHOOK_URL_REPORTED"]
    else
      ENV["SLACK_WEBHOOK_URL"]
    end
  end

  def webhook_env_var
    if problem_report?
      "SLACK_WEBHOOK_URL_REPORTED"
    else
      "SLACK_WEBHOOK_URL"
    end
  end

  def problem_report?
    notification.class.name.include?("ProblemReportNotification")
  end

  def build_slack_message
    {
      text: build_message_text,
      attachments: [
        {
          color: notification_color,
          fields: build_fields,
          footer: problem_report? ? "SubiAPI Internal Monitoring - Problem Report" : "SubiAPI Internal Monitoring - Document Processing",
          ts: Time.current.to_i
        }
      ]
    }
  end

  def build_message_text
    case notification.class.name
    when /DocumentExtractionCompleted/
      build_extraction_success_message
    when /DocumentExtractionFailed/
      build_extraction_failure_message
    when /AiAnalysisCompleted/
      build_ai_success_message
    when /AiAnalysisFailed/
      build_ai_failure_message
    when /ProblemReportNotification/
      build_problem_report_message
    else
      if notification.respond_to?(:message)
        notification.message
      else
        "Document processing event: #{notification.class.name.demodulize}"
      end
    end
  end

  def build_problem_report_message
    user_name = notification.params[:user]&.name || notification.params[:user]&.email || "Unknown User"
    description = notification.params[:description] || "No description provided"

    "🐛 Problem reported by user!\n" \
    "• User: #{user_name}\n" \
    "• Description: #{description}\n" \
    "• Please review the attached data files"
  end

  def build_extraction_success_message
    user_name = notification.params[:notification_data]&.dig(:user_name) || "Unknown User"
    filename = notification.params[:filename] || "Unknown File"
    text_length = notification.params[:text_length] || 0
    scanned = notification.params[:scanned] ? "scanned" : "text-based"

    "✅ Document extraction completed successfully!\n" \
    "• User: #{user_name}\n" \
    "• File: #{filename}\n" \
    "• Type: #{scanned} document\n" \
    "• Text Length: #{text_length} characters\n" \
    "• AI analysis will start automatically"
  end

  def build_extraction_failure_message
    user_name = notification.params[:notification_data]&.dig(:user_name) || "Unknown User"
    filename = notification.params[:filename] || "Unknown File"
    error_message = notification.params[:error_message] || "Unknown error"

    "❌ Document extraction failed!\n" \
    "• User: #{user_name}\n" \
    "• File: #{filename}\n" \
    "• Error: #{error_message}\n" \
    "• Please check the logs and retry"
  end

  def build_ai_success_message
    user_name = notification.params[:notification_data]&.dig(:user_name) || "Unknown User"
    filename = notification.params[:filename] || "Unknown File"
    processing_time = notification.params[:processing_time] || "Unknown"

    "🤖 AI analysis completed successfully!\n" \
    "• User: #{user_name}\n" \
    "• File: #{filename}\n" \
    "• Processing Time: #{processing_time}\n" \
    "• Transaction data extracted and cached\n" \
    "• Document is ready for use"
  end

  def build_ai_failure_message
    user_name = notification.params[:notification_data]&.dig(:user_name) || "Unknown User"
    filename = notification.params[:filename] || "Unknown File"
    error_message = notification.params[:error_message] || "Unknown error"

    "💥 AI analysis failed!\n" \
    "• User: #{user_name}\n" \
    "• File: #{filename}\n" \
    "• Error: #{error_message}\n" \
    "• Text extraction may have succeeded\n" \
    "• Please check the logs and retry AI analysis"
  end

  def notification_color
    case notification.class.name
    when "ProblemReportNotification"
      "warning"
    when /success|completed/
      "good"
    when /error|failed/
      "danger"
    when /processing|started/
      "warning"
    else
      "#36a64f"
    end
  end

  def build_fields
    fields = []

    if problem_report?
      user = notification.params[:user]
      description = notification.params[:description] || "No description provided"

      fields << { title: "Event", value: "Problem Report", short: true }
      fields << { title: "Time", value: Time.current.strftime("%Y-%m-%d %H:%M:%S"), short: true }
      fields << { title: "User", value: user&.name || user&.email || "Unknown User", short: true }
      fields << { title: "User Email", value: user&.email || "N/A", short: true }
      fields << { title: "Description", value: description, short: false }
    else
      fields << { title: "Event", value: notification.class.name.demodulize.humanize, short: true }
      fields << { title: "Time", value: Time.current.strftime("%Y-%m-%d %H:%M:%S"), short: true }

      if notification.params[:notification_data]&.dig(:user_name).present?
        fields << { title: "User", value: notification.params[:notification_data][:user_name], short: true }
      elsif notification.params[:user].present?
        user = notification.params[:user]
        fields << { title: "User", value: user.name || user.email, short: true }
      end

      if notification.params[:notification_data]&.dig(:user_email).present?
        fields << { title: "User Email", value: notification.params[:notification_data][:user_email], short: true }
      end

      if notification.params[:team].present?
        team = notification.params[:team]
        fields << { title: "Team", value: team.name, short: true }
      end

      if notification.params[:notification_data].present?
        notification.params[:notification_data].each do |key, value|
          next if %w[team_id conditions user_id user_email user_name].include?(key.to_s)
          fields << { title: key.to_s.humanize, value: value.to_s, short: true }
        end
      end
    end

    fields
  end

  def send_additional_data_messages(webhook_url)
    form_data = notification.params[:form_data]
    ai_result = notification.params[:ai_result]
    extracted_text = notification.params[:extracted_text]

    if form_data.present? && form_data.is_a?(Hash)
      form_data_json = JSON.pretty_generate(form_data)
      send_data_as_file(webhook_url, "Form Data", form_data_json, "form_data.json")
    end

    if ai_result.present?
      ai_result_json = JSON.pretty_generate(ai_result)
      send_data_as_file(webhook_url, "AI Result", ai_result_json, "ai_result.json")
    else
      send_data_as_file(webhook_url, "AI Result", JSON.pretty_generate({ error: "AI Result not available" }), "ai_result.json")
    end

    if extracted_text.present? && extracted_text.is_a?(Hash)
      extracted_text_json = JSON.pretty_generate(extracted_text)
      send_data_as_file(webhook_url, "Extracted Text", extracted_text_json, "extracted_text.json")
    else
      send_data_as_file(webhook_url, "Extracted Text", JSON.pretty_generate({ error: "Extracted Text not available" }), "extracted_text.json")
    end
  end

  def send_data_as_file(webhook_url, title, content, filename)
    message = {
      text: "📄 #{title}",
      attachments: [
        {
          color: "good",
          title: "#{title} (#{filename})",
          text: "```json\n#{content}\n```",
          footer: "SubiAPI Problem Report - Full data attached",
          ts: Time.current.to_i
        }
      ]
    }

    send_slack_notification(message, webhook_url)
  end

  def send_slack_notification(message, webhook_url)
    unless webhook_url.present?
      Rails.logger.error "Webhook URL is blank or nil"
      return false
    end

    begin
      uri = URI(webhook_url)
    rescue URI::InvalidURIError => e
      Rails.logger.error "Invalid webhook URL format: #{e.message}"
      return false
    end

    unless uri.scheme == "https"
      Rails.logger.error "Webhook URL must use HTTPS scheme, got: #{uri.scheme}"
      return false
    end

    unless uri.host.present?
      Rails.logger.error "Webhook URL missing host"
      return false
    end

    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true

    request = Net::HTTP::Post.new(uri)
    request.content_type = "application/json"
    request.body = message.to_json

    response = http.request(request)

    unless response.code == "200"
      Rails.logger.error "Failed to send Slack notification: HTTP #{response.code}"
      return false
    end

    true
  rescue => e
    Rails.logger.error "Exception sending Slack notification: #{e.message}"
    false
  end
end
