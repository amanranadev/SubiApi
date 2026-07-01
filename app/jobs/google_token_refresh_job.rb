class GoogleTokenRefreshJob < ActiveJob::Base
  queue_as :default

  def perform
    # Find all Google OAuth connected accounts
    connected_accounts = ConnectedAccount.where(provider: "google_oauth2")

    # Log the number of accounts being processed
    Rails.logger.info "Processing #{connected_accounts.count} Google connected accounts for token refresh"

    # Process each account
    connected_accounts.each do |account|
      # Skip accounts without refresh tokens
      next unless account.auth_data && account.auth_data["refresh_token"]

      # Refresh token if it's expired or about to expire
      if account.token_expired_or_expiring_soon?
        Rails.logger.info "Refreshing token for connected account #{account.id}"

        # Broadcast progress to user
        JobNotificationService.broadcast_job_progress(
          self.class.name,
          job_id,
          account.user_id,
          { account_id: account.id, status: "refreshing_token" }
        )

        account.refresh_token_if_needed
      end
    end

    # Broadcast completion (this is a system job so we don't target specific users)
    Rails.logger.info "Completed token refresh job for #{connected_accounts.count} accounts"
  rescue => e
    Rails.logger.error "Error in token refresh job: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
  end
end
