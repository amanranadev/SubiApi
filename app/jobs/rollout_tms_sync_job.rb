# frozen_string_literal: true

# Background job for syncing transactions to external TMS via Rollout
#
# Syncs to ALL connected TMS systems for the user.
# Uses TransactionTmsSync records to track status per TMS.
#
# Handles create, update, and delete operations. For delete, the
# tms_sync_ids must be passed since the transaction is already destroyed.
class RolloutTmsSyncJob < ApplicationJob
  queue_as :default

  # Don't use Sidekiq retries - we handle retries via sync record status
  discard_on StandardError do |job, error|
    Rails.logger.error "[TMS Sync] Job failed permanently: #{error.message}"
  end

  # For create/update: perform(transaction_id)
  # For delete: perform(nil, tms_sync_ids)
  def perform(transaction_id, tms_sync_ids = nil)
    if transaction_id.nil?
      handle_delete(tms_sync_ids)
    else
      handle_sync(transaction_id)
    end
  end

  private

  def handle_sync(transaction_id)
    transaction = Transaction.find_by(id: transaction_id)
    return unless transaction

    credentials = transaction.user&.rollout_credentials&.tms_integrations
    return if credentials.blank?

    # Sync to each connected TMS
    credentials.find_each do |credential|
      sync_to_credential(transaction, credential)
    end
  end

  def sync_to_credential(transaction, credential)
    # Find or create sync record for this transaction + credential
    sync_record = transaction.transaction_tms_syncs.find_or_create_by!(
      rollout_credential: credential
    )

    # Skip if we've failed too many times
    unless sync_record.should_retry?
      Rails.logger.warn "[TMS Sync] Skipping #{transaction.id} for #{credential.app_key} - too many failures"
      return
    end

    begin
      service = Rollout::RolloutTmsService.new(credential)

      if sync_record.external_id.present?
        # Update existing transaction in TMS
        service.update_transaction(sync_record.external_id, transaction)
        sync_record.touch(:last_synced_at)
        Rails.logger.info "[TMS Sync] Updated #{transaction.id} in #{credential.app_key} (#{sync_record.external_id})"
      else
        # Create new transaction in TMS
        external_id = service.create_transaction(transaction)
        sync_record.mark_synced!(external_id)
        sync_documents_for_transaction(transaction, service, external_id)
        Rails.logger.info "[TMS Sync] Created #{transaction.id} in #{credential.app_key} (#{external_id})"
      end
    rescue StandardError => e
      sync_record.mark_failed!(e.message)
      Rails.logger.error "[TMS Sync] Failed #{transaction.id} for #{credential.app_key}: #{e.message}"
    end
  end

  def handle_delete(tms_sync_ids)
    return if tms_sync_ids.blank?

    # Load sync records that were captured before transaction was destroyed
    TransactionTmsSync.where(id: tms_sync_ids).find_each do |sync_record|
      next unless sync_record.external_id.present?

      begin
        credential = sync_record.rollout_credential
        next unless credential

        service = Rollout::RolloutTmsService.new(credential)
        service.delete_transaction(sync_record.external_id)
        sync_record.mark_deleted!
        Rails.logger.info "[TMS Sync] Deleted #{sync_record.external_id} from #{credential.app_key}"
      rescue StandardError => e
        sync_record.mark_failed!(e.message)
        Rails.logger.error "[TMS Sync] Delete failed for #{sync_record.external_id}: #{e.message}"
      end
    end
  end

  def sync_documents_for_transaction(transaction, service, external_transaction_id)
    uploads = transaction.user_uploads.includes(file_attachment: :blob)
    return if uploads.blank?

    uploads.each do |upload|
      next unless upload.file.attached?

      begin
        document_id = service.create_document(upload, external_transaction_id: external_transaction_id)
        Rails.logger.info "[TMS Sync] Created document #{document_id} for transaction #{transaction.id} from upload #{upload.id}"
      rescue StandardError => e
        Rails.logger.error "[TMS Sync] Failed document sync for transaction #{transaction.id} upload #{upload.id}: #{e.message}"
      end
    end
  end
end
