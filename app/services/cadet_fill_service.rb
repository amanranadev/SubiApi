class CadetFillService
  FILLER_PREFIX_PATTERN = /\A(?:fill\s+dotloop(?:\s+for)?|run\s+cadet(?:\s+for)?|cadet)\s+/i.freeze
  DOTLOOP_PREFIX_PATTERN = /\Adotloop\s+/i.freeze
  LEGACY_PINPOINT_PREFIX_PATTERN = /\Apinpoint\s+/i.freeze

  def initialize(user)
    @user = user
  end

  def extract_pinpoint_target(phrase)
    normalized = normalize_phrase(phrase)
    normalized = normalized.sub(FILLER_PREFIX_PATTERN, "")
    normalized = normalized.sub(DOTLOOP_PREFIX_PATTERN, "")
    normalized = normalized.sub(LEGACY_PINPOINT_PREFIX_PATTERN, "")
    normalized.strip
  end

  def resolve_command(phrase, context_transaction_id: nil)
    target = extract_pinpoint_target(phrase)
    full_phrase = normalize_phrase(phrase)

    if context_transaction_id.present?
      contextual = active_transactions.find_by(id: context_transaction_id)
      if contextual && matches_transaction?(contextual, target:, full_phrase:)
        return contextual
      end
    end

    transactions = active_transactions.to_a

    find_by_exact_cadet_command(transactions, full_phrase) ||
      find_by_command_tail(transactions, target) ||
      find_by_address_name(transactions, target) ||
      find_by_fuzzy_command_tail(transactions, target)
  end

  def resolve_by_transaction_id(transaction_id)
    return nil if transaction_id.blank?

    active_transactions.find_by(id: transaction_id)
  end

  def request_fill(user_chat:, transaction:, platform: "dotloop")
    command = effective_cadet_command(transaction)
    if transaction.blank? || command.blank?
      return { success: false, error: :missing_command }
    end

    payload = {
      type: "cadet_fill_requested",
      chat_id: user_chat.id.to_s,
      transaction_id: transaction.id.to_s,
      cadet_command: command,
      address: transaction.address,
      platform: platform,
      timestamp: Time.current.iso8601
    }

    ChatChannel.broadcast_to(@user, payload)
    { success: true }
  rescue => e
    Rails.logger.error "CadetFillService broadcast error: #{e.class}: #{e.message}"
    Rails.logger.error e.backtrace&.first(5)&.join("\n")
    { success: false, error: :broadcast_failed, message: e.message }
  end

  def cadet_commands_for_context
    active_transactions
      .order(updated_at: :desc)
      .limit(20)
      .filter_map do |transaction|
        command = effective_cadet_command(transaction)
        next if command.blank?

        {
          transaction_id: transaction.id,
          address: transaction.address,
          cadet_command: command
        }
      end
  end

  def format_cadet_commands(commands)
    return "None configured." if commands.blank?

    commands.map do |entry|
      "- \"#{entry[:cadet_command]}\" → #{entry[:address]} (ID: #{entry[:transaction_id]})"
    end.join("\n      ")
  end

  def resolve_payload(transaction)
    command = effective_cadet_command(transaction)
    return nil if transaction.blank? || command.blank?

    {
      transaction_id: transaction.id.to_s,
      address: transaction.address,
      cadet_command: command,
      platform: "dotloop"
    }
  end

  private

  def normalize_phrase(phrase)
    phrase.to_s.strip.downcase.squeeze(" ")
  end

  def command_tail(command)
    normalize_phrase(command).sub(DOTLOOP_PREFIX_PATTERN, "").sub(LEGACY_PINPOINT_PREFIX_PATTERN, "").strip
  end

  def canonical_dotloop_phrase(command)
    tail = command_tail(command)
    return "" if tail.blank?

    "dotloop #{tail}"
  end

  def effective_cadet_command(transaction)
    transaction.effective_cadet_command
  end

  def matches_transaction?(transaction, target:, full_phrase:)
    command = effective_cadet_command(transaction)
    return false if target.blank? && full_phrase.blank?

    normalize_phrase(command) == full_phrase ||
      canonical_dotloop_phrase(command) == full_phrase ||
      command_tail(command) == target ||
      normalize_phrase(Transaction.pinpoint_name_from_address(transaction.address)) == target ||
      fuzzy_tail_match?(command_tail(command), target) ||
      fuzzy_tail_match?(normalize_phrase(Transaction.pinpoint_name_from_address(transaction.address)), target)
  end

  def find_by_exact_cadet_command(transactions, full_phrase)
    return nil if full_phrase.blank?

    transactions.find do |transaction|
      command = effective_cadet_command(transaction)
      normalize_phrase(command) == full_phrase ||
        canonical_dotloop_phrase(command) == full_phrase
    end
  end

  def find_by_command_tail(transactions, target)
    return nil if target.blank?

    transactions.find do |transaction|
      command_tail(effective_cadet_command(transaction)) == target
    end
  end

  def find_by_address_name(transactions, target)
    return nil if target.blank?

    transactions.find do |transaction|
      address_name = normalize_phrase(Transaction.pinpoint_name_from_address(transaction.address))
      address_name == target || fuzzy_tail_match?(address_name, target)
    end
  end

  def find_by_fuzzy_command_tail(transactions, target)
    return nil if target.blank?

    matches = transactions.select do |transaction|
      fuzzy_tail_match?(command_tail(effective_cadet_command(transaction)), target)
    end

    return matches.first if matches.size == 1

    nil
  end

  def fuzzy_tail_match?(command_tail, target)
    return false if command_tail.blank? || target.blank?

    command_tail == target ||
      command_tail.start_with?(target) ||
      target.start_with?(command_tail) ||
      command_tail.include?(target) ||
      target.include?(command_tail)
  end

  def active_transactions
    @user.transactions
         .where(is_active: true, deleted: false)
         .where("deleted_at IS NULL")
  end
end
