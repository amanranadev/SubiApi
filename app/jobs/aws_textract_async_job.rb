class AwsTextractAsyncJob < ActiveJob::Base
  queue_as :default

  # Legacy compatibility shim for previously enqueued jobs referencing this class.
  # Current codebase uses synchronous Textract flow via AwsTextractService and
  # page-by-page processing for large PDFs. This job intentionally no-ops.
  def perform(*_args)
    Rails.logger.info("AwsTextractAsyncJob invoked as legacy no-op; ignoring args")
  end
end
