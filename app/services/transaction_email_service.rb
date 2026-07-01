# Service to determine CC recipients for transaction-related emails.
#
# When sending emails to parties of interest (buyers or sellers) in a transaction,
# this service determines if the transaction owner should be CC'd based on:
# - The transaction's `representing` field (BUYER, SELLER, or both)
# - Whether the recipient email belongs to the party of interest
#
# @example
#   transaction = Transaction.find(id)
#   service = TransactionEmailService.new(transaction)
#   cc_emails = service.cc_emails_for_recipient('buyer@example.com')
#   # => ['owner@example.com'] if buyer is party of interest
#   # => [] otherwise
class TransactionEmailService
  def initialize(transaction)
    @transaction = transaction
  end

  # Determines if the transaction owner should be CC'd when sending email to recipient.
  #
  # The owner is CC'd only if:
  # - Transaction is valid (has user with email and buyers_and_sellers data)
  # - Recipient email is present
  # - Recipient belongs to the party of interest (based on transaction.representing)
  #
  # @param recipient_email [String] The email address of the email recipient
  # @return [Array<String>] Array of CC email addresses (typically just the owner's email)
  # @return [Array] Empty array if owner should not be CC'd
  def cc_emails_for_recipient(recipient_email)
    return [] unless valid_transaction?
    return [] unless recipient_email.present?

    return [] unless recipient_is_party_of_interest?(recipient_email)

    owner_email = @transaction.user.email
    return [] unless owner_email.present?

    [ owner_email ]
  end

  private

  def valid_transaction?
    @transaction.present? &&
      @transaction.user.present? &&
      @transaction.user.email.present? &&
      @transaction.buyers_and_sellers.present?
  end

  def recipient_is_party_of_interest?(recipient_email)
    party_emails = extract_party_of_interest_emails
    return false if party_emails.empty?

    recipient_email_normalized = recipient_email.to_s.downcase.strip
    party_emails.any? { |email| email.to_s.downcase.strip == recipient_email_normalized }
  end

  def extract_party_of_interest_emails
    representing = normalized_representing
    return [] if representing.empty?

    buyers_and_sellers_data = parse_buyers_and_sellers
    return [] unless buyers_and_sellers_data

    party_emails = []

    # If representing BUYER, include buyer emails
    if representing.include?("BUYER") && buyers_and_sellers_data["buyers"].present?
      buyers_and_sellers_data["buyers"].each do |buyer|
        email = buyer["email"] || buyer[:email]
        party_emails << email if email.present?
      end
    end

    # If representing SELLER, include seller emails
    if representing.include?("SELLER") && buyers_and_sellers_data["sellers"].present?
      buyers_and_sellers_data["sellers"].each do |seller|
        email = seller["email"] || seller[:email]
        party_emails << email if email.present?
      end
    end

    party_emails
  end

  def normalized_representing
    representing = @transaction.representing || []
    representing = [ representing ] unless representing.is_a?(Array)
    representing.map(&:to_s).map(&:upcase)
  end

  def parse_buyers_and_sellers
    data = @transaction.buyers_and_sellers

    # Handle case where buyers_and_sellers is already a hash
    return data if data.is_a?(Hash)

    # Handle case where buyers_and_sellers is a JSON string
    if data.is_a?(String)
      begin
        parsed = JSON.parse(data)
        # Handle double-encoded JSON
        parsed = JSON.parse(parsed) if parsed.is_a?(String)
        return parsed
      rescue JSON::ParserError => e
        Rails.logger.error "Failed to parse buyers_and_sellers JSON for transaction #{@transaction.id}: #{e.message}"
        return nil
      end
    end

    nil
  end
end
