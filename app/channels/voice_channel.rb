class VoiceChannel < ApplicationCable::Channel
  # Class-level storage for audio chunks (instance variables don't persist between message handlers)
  @@audio_chunks = {}
  @@chunks_mutex = Mutex.new

  def subscribed
    stream_for current_user

    # Send connection confirmation
    transmit({
      type: "connection_established",
      message: "Connected to voice channel",
      user_id: current_user.id
    })
  end

  def unsubscribed
    user_id = current_user.id

    # Clean up any chunks for this user when they disconnect
    @@chunks_mutex.synchronize do
      @@audio_chunks.delete_if { |audio_id, data| data[:user_id] == user_id }
    end

    # Notify VoiceService to disconnect the OpenAI websocket connection
    begin
      VoiceService.disconnect_user(user_id)
      Rails.logger.info "Disconnected VoiceService connection for user #{user_id} on channel unsubscribe"
    rescue => e
      Rails.logger.error "Error disconnecting VoiceService for user #{user_id}: #{e.message}"
    end
  end

  def start_session(data)
    job_id = SecureRandom.uuid
    session_data = data.is_a?(Hash) ? data.slice("transaction_id") : {}
    VoiceProcessingJob.perform_later(current_user.id, session_data, "session", job_id)

    transmit({
      type: "session_started",
      job_id: job_id,
      message: "Starting Realtime API session...",
      timestamp: Time.current.iso8601
    })
  end

  def process_voice(data)
    # Handle incoming voice data from frontend (single chunk)
    audio_data = data["audio"]

    if audio_data.present?
      # Clean and validate base64 format before processing
      cleaned_audio_data = audio_data.gsub(/\s/, "")
      unless cleaned_audio_data.is_a?(String) && cleaned_audio_data.match?(/\A[A-Za-z0-9+\/]*={0,2}\z/)
        Rails.logger.error "Invalid base64 format in process_voice. Length: #{audio_data.length}, first 50 chars: #{audio_data[0..49].inspect}"
        transmit({
          type: "error",
          message: "Invalid audio data format. Please try recording again.",
          timestamp: Time.current.iso8601
        })
        return
      end

      # Queue background job for voice processing
      job_id = SecureRandom.uuid
      VoiceProcessingJob.perform_later(current_user.id, cleaned_audio_data, "voice", job_id)

      transmit({
        type: "voice_processing_started",
        job_id: job_id,
        message: "Processing voice input...",
        timestamp: Time.current.iso8601
      })
    else
      transmit({
        type: "error",
        message: "No audio data provided",
        timestamp: Time.current.iso8601
      })
    end
  end

  def process_voice_start(data)
    # Start receiving chunked audio data
    audio_id = data["audio_id"]
    audio_data = data["audio"]

    if audio_data.present? && audio_id.present?
      # Validate first chunk is valid base64
      cleaned_audio_data = audio_data.gsub(/\s/, "")
      unless cleaned_audio_data.is_a?(String) && cleaned_audio_data.match?(/\A[A-Za-z0-9+\/]*={0,2}\z/)
        Rails.logger.error "Invalid base64 format in first chunk for audio_id: #{audio_id}"
        transmit({
          type: "error",
          message: "Invalid audio data format. Please try recording again.",
          timestamp: Time.current.iso8601
        })
        return
      end

      @@chunks_mutex.synchronize do
        # Clean up any existing chunks with the same audio_id (shouldn't happen, but safety check)
        if @@audio_chunks[audio_id]
          Rails.logger.warn "Found existing chunks for audio_id: #{audio_id}, cleaning up before starting new recording"
          @@audio_chunks.delete(audio_id)
        end

        # Store the first chunk with user_id for cleanup
        @@audio_chunks[audio_id] = {
          user_id: current_user.id,
          chunks: {},
          total_chunks: data["total_chunks"].to_i,
          format: data["format"],
          mime_type: data["mimeType"],
          timestamp: data["timestamp"],
          created_at: Time.current
        }
        @@audio_chunks[audio_id][:chunks][0] = cleaned_audio_data
      end

      transmit({
        type: "voice_chunk_received",
        audio_id: audio_id,
        chunk_index: 0,
        message: "Receiving audio data...",
        timestamp: Time.current.iso8601
      })
    else
      transmit({
        type: "error",
        message: "Missing audio data or audio_id",
        timestamp: Time.current.iso8601
      })
    end
  end

  def process_voice_chunk(data)
    # Receive additional chunks
    audio_id = data["audio_id"]
    audio_data = data["audio"]
    chunk_index = data["chunk_index"].to_i

    if audio_data.present? && audio_id.present?
      # Validate chunk is valid base64
      cleaned_audio_data = audio_data.gsub(/\s/, "")
      unless cleaned_audio_data.is_a?(String) && cleaned_audio_data.match?(/\A[A-Za-z0-9+\/]*={0,2}\z/)
        Rails.logger.error "Invalid base64 format in chunk #{chunk_index} for audio_id: #{audio_id}"
        transmit({
          type: "error",
          message: "Invalid audio data format in chunk. Please try recording again.",
          timestamp: Time.current.iso8601
        })
        return
      end

      @@chunks_mutex.synchronize do
        if @@audio_chunks[audio_id] && @@audio_chunks[audio_id][:user_id] == current_user.id
          @@audio_chunks[audio_id][:chunks][chunk_index] = cleaned_audio_data

          received = @@audio_chunks[audio_id][:chunks].keys.length
          total = @@audio_chunks[audio_id][:total_chunks]

          transmit({
            type: "voice_chunk_received",
            audio_id: audio_id,
            chunk_index: chunk_index,
            received_chunks: received,
            total_chunks: total,
            message: "Receiving audio data... (#{received}/#{total})",
            timestamp: Time.current.iso8601
          })
        else
          transmit({
            type: "error",
            message: "Chunk not started or belongs to different user",
            timestamp: Time.current.iso8601
          })
        end
      end
    else
      transmit({
        type: "error",
        message: "Missing audio data or audio_id",
        timestamp: Time.current.iso8601
      })
    end
  end

  def process_voice_end(data)
    # Finalize and process complete audio data
    audio_id = data["audio_id"]

    if audio_id.present?
      chunks_data = nil

      @@chunks_mutex.synchronize do
        # Clean up stale chunks (older than 5 minutes) before processing
        now = Time.current
        @@audio_chunks.delete_if do |id, chunk_data|
          if chunk_data[:created_at] && (now - chunk_data[:created_at]) > 300
            Rails.logger.warn "Cleaning up stale audio chunks for audio_id: #{id} (age: #{(now - chunk_data[:created_at]).round(1)}s)"
            true
          else
            false
          end
        end

        if @@audio_chunks[audio_id] && @@audio_chunks[audio_id][:user_id] == current_user.id
          chunks_data = @@audio_chunks[audio_id].dup

          # Validate chunk age (should be recent)
          if chunks_data[:created_at] && (Time.current - chunks_data[:created_at]) > 60
            Rails.logger.warn "Processing old audio chunks (age: #{(Time.current - chunks_data[:created_at]).round(1)}s) for audio_id: #{audio_id}"
          end
        else
          transmit({
            type: "error",
            message: "Missing audio_id or chunks not found for this user",
            timestamp: Time.current.iso8601
          })
          return
        end
      end

      if chunks_data
        # Check if all chunks received
        expected_indices = (0...chunks_data[:total_chunks]).to_a
        received_indices = chunks_data[:chunks].keys.map(&:to_i).sort

        if expected_indices == received_indices && chunks_data[:chunks].values.all?(&:present?)
          # Reassemble the base64 audio data in order
          complete_base64_audio = expected_indices.map { |i| chunks_data[:chunks][i] }.join("")

          # Clean whitespace from reassembled base64
          complete_base64_audio = complete_base64_audio.gsub(/\s/, "")

          # Validate base64 format before processing
          unless complete_base64_audio.is_a?(String) && complete_base64_audio.match?(/\A[A-Za-z0-9+\/]*={0,2}\z/)
            Rails.logger.error "Invalid base64 format after reassembly. Length: #{complete_base64_audio.length}, first 100 chars: #{complete_base64_audio[0..99].inspect}"
            Rails.logger.error "Chunk count: #{chunks_data[:chunks].keys.length}, expected: #{chunks_data[:total_chunks]}"
            transmit({
              type: "error",
              message: "Invalid audio data format. Please try recording again.",
              timestamp: Time.current.iso8601
            })
            @@chunks_mutex.synchronize do
              @@audio_chunks.delete(audio_id)
            end
            return
          end

          # Validate that base64 can be decoded (test decode a small portion)
          begin
            test_decode = Base64.decode64(complete_base64_audio[0..[ 100, complete_base64_audio.length - 1 ].min])
            if test_decode.nil? || test_decode.empty?
              Rails.logger.error "Base64 decode test failed: decoded data is nil or empty"
              transmit({
                type: "error",
                message: "Invalid audio data format. Please try recording again.",
                timestamp: Time.current.iso8601
              })
              @@chunks_mutex.synchronize do
                @@audio_chunks.delete(audio_id)
              end
              return
            end
          rescue => e
            Rails.logger.error "Base64 decode test failed: #{e.message}"
            transmit({
              type: "error",
              message: "Invalid audio data format. Please try recording again.",
              timestamp: Time.current.iso8601
            })
            @@chunks_mutex.synchronize do
              @@audio_chunks.delete(audio_id)
            end
            return
          end

          # Queue background job for voice processing
          job_id = SecureRandom.uuid
          VoiceProcessingJob.perform_later(current_user.id, complete_base64_audio, "voice", job_id)

          # Clean up
          @@chunks_mutex.synchronize do
            @@audio_chunks.delete(audio_id)
          end

          transmit({
            type: "voice_processing_started",
            job_id: job_id,
            message: "Processing voice input...",
            timestamp: Time.current.iso8601
          })
        else
          missing = expected_indices - received_indices
          transmit({
            type: "error",
            message: "Not all audio chunks received. Missing: #{missing.join(', ')}",
            timestamp: Time.current.iso8601
          })

          # Clean up incomplete chunks
          @@chunks_mutex.synchronize do
            @@audio_chunks.delete(audio_id)
          end
        end
      end
    else
      transmit({
        type: "error",
        message: "Missing audio_id",
        timestamp: Time.current.iso8601
      })
    end
  end

  def send_message(data)
    # Handle text message from frontend
    message = data["message"]

    if message.present?
      # Queue background job for text processing
      job_id = SecureRandom.uuid
      VoiceProcessingJob.perform_later(current_user.id, message, "text", job_id)

      transmit({
        type: "message_processing_started",
        job_id: job_id,
        message: "Processing message...",
        timestamp: Time.current.iso8601
      })
    else
      transmit({
        type: "error",
        message: "No message provided",
        timestamp: Time.current.iso8601
      })
    end
  end

  private

  def current_user
    # Get user from JWT token in connection
    @current_user ||= connection.current_user
  end
end
