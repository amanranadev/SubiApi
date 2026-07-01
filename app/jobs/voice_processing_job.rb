class VoiceProcessingJob < ActiveJob::Base
  queue_as :default

  def perform(user_id, input_data, input_type = "voice", job_id = nil)
    Rails.logger.info "VoiceProcessingJob started with user_id: #{user_id}, input_type: #{input_type}, job_id: #{job_id}"
    Rails.logger.info "User ID class: #{user_id.class}, value: #{user_id.inspect}"

    # Try multiple lookup methods
    user = User.find_by(id: user_id)
    Rails.logger.info "User.find_by(id: user_id) result: #{user ? user.email : 'nil'}"

    if user.nil?
      # Try with string conversion
      user = User.find_by(id: user_id.to_s)
      Rails.logger.info "User.find_by(id: user_id.to_s) result: #{user ? user.email : 'nil'}"
    end

    if user.nil?
      # Try with UUID parsing
      begin
        uuid = UUID.parse(user_id.to_s)
        user = User.find_by(id: uuid)
        Rails.logger.info "User.find_by(id: UUID.parse(user_id)) result: #{user ? user.email : 'nil'}"
      rescue => e
        Rails.logger.error "UUID parsing failed: #{e.message}"
      end
    end

    unless user
      Rails.logger.error "User not found with ID: #{user_id} (class: #{user_id.class})"
      Rails.logger.error "Available users: #{User.pluck(:id, :email).first(5)}"
      Rails.logger.error "Database connection status: #{ActiveRecord::Base.connection.active?}"
      return
    end

    Rails.logger.info "Processing #{input_type} input for user #{user.id} (#{user.email})"

    voice_service = nil

    begin
      # Broadcast job started
      begin
        broadcast_job_started(user, job_id, input_type)
      rescue => e
        Rails.logger.error "Error broadcasting job started: #{e.message}"
        # Continue anyway - this is not critical
      end

      context_transaction_id = input_data.is_a?(Hash) ? input_data&.dig("transaction_id") : nil
      voice_service = VoiceService.new(user, job_id, context_transaction_id: context_transaction_id)

      if input_type == "session"
        # Just start the Realtime API session
        session_result = voice_service.start_realtime_session

        begin
          if session_result[:success]
            broadcast_job_completed(user, job_id, session_result)
          else
            broadcast_voice_error(user, session_result[:error], job_id)
            broadcast_job_failed(user, job_id, session_result[:error])
          end
        rescue => e
          Rails.logger.error "Error broadcasting session result: #{e.message}"
        end
      else
        # Start Realtime API session if not already started
        session_result = voice_service.start_realtime_session

        if session_result[:success]
          # Process the input based on type
          result = if input_type == "voice"
            voice_service.process_voice_input(input_data, job_id)
          else
            voice_service.process_text_message(input_data, job_id)
          end

          begin
            if result && result[:success]
              # Broadcast job completed
              broadcast_job_completed(user, job_id, result)
            else
              error_message = result && result[:error] ? result[:error] : "Unknown error processing input"
              # Broadcast error
              broadcast_voice_error(user, error_message, job_id)
              # Broadcast job failed
              broadcast_job_failed(user, job_id, error_message)
            end
          rescue => e
            Rails.logger.error "Error broadcasting result: #{e.message}"
          end
        else
          begin
            # Broadcast error
            error_message = session_result[:error] || "Failed to start session"
            broadcast_voice_error(user, error_message, job_id)
            # Broadcast job failed
            broadcast_job_failed(user, job_id, error_message)
          rescue => e
            Rails.logger.error "Error broadcasting session error: #{e.message}"
          end
        end
      end

    rescue => e
      Rails.logger.error "Error processing voice input: #{e.message}"
      Rails.logger.error "Error class: #{e.class}"
      Rails.logger.error e.backtrace.join("\n")

      # Broadcast error (only if user is available)
      begin
        if user
          broadcast_voice_error(user, e.message, job_id)
          broadcast_job_failed(user, job_id, e.message)
        end
      rescue => broadcast_error
        Rails.logger.error "Error broadcasting error message: #{broadcast_error.message}"
      end

      # Re-raise the exception so Sidekiq can handle retries
      raise e
    ensure
      # Only disconnect if this is a text-only job
      # Session and voice jobs should keep the connection alive for responses
      begin
        if input_type == "text" && voice_service
          voice_service.disconnect
        end
      rescue => disconnect_error
        Rails.logger.error "Error disconnecting voice service: #{disconnect_error.message}"
        # Don't re-raise - ensure blocks should complete
      end
    end
  end

  private

  def broadcast_job_started(user, job_id, input_type)
    VoiceChannel.broadcast_to(
      user,
      {
        type: "job_started",
        job_id: job_id,
        input_type: input_type,
        message: "Processing #{input_type} input...",
        timestamp: Time.current.iso8601
      }
    )
  end

  def broadcast_job_completed(user, job_id, result)
    VoiceChannel.broadcast_to(
      user,
      {
        type: "job_completed",
        job_id: job_id,
        result: result,
        timestamp: Time.current.iso8601
      }
    )
  end

  def broadcast_job_failed(user, job_id, error)
    VoiceChannel.broadcast_to(
      user,
      {
        type: "job_failed",
        job_id: job_id,
        error: error,
        timestamp: Time.current.iso8601
      }
    )
  end

  def broadcast_voice_response(user, result, job_id)
    VoiceChannel.broadcast_to(
      user,
      {
        type: "voice_response",
        transcription: result[:transcription],
        response: result[:response],
        audio_response: result[:audio_response],
        job_id: job_id,
        timestamp: Time.current.iso8601
      }
    )
  end

  def broadcast_voice_error(user, error, job_id)
    VoiceChannel.broadcast_to(
      user,
      {
        type: "voice_error",
        error: error,
        job_id: job_id,
        timestamp: Time.current.iso8601
      }
    )
  end
end
