# AWS Configuration
# This initializer sets up AWS SDK configuration for the application

# Configure AWS SDK using Rails credentials
Rails.application.config.after_initialize do
  begin
    aws_credentials = Rails.application.credentials.aws

    if aws_credentials.present? && aws_credentials[:access_key_id].present? && aws_credentials[:secret_access_key].present?
      Aws.config.update({
        region: aws_credentials[:region] || "us-east-1",
        credentials: Aws::Credentials.new(
          aws_credentials[:access_key_id],
          aws_credentials[:secret_access_key]
        )
      })

      Rails.logger.info("AWS Textract service is configured and available using Rails credentials")
    else
      Rails.logger.warn("AWS Textract service is not available - missing credentials in Rails credentials")
      Rails.logger.warn("Please add AWS credentials to Rails credentials: aws.access_key_id, aws.secret_access_key, aws.region")
    end
  rescue => e
    Rails.logger.error("Error configuring AWS: #{e.message}")
    Rails.logger.warn("AWS Textract service is not available - error loading credentials")
  end
end
