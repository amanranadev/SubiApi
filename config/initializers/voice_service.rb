# Voice Service Configuration
Rails.application.configure do
  # OpenAI API Configuration
  # Use the same credentials path as other services: openai: api_key
  config.openai_api_key = Rails.application.credentials.dig(:openai, :api_key) || ENV["OPENAI_API_KEY"]

  # Voice Service Settings
  config.voice_service = {
    # WebSocket connection settings
    connection_timeout: 30.seconds,
    reconnect_attempts: 3,
    reconnect_delay: 5.seconds,

    # Audio settings
    input_audio_format: "pcm16",
    output_audio_format: "pcm16",
    sample_rate: 24000,

    # Voice detection settings
    voice_activity_detection: {
      threshold: 0.5,
      prefix_padding_ms: 300,
      silence_duration_ms: 500
    },

    # System instructions
    system_instructions: <<~INSTRUCTIONS
      You are a helpful assistant for a real estate transaction management system called SubiAPI.

      You can help users with the following tasks:
      1. Create new real estate transactions
      2. Complete transaction tasks
      3. View urgent/past due tasks
      4. Add new contacts
      5. Answer questions about the system

      When users speak to you:
      - Listen carefully and use the appropriate tools
      - Be concise and helpful in your responses
      - Ask for clarification if needed
      - Always confirm actions before executing them

      For transaction creation, always ask for the property address if not provided.
      For task completion, ask for the specific task ID if not clear.

      Remember: You are helping real estate professionals manage their transactions efficiently.
    INSTRUCTIONS
  }
end
