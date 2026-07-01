# RubyLLM configuration
RubyLLM.configure do |config|
  # Configure OpenAI API key - prioritize Rails credentials, fallback to ENV
  config.openai_api_key = Rails.application.credentials.dig(:openai, :api_key) || ENV["OPENAI_API_KEY"]

  # Configure HTTP timeouts for AI processing
  # AI document analysis can take several minutes for complex documents
  config.request_timeout = ENV.fetch("OPENAI_TIMEOUT", 600).to_i # 10 minutes default

  # Configure retry behavior for better reliability
  config.max_retries = ENV.fetch("OPENAI_MAX_RETRIES", 3).to_i
  config.retry_interval = ENV.fetch("OPENAI_RETRY_INTERVAL", 2).to_f
  config.retry_backoff_factor = ENV.fetch("OPENAI_RETRY_BACKOFF", 2).to_f
  config.retry_interval_randomness = ENV.fetch("OPENAI_RETRY_RANDOMNESS", 0.5).to_f

  # Configure other providers if needed in the future
  # config.gemini_api_key = Rails.application.credentials.dig(:gemini, :api_key) || ENV['GEMINI_API_KEY']
  # config.anthropic_api_key = Rails.application.credentials.dig(:anthropic, :api_key) || ENV['ANTHROPIC_API_KEY']
end
