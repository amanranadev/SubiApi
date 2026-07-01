class Transaction < ApplicationRecord
  # Use created_at for implicit ordering instead of UUID primary key.
  # This makes first/last methods work correctly with UUID primary keys.
  self.implicit_order_column = "created_at"

  belongs_to :user
  belongs_to :team, optional: true

  has_many :transaction_tasks, dependent: :destroy
  has_many :user_uploads, foreign_key: "related_transaction_id", dependent: :nullify
  # Note: prepend: true ensures capture_tms_info_for_delete runs BEFORE dependent: :destroy
  has_many :transaction_tms_syncs, dependent: :destroy
  has_and_belongs_to_many :selected_tasks, class_name: "Task", join_table: "tasks_transactions"

  # Callbacks
  before_save :ensure_listing_category_set
  before_create :set_tms_sync_enabled
  after_create :extract_clients_from_buyers_and_sellers
  after_update :extract_clients_from_buyers_and_sellers, if: :saved_change_to_buyers_and_sellers?

  # TMS sync callbacks - sync to connected TMS after transaction changes
  # Note: prepend: true ensures capture runs BEFORE dependent: :destroy deletes the sync records
  after_commit :queue_tms_sync, on: [ :create, :update ]
  before_destroy :capture_tms_info_for_delete, prepend: true
  after_commit :queue_tms_delete, on: :destroy

  # Transaction category enum
  enum :transaction_category, { PSA: 0, LISTING: 1 }

  # PSA type enum
  enum :psa_type, {
    RESIDENTIAL: 0,
    VACANT_LAND: 1,
    MANUFACTURED_HOME_LEASED_LAND: 2,
    CONDOMINIUM: 3,
    MULTIFAMILY: 4,
    COMMERCIAL: 5
  }, prefix: true

  # Listing type enum
  enum :listing_type, {
    RESIDENTIAL: 0,
    VACANT_LAND: 1,
    MANUFACTURED_HOME_LEASED_LAND: 2,
    CONDOMINIUM: 3,
    MULTIFAMILY: 4,
    COMMERCIAL: 5
  }, prefix: true

  # Transaction status enum
  enum :status, {
    PENDING_INSPECTION: 0,
    COMPLETED: 1,
    CANCELLED: 2,
    ARCHIVE: 3,
    PENDING_APPRAISAL: 4,
    CLEAR_TO_CLOSE: 5,
    CLOSED: 6
  }, default: :PENDING_INSPECTION

  validates :amount, :description, :date, :address, :transaction_category, :user_id, presence: true
  validates :cadet_command,
            length: { maximum: 80 },
            format: {
              with: /\A[a-zA-Z0-9][a-zA-Z0-9\s\-]*\z/,
              message: "may only contain letters, numbers, spaces, and hyphens",
              allow_blank: true
            },
            uniqueness: {
              scope: :user_id,
              case_sensitive: false,
              allow_blank: true
            }

  before_validation :normalize_cadet_command
  before_validation :sync_cadet_command_from_address

  scope :active, -> { where(is_active: true, deleted: false) }
  scope :archived, -> { where(is_active: false, deleted: false) }
  scope :deleted, -> { where(deleted: true) }

  def archive!
    update(status: :ARCHIVE, is_active: false, archived_at: Time.current)
  end

  def unarchive!
    update(status: :PENDING_INSPECTION, is_active: true, archived_at: nil)
  end

  def soft_delete!
    # Capture TMS sync IDs before soft delete so we can notify TMS
    sync_ids = transaction_tms_syncs.where.not(external_id: nil).pluck(:id)

    if update(deleted: true, deleted_at: Time.current)
      # Queue TMS delete job if there are synced records
      # Note: some TMS (like Dotloop) may not support delete, so the job logs but doesn't fail
      RolloutTmsSyncJob.perform_later(nil, sync_ids) if sync_ids.present? && has_tms_integration?
      true
    else
      false
    end
  end

  # Check if user has a TMS integration connected
  def has_tms_integration?
    user&.rollout_credentials&.tms_integrations&.exists?
  end

  def effective_cadet_command
    raw = cadet_command.presence
    if raw.present? && raw.match?(/\Apinpoint\s+/i)
      return pinpoint_command
    end

    raw.presence || pinpoint_command
  end

  private

  # Queue background job to sync transaction to TMS
  def queue_tms_sync
    return unless tms_sync_enabled?
    return unless has_tms_integration?
    # Don't sync if transaction is being soft deleted - soft_delete! handles TMS deletion
    return if deleted?
    RolloutTmsSyncJob.perform_later(id)
  end

  # Set tms_sync_enabled based on whether user has TMS connected at creation time.
  # This ensures transactions created before connecting TMS don't get backfilled.
  def set_tms_sync_enabled
    self.tms_sync_enabled = has_tms_integration?
  end

  # Capture TMS sync record IDs before destroy (needed for delete sync)
  # The sync records have the external IDs for each TMS
  def capture_tms_info_for_delete
    syncs_with_external_ids = transaction_tms_syncs.where.not(external_id: nil)
    @tms_sync_ids_for_delete = syncs_with_external_ids.pluck(:id)
  end

  # Queue background job to delete transaction from connected TMS systems
  def queue_tms_delete
    return if @tms_sync_ids_for_delete.blank?
    RolloutTmsSyncJob.perform_later(nil, @tms_sync_ids_for_delete)
  end

  def ensure_listing_category_set
    if listing_type.present? && transaction_category != "LISTING"
      self.transaction_category = "LISTING"
    elsif transaction_category.blank?
      self.transaction_category = "PSA"
    end
  end

  def extract_clients_from_buyers_and_sellers
    return unless buyers_and_sellers.present?

    begin
      extraction_service = ClientExtractionService.new(self)
      clients = extraction_service.extract_clients

      if clients.any?
        Rails.logger.info "Extracted #{clients.length} clients from transaction #{id}"
      end
    rescue => e
      Rails.logger.error "Failed to extract clients from transaction #{id}: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")
    end
  end

  def normalize_cadet_command
    return if cadet_command.nil?

    normalized = cadet_command.to_s.strip.squeeze(" ")
    if normalized.match?(/\Apinpoint\s+/i)
      normalized = self.class.pinpoint_command_for_address(address) || normalized.sub(/\Apinpoint\s+/i, "Dotloop ")
    end
    self.cadet_command = normalized.presence
  end

  def sync_cadet_command_from_address
    return if address.blank?
    return if cadet_command.present? && !will_save_change_to_address?

    self.cadet_command = self.class.unique_pinpoint_command_for(
      user_id: user_id,
      address: address,
      exclude_transaction_id: persisted? ? id : nil
    )
  end

  def self.pinpoint_name_from_address(address)
    address.to_s.strip.sub(/\A\d+\s+/, "").squeeze(" ").strip
  end

  def self.pinpoint_command_for_address(address)
    name = pinpoint_name_from_address(address)
    return nil if name.blank?

    "Dotloop #{name}"
  end

  def self.unique_pinpoint_command_for(user_id:, address:, exclude_transaction_id: nil, used_commands: nil)
    base = pinpoint_command_for_address(address)
    return nil if base.blank?

    taken = used_commands || taken_cadet_commands_for(user_id, exclude_transaction_id: exclude_transaction_id)
    taken = taken.map(&:downcase)

    return truncate_cadet_command(base) if taken.exclude?(base.downcase)

    with_number = truncate_cadet_command("Dotloop #{address.to_s.strip.squeeze(' ')}")
    return with_number if taken.exclude?(with_number.downcase)

    suffix = 2
    loop do
      candidate = truncate_cadet_command("#{base} #{suffix}")
      return candidate if taken.exclude?(candidate.downcase)

      suffix += 1
      raise "Unable to generate unique cadet_command for user #{user_id}" if suffix > 1000
    end
  end

  def self.taken_cadet_commands_for(user_id, exclude_transaction_id: nil)
    scope = where(user_id: user_id).where.not(cadet_command: [ nil, "" ])
    scope = scope.where.not(id: exclude_transaction_id) if exclude_transaction_id.present?
    scope.pluck(:cadet_command)
  end

  def self.truncate_cadet_command(command)
    command.to_s[0, 80]
  end

  def pinpoint_command
    self.class.pinpoint_command_for_address(address)
  end
end
