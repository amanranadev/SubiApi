# frozen_string_literal: true

namespace :rollout do
  desc "Retry failed TMS syncs that haven't exceeded retry limit"
  task retry_failed: :environment do
    syncs = TransactionTmsSync.failed.where("error_count < 5")
    puts "Found #{syncs.count} failed syncs to retry"

    syncs.find_each do |sync|
      # Skip if transaction no longer exists or is deleted
      transaction = sync.synced_transaction
      if transaction.nil? || transaction.deleted?
        puts "Skipping sync #{sync.id} - transaction missing or deleted"
        next
      end

      sync.mark_pending!
      RolloutTmsSyncJob.perform_later(sync.transaction_id)
      puts "Queued retry for transaction #{sync.transaction_id} (#{sync.rollout_credential.app_key})"
    end

    puts "Done!"
  end

  desc "Show TMS sync status summary"
  task status: :environment do
    puts "\n=== TMS Sync Status ===\n"

    total = TransactionTmsSync.count
    pending = TransactionTmsSync.pending.count
    synced = TransactionTmsSync.synced.count
    failed = TransactionTmsSync.failed.count
    deleted = TransactionTmsSync.deleted.count

    puts "Total: #{total}"
    puts "Pending: #{pending}"
    puts "Synced: #{synced}"
    puts "Failed: #{failed}"
    puts "Deleted: #{deleted}"

    if failed > 0
      puts "\n=== Recent Failures ===\n"
      TransactionTmsSync.failed.order(last_error_at: :desc).limit(10).each do |sync|
        puts "- Transaction #{sync.transaction_id} (#{sync.rollout_credential&.app_key})"
        puts "  Error: #{sync.last_error}"
        puts "  Attempts: #{sync.error_count}"
        puts ""
      end
    end
  end

  desc "Reset failed syncs for a specific transaction"
  task :reset, [ :transaction_id ] => :environment do |_t, args|
    transaction_id = args[:transaction_id]
    unless transaction_id
      puts "Usage: rake rollout:reset[transaction_id]"
      exit 1
    end

    syncs = TransactionTmsSync.where(transaction_id: transaction_id)
    if syncs.empty?
      puts "No sync records found for transaction #{transaction_id}"
      exit 1
    end

    syncs.each do |sync|
      sync.update!(status: "pending", error_count: 0, last_error: nil)
      puts "Reset sync for #{sync.rollout_credential&.app_key}"
    end

    puts "Queuing sync job..."
    RolloutTmsSyncJob.perform_later(transaction_id)
    puts "Done!"
  end
end
