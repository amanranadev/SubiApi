class MessageDraftsController < ApplicationController
  before_action :set_message_draft, only: [ :show, :send_message, :destroy ]

  def index
    @message_drafts = current_user.message_drafts.active.order(created_at: :desc)
    render json: @message_drafts.map { |draft| serialize_draft(draft) }
  end

  def show
    render json: serialize_draft(@message_draft)
  end

  def send_message
    unless @message_draft.can_send?
      return render json: { error: "This message draft has expired or cannot be sent." }, status: :unprocessable_entity
    end

    begin
      if @message_draft.message_type == "email"
        transaction = @message_draft.related_transaction if @message_draft.transaction_id.present?

        is_escrow_email = @message_draft.recipient_type == "escrow_officer" ||
                          (@message_draft.subject.present? && @message_draft.subject.include?("Escrow Draft"))

        if is_escrow_email && transaction.present?
          cc_emails = collect_escrow_cc_emails(transaction, exclude_email: @message_draft.recipient_email)

          Rails.logger.info "Sending escrow draft email to #{@message_draft.recipient_email} (transaction #{transaction.id}, subject: Escrow Draft - #{transaction.address})"

          mail = EscrowDraftMailer.send_escrow_draft(
            transaction: transaction,
            to_email: @message_draft.recipient_email,
            cc_emails: cc_emails
          )

          result = mail.deliver_now

          if result
            @message_draft.update!(status: :sent)
            Rails.logger.info "Escrow draft email sent successfully to #{@message_draft.recipient_email} - Message ID: #{result.message_id}"
            render json: {
              message: "Escrow draft email sent successfully to #{@message_draft.recipient_name}",
              draft: serialize_draft(@message_draft)
            }
          else
            Rails.logger.error "Email delivery returned nil for #{@message_draft.recipient_email}"
            render json: { error: "Failed to send escrow email. Please check your email configuration." }, status: :internal_server_error
          end
        else
          is_congrats = %w[buyer seller].include?(@message_draft.recipient_type) &&
                        @message_draft.subject.to_s.include?("Congrats & Next Steps")

          if is_congrats && transaction.present?
            cc_emails = collect_congrats_cc_emails(transaction, @message_draft.recipient_type, @message_draft.recipient_email)

            Rails.logger.info "Sending congrats email to #{@message_draft.recipient_email} (transaction #{transaction.id})"

            mail = CongratsNextStepsMailer.send_congrats(
              transaction: transaction,
              to_email: @message_draft.recipient_email,
              cc_emails: cc_emails,
              recipient_role: @message_draft.recipient_type
            )
            result = mail.deliver_now

            if result
              @message_draft.update!(status: :sent)
              Rails.logger.info "Congrats email sent successfully to #{@message_draft.recipient_email} - Message ID: #{result.message_id}"
              render json: {
                message: "Congrats & Next Steps email sent successfully to #{@message_draft.recipient_name}",
                draft: serialize_draft(@message_draft)
              }
            else
              Rails.logger.error "Email delivery returned nil for #{@message_draft.recipient_email}"
              render json: { error: "Failed to send email. Please check your email configuration." }, status: :internal_server_error
            end
          else
            cc_emails = []
            if transaction.present?
              cc_service = TransactionEmailService.new(transaction)
              cc_emails = cc_service.cc_emails_for_recipient(@message_draft.recipient_email)
            end

            Rails.logger.info "Sending email to #{@message_draft.recipient_email} subject=#{@message_draft.subject.inspect}"

            mail = ContactMailer.send_message(
              to: @message_draft.recipient_email,
              subject: @message_draft.subject,
              body: @message_draft.body,
              from_user: current_user,
              cc: cc_emails.any? ? cc_emails : nil
            )

            result = mail.deliver_now

            if result
              @message_draft.update!(status: :sent)
              Rails.logger.info "Email sent successfully to #{@message_draft.recipient_email} - Message ID: #{result.message_id}"
              render json: {
                message: "Email sent successfully to #{@message_draft.recipient_name}",
                draft: serialize_draft(@message_draft)
              }
            else
              Rails.logger.error "Email delivery returned nil for #{@message_draft.recipient_email}"
              render json: { error: "Failed to send email. Please check your email configuration." }, status: :internal_server_error
            end
          end
        end
      elsif @message_draft.message_type == "sms"
        sms_service = TwilioSmsService.new
        result = sms_service.send_sms(@message_draft.recipient_phone, @message_draft.body)

        if result[:success]
          # Send the same message to the transaction owner if this message is associated with a transaction
          send_to_transaction_owner(@message_draft, sms_service) if @message_draft.transaction_id.present?

          @message_draft.update!(status: :sent)
          render json: {
            message: "SMS sent successfully to #{@message_draft.recipient_name}",
            draft: serialize_draft(@message_draft)
          }
        else
          render json: { error: "Failed to send SMS: #{result[:error]}" }, status: :unprocessable_entity
        end
      else
        render json: { error: "Invalid message type" }, status: :unprocessable_entity
      end
    rescue => e
      Rails.logger.error "Error sending message: #{e.message}"
      Rails.logger.error e.backtrace.join("\n") if e.backtrace
      render json: { error: "Failed to send message: #{e.message}" }, status: :internal_server_error
    end
  end

  def destroy
    @message_draft.update!(status: :cancelled)
    render json: { message: "Message draft cancelled", draft: serialize_draft(@message_draft) }
  end

  private

  def set_message_draft
    @message_draft = current_user.message_drafts.find(params[:id])
  end

  def collect_escrow_cc_emails(transaction, exclude_email: nil)
    cc_emails = []

    cc_emails << transaction.user.email if transaction.user&.email.present?

    buyers_and_sellers = parse_buyers_and_sellers(transaction.buyers_and_sellers)

    if buyers_and_sellers["buyers"].present?
      buyers_and_sellers["buyers"].each do |buyer|
        email = buyer["email"] || buyer[:email]
        cc_emails << email if email.present?
      end
    end

    if buyers_and_sellers["sellers"].present?
      buyers_and_sellers["sellers"].each do |seller|
        email = seller["email"] || seller[:email]
        cc_emails << email if email.present?
      end
    end

    cc_emails << transaction.agent_email if transaction.agent_email.present?
    cc_emails << transaction.broker_mint_email if transaction.broker_mint_email.present?

    result = cc_emails.uniq.compact
    exclude = exclude_email.to_s.downcase.strip
    exclude.present? ? result.reject { |e| e.to_s.downcase.strip == exclude } : result
  end

  def collect_congrats_cc_emails(transaction, recipient_type, primary_recipient_email)
    buyers_and_sellers = parse_buyers_and_sellers(transaction.buyers_and_sellers)
    people_array = recipient_type == "buyer" ? (buyers_and_sellers["buyers"] || []) : (buyers_and_sellers["sellers"] || [])
    all_emails = people_array.filter_map { |p| p["email"] || p[:email] }.compact.uniq
    all_emails.reject { |e| e.to_s.downcase.strip == primary_recipient_email.to_s.downcase.strip }
  end

  def parse_buyers_and_sellers(data)
    return { "buyers" => [], "sellers" => [] } unless data.present?

    if data.is_a?(Hash)
      return data
    elsif data.is_a?(String)
      begin
        parsed = JSON.parse(data)
        parsed = JSON.parse(parsed) if parsed.is_a?(String)
        return parsed if parsed.is_a?(Hash)
      rescue JSON::ParserError
        Rails.logger.error "Failed to parse buyers_and_sellers JSON: #{data}"
      end
    end

    { "buyers" => [], "sellers" => [] }
  end

  def serialize_draft(draft)
    {
      id: draft.id.to_s,
      recipient_name: draft.recipient_name,
      recipient_email: draft.recipient_email,
      recipient_phone: draft.recipient_phone,
      message_type: draft.message_type,
      subject: draft.subject,
      body: draft.body,
      status: draft.status,
      recipient_type: draft.recipient_type,
      contact_id: draft.contact_id&.to_s,
      transaction_id: draft.transaction_id&.to_s,
      created_at: draft.created_at.iso8601,
      expires_at: draft.expires_at&.iso8601
    }
  end

  def send_to_transaction_owner(message_draft, sms_service)
    return unless message_draft.transaction_id.present?

    transaction = message_draft.related_transaction
    return unless transaction

    transaction_owner = transaction.user
    return unless transaction_owner

    owner_phone = transaction_owner.user_phone_numbers.first&.phone_number
    return unless owner_phone.present?

    owner_result = sms_service.send_sms(owner_phone, message_draft.body)

    if owner_result[:success]
      Rails.logger.info "SMS also sent to transaction owner (#{transaction_owner.email}) for transaction #{transaction.id}"
    else
      Rails.logger.warn "Failed to send SMS to transaction owner (#{transaction_owner.email}): #{owner_result[:error]}"
    end
  rescue => e
    Rails.logger.error "Error sending SMS to transaction owner: #{e.message}"
    Rails.logger.error e.backtrace.join("\n") if e.backtrace
    # Don't fail the main request if sending to owner fails
  end
end
