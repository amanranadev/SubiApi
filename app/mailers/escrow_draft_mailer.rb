class EscrowDraftMailer < ApplicationMailer
  def send_escrow_draft(transaction:, to_email:, cc_emails: [])
    @transaction = transaction
    @user = transaction.user
    @buyers_and_sellers = parse_buyers_and_sellers(transaction.buyers_and_sellers)

    @purchase_price = format_currency(transaction.amount)
    @financing_type = transaction.lender.present? ? "Conventional" : ""
    @down_payment = transaction.earnest_money.present? ? format_currency(transaction.earnest_money) : ""
    @credit_to_buyer = ""
    @mls_number = transaction.nwmls_number.presence
    @tax_parcel_id = transaction.parcel_number.presence
    @escrow_order_number = ""

    @mutual_acceptance_date = format_date(transaction.pend_date)
    @earnest_money_due_date = find_task_date(transaction, "earnest money")
    @home_inspection_due_date = find_task_date(transaction, "inspection")
    @closing_date = format_date(transaction.close_date)

    lender_data = if transaction.lender.present?
      if transaction.lender.is_a?(String)
        begin
          JSON.parse(transaction.lender)
        rescue
          { name: transaction.lender }
        end
      else
        transaction.lender
      end
    else
      nil
    end

    lender_name = if lender_data.is_a?(Hash)
      lender_data["name"] || lender_data["firstName"] || lender_data[:name] || lender_data[:firstName]
    elsif lender_data.present?
      lender_data.to_s
    else
      nil
    end

    lender_email = lender_data.is_a?(Hash) ? (lender_data["email"] || lender_data[:email]) : nil
    lender_phone = lender_data.is_a?(Hash) ? (lender_data["phone"] || lender_data["phoneNumber"] || lender_data[:phone] || lender_data[:phoneNumber]) : nil

    @lender_info = format_contact_info(lender_name, lender_email, lender_phone)
    @escrow_agent_info = format_contact_info(transaction.escrow_officer, transaction.escrow_address, nil)
    @buyers_info = format_buyers_sellers(@buyers_and_sellers["buyers"] || [])
    @sellers_info = format_buyers_sellers(@buyers_and_sellers["sellers"] || [])
    @buyers_agent_info = format_contact_info(transaction.agent_name, transaction.agent_email, transaction.agent_phone)
    @listing_agent_info = format_contact_info(nil, nil, nil)
    @tc_info = format_contact_info(@user.full_name, @user.email, nil)

    display_name = @user.full_name.presence || "Subi"
    mail_options = {
      to: to_email,
      subject: "Escrow Draft - #{transaction.address}",
      from: "\"#{display_name}\" <hello@oksubi.com>",
      reply_to: @user.email.presence || "hello@oksubi.com"
    }

    mail_options[:cc] = cc_emails if cc_emails.any?

    # Attach the documents that were processed to create this transaction
    transaction.user_uploads.each do |upload|
      if upload.file.attached?
        attachments[upload.file.filename.to_s] = {
          mime_type: upload.file.content_type,
          content: upload.file.download
        }
      end
    rescue => e
      Rails.logger.error "Failed to attach file from user_upload #{upload.id}: #{e.message}"
    end

    mail(mail_options)
  end

  private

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

  def format_currency(amount)
    return "" if amount.blank?
    return "$0" if amount.to_f.zero?
    num = amount.to_f.round(2)
    int_part = num.abs.to_i
    dec_part = format("%.2f", num).split(".").last
    with_commas = int_part.to_s.reverse.gsub(/(\d{3})(?=\d)/, '\\1,').reverse
    sign = num.negative? ? "-" : ""
    "$#{sign}#{with_commas}.#{dec_part}"
  end

  def format_date(date)
    return "Jan 1" unless date.present?
    date.strftime("%b %-d")
  end

  def find_task_date(transaction, keyword)
    task = transaction.transaction_tasks
                      .where("LOWER(name) LIKE ? OR LOWER(description) LIKE ?", "%#{keyword}%", "%#{keyword}%")
                      .order(due_date: :asc)
                      .first

    return "Jan 1" unless task&.due_date.present?
    format_date(task.due_date)
  end

  def format_contact_info(name, email, phone)
    parts = []
    parts << name if name.present?
    if email.present? || phone.present?
      contact_parts = []
      contact_parts << email if email.present?
      contact_parts << phone if phone.present?
      parts << contact_parts.join(", ")
    end
    parts.any? ? parts.join(" - ") : ""
  end

  def format_buyers_sellers(people)
    return "" unless people.is_a?(Array) && people.any?

    people.map do |person|
      name = person["name"] || person[:name] || person["individual_name"] || person[:individual_name]
      if name.blank?
        first_name = person["firstName"] || person[:firstName] || person["first_name"] || person[:first_name]
        last_name = person["lastName"] || person[:lastName] || person["last_name"] || person[:last_name]
        name = [ first_name, last_name ].compact.join(" ")
      end
      email = person["email"] || person[:email]
      phone = person["phone"] || person[:phone] || person["phoneNumber"] || person[:phoneNumber] || person["phone_number"] || person[:phone_number]
      format_contact_info(name, email, phone)
    end.join("; ")
  end
end
