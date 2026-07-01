class VoiceConnectionCleanupJob < ActiveJob::Base
  queue_as :default

  def perform
    Rails.logger.info "Starting VoiceConnectionCleanupJob"

    begin
      cleaned_count = VoiceService.cleanup_stale_connections
      Rails.logger.info "VoiceConnectionCleanupJob completed successfully"
    rescue => e
      Rails.logger.error "Error in VoiceConnectionCleanupJob: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")
      raise e
    end
  end
end
