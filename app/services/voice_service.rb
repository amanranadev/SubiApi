require "openai"
require "websocket-client-simple"
require "json"
require "digest"

class VoiceService
  # For WebSocket (not WebRTC), we specify model in the URL
  # Available models: gpt-4o-realtime-preview (latest), gpt-realtime-mini (smaller/faster)
  OPENAI_REALTIME_API_URL = "wss://api.openai.com/v1/realtime?model=gpt-realtime"

  # Class-level connection management to prevent multiple connections per user
  @@active_connections = {}
  @@connection_mutex = Mutex.new
  @@connection_attempts = {} # Track connection attempts to prevent rapid reconnections

  def self.active_connection_for_user(user_id)
    @@connection_mutex.synchronize do
      @@active_connections[user_id]
    end
  end

  def self.cleanup_stale_connections
    cleaned_count = 0
    @@connection_mutex.synchronize do
      current_time = Time.current
      connections_to_cleanup = []

      @@active_connections.each do |user_id, connection_data|
        service = connection_data[:service]
        last_activity = connection_data[:last_activity] || connection_data[:created_at]
        inactive_time = current_time - last_activity

        # Check if websocket is actually still open
        websocket = service.instance_variable_get(:@websocket)
        is_websocket_open = false
        begin
          if websocket
            if websocket.respond_to?(:open?)
              is_websocket_open = websocket.open?
            elsif websocket.respond_to?(:ready_state)
              is_websocket_open = websocket.ready_state == 1
            else
              # Can't verify, assume it might be open
              is_websocket_open = service.instance_variable_get(:@is_connected)
            end
          end
        rescue => e
          Rails.logger.warn "Error checking websocket state during cleanup for user #{user_id}: #{e.message}"
          is_websocket_open = false
        end

        # Check if there's an active response in progress
        current_response_id = service.instance_variable_get(:@current_response_id)
        has_active_response = current_response_id.present?

        # Clean up if:
        # 1. Inactive for more than 15 minutes (reduced from 30) AND no active response
        # 2. Websocket is not actually open AND no active response
        # 3. Service is marked as disconnected
        should_cleanup = false
        if !service.instance_variable_get(:@is_connected)
          Rails.logger.info "Cleaning up connection for user #{user_id} (marked as disconnected)"
          should_cleanup = true
        elsif inactive_time > 900 && !has_active_response # 15 minutes of inactivity, but only if no active response
          Rails.logger.info "Cleaning up stale connection for user #{user_id} (inactive for #{inactive_time.to_i} seconds, no active response)"
          should_cleanup = true
        elsif !is_websocket_open && websocket && !has_active_response
          Rails.logger.info "Cleaning up connection for user #{user_id} (websocket is not open, no active response)"
          should_cleanup = true
        elsif has_active_response
          Rails.logger.debug "Skipping cleanup for user #{user_id} (active response in progress: #{current_response_id})"
        end

        if should_cleanup
          connections_to_cleanup << [ user_id, service ]
        end
      end

      # Clean up outside the iteration to avoid modification during iteration
      connections_to_cleanup.each do |user_id, service|
        begin
          service.disconnect rescue nil
        rescue => e
          Rails.logger.error "Error disconnecting stale service for user #{user_id}: #{e.message}"
        end
        @@active_connections.delete(user_id)
        @@connection_attempts.delete(user_id)
        cleaned_count += 1
      end

      Rails.logger.info "Cleanup complete: #{cleaned_count} connections cleaned up, #{@@active_connections.length} connections remaining"
    end
    cleaned_count
  end

  def self.disconnect_user(user_id)
    @@connection_mutex.synchronize do
      if @@active_connections[user_id]
        Rails.logger.info "Disconnecting user #{user_id} on request"
        @@active_connections[user_id][:service].disconnect rescue nil
        @@active_connections.delete(user_id)
        @@connection_attempts.delete(user_id)
      end
    end
  end

  def self.connection_stats
    @@connection_mutex.synchronize do
      {
        total_connections: @@active_connections.length,
        connections: @@active_connections.map do |user_id, data|
          service = data[:service]
          websocket = service.instance_variable_get(:@websocket)
          is_connected = service.instance_variable_get(:@is_connected)

          websocket_open = false
          begin
            if websocket
              if websocket.respond_to?(:open?)
                websocket_open = websocket.open?
              elsif websocket.respond_to?(:ready_state)
                websocket_open = websocket.ready_state == 1
              end
            end
          rescue
            websocket_open = false
          end

          {
            user_id: user_id,
            created_at: data[:created_at],
            last_activity: data[:last_activity],
            status: data[:status],
            is_connected: is_connected,
            websocket_open: websocket_open,
            age_seconds: (Time.current - data[:created_at]).to_i,
            inactive_seconds: (Time.current - (data[:last_activity] || data[:created_at])).to_i
          }
        end
      }
    end
  end

  def self.verify_connection_health(user_id)
    @@connection_mutex.synchronize do
      return { healthy: false, reason: "No connection found" } unless @@active_connections[user_id]

      connection_data = @@active_connections[user_id]
      service = connection_data[:service]
      websocket = service.instance_variable_get(:@websocket)
      is_connected = service.instance_variable_get(:@is_connected)

      # Check websocket state
      websocket_open = false
      begin
        if websocket
          if websocket.respond_to?(:open?)
            websocket_open = websocket.open?
          elsif websocket.respond_to?(:ready_state)
            websocket_open = websocket.ready_state == 1
          end
        end
      rescue => e
        return { healthy: false, reason: "Error checking websocket: #{e.message}" }
      end

      # Check if connection is too old
      connection_age = Time.current - connection_data[:created_at]
      if connection_age > 3600 # 1 hour
        return { healthy: false, reason: "Connection too old (#{connection_age.to_i}s)" }
      end

      # Check if inactive too long
      last_activity = connection_data[:last_activity] || connection_data[:created_at]
      inactive_time = Time.current - last_activity
      if inactive_time > 900 # 15 minutes
        return { healthy: false, reason: "Inactive too long (#{inactive_time.to_i}s)" }
      end

      if is_connected && websocket_open
        return { healthy: true }
      else
        return { healthy: false, reason: "Not connected (is_connected: #{is_connected}, websocket_open: #{websocket_open})" }
      end
    end
  end

  def initialize(user, job_id = nil, context_transaction_id: nil)
    @user = user
    @job_id = job_id
    @context_transaction_id = context_transaction_id
    @websocket = nil
    @is_connected = false
    @session_id = SecureRandom.uuid
    @response_data = {}
    @current_response_id = nil
    @pending_audio_chunks = [] # Buffer chunks that arrive before response.created
    @response_audio_done = {} # Track which responses have finished audio output
    @send_mutex = Mutex.new # Mutex to synchronize WebSocket sends
    @pending_messages = {} # Store composed messages awaiting user confirmation
    @pending_response_creates = {} # Track pending response.create requests to match with response.created
    @response_created_for_turn = false # Track if we've created a response for the current turn (prevents multiple response.create calls)
    @current_turn_type = nil # Track turn type: :audio or :function_call
    @pending_function_outputs = {} # Track pending function_call_output items waiting for conversation.item.created
    @broadcasted_audio_chunks = {} # Track broadcasted audio chunks by response_id to prevent duplicates

    unless @user
      raise ArgumentError, "User cannot be nil"
    end
  end

  def start_realtime_session
    Rails.logger.info "Starting OpenAI Realtime API session for user #{@user.id}"

    @@connection_mutex.synchronize do
      # Check if user already has an active connection
      if @@active_connections[@user.id]
        existing_service = @@active_connections[@user.id][:service]
        is_connected = existing_service.instance_variable_get(:@is_connected)
        websocket = existing_service.instance_variable_get(:@websocket)

        # Check if the connection is actually still valid
        # Need to verify websocket exists AND is open/usable
        websocket_valid = false
        begin
          if websocket && websocket.respond_to?(:open?)
            websocket_valid = websocket.open?
          elsif websocket && websocket.respond_to?(:ready_state)
            # Alternative check for websocket state
            websocket_valid = websocket.ready_state == 1  # OPEN state
          elsif websocket
            # If websocket exists but we can't check state, assume it's valid but log a warning
            Rails.logger.warn "WebSocket exists but cannot verify state for user #{@user.id}"
            websocket_valid = true  # Optimistic - will fail gracefully if actually closed
          end
        rescue => e
          Rails.logger.warn "Error checking websocket state for user #{@user.id}: #{e.message}"
          websocket_valid = false
        end

        # Also check if connection is too old (more than 1 hour)
        connection_age = Time.current - (@@active_connections[@user.id][:created_at] || Time.current)
        connection_too_old = connection_age > 3600 # 1 hour

        if is_connected && websocket && websocket_valid && !connection_too_old
          Rails.logger.info "User #{@user.id} already has an active connection, reusing existing session"

          # Verify websocket handler thread is still alive
          websocket_thread_alive = false
          begin
            if websocket.respond_to?(:instance_variable_get)
              ws_thread = websocket.instance_variable_get(:@thread) rescue nil
              if ws_thread
                websocket_thread_alive = ws_thread.alive?
                Rails.logger.info "WebSocket handler thread status: #{ws_thread.status}, alive: #{websocket_thread_alive}"
              else
                Rails.logger.warn "Could not access WebSocket thread - handlers may not be active"
              end
            end
          rescue => e
            Rails.logger.warn "Error checking websocket thread status: #{e.message}"
          end

          unless websocket_thread_alive
            Rails.logger.warn "WebSocket handler thread is not alive, connection may not receive messages. Creating new connection."
            # Clean up stale connection and create new one
            begin
              existing_service.disconnect rescue nil
            rescue => disconnect_error
              Rails.logger.error "Error disconnecting stale service: #{disconnect_error.message}"
            end
            @@active_connections.delete(@user.id)
            @@connection_attempts.delete(@user.id)
            # Fall through to create new connection
          else
            @websocket = websocket
            @is_connected = is_connected
            @session_id = existing_service.instance_variable_get(:@session_id)
            # Copy other state that might be needed
            @current_response_id = existing_service.instance_variable_get(:@current_response_id)

            # Update last_activity when reusing connection
            @@active_connections[@user.id][:last_activity] = Time.current

            return {
              success: true,
              session_id: @session_id,
              message: "Reusing existing realtime session"
            }
          end
        else
          # Clean up stale connection
          cleanup_reason = []
          cleanup_reason << "not connected" unless is_connected
          cleanup_reason << "websocket invalid" unless websocket_valid
          cleanup_reason << "connection too old (#{connection_age.to_i}s)" if connection_too_old

          Rails.logger.info "User #{@user.id} has stale/invalid connection (#{cleanup_reason.join(', ')}), cleaning up and creating new one"
          begin
            existing_service.disconnect rescue nil
          rescue => disconnect_error
            Rails.logger.error "Error disconnecting stale service: #{disconnect_error.message}"
          end
          @@active_connections.delete(@user.id)
          @@connection_attempts.delete(@user.id)
        end
      end

      # Check if there was a recent connection attempt to prevent rapid reconnections
      last_attempt = @@connection_attempts[@user.id]
      if last_attempt && (Time.current - last_attempt) < 3.seconds
        Rails.logger.warn "User #{@user.id} has recent connection attempt, waiting to prevent rapid reconnections"
        sleep(2)
      end

      # Record this connection attempt
      @@connection_attempts[@user.id] = Time.current

      # Register this connection attempt to prevent concurrent connections
      @@active_connections[@user.id] = {
        service: self,
        created_at: Time.current,
        last_activity: Time.current,
        status: "connecting"
      }
    end

    begin
      connect_to_realtime_api
      configure_session

      # Update connection status to connected
      @@connection_mutex.synchronize do
        if @@active_connections[@user.id]
          @@active_connections[@user.id][:status] = "connected"
        end
      end

      {
        success: true,
        session_id: @session_id,
        message: "Realtime session started"
      }
    rescue => e
      Rails.logger.error "Failed to start realtime session: #{e.message}"
      {
        success: false,
        error: e.message
      }
    end
  end

  def process_voice_input(audio_data, job_id = nil)
    @job_id = job_id

    # Check if we have an active connection and verify it's actually open
    unless @is_connected && @websocket
      Rails.logger.error "No active WebSocket connection for user #{@user.id}"
      # Try to start a new session
      session_result = start_realtime_session
      unless session_result[:success]
        return {
          success: false,
          error: "No active WebSocket connection and failed to reconnect: #{session_result[:error]}"
        }
      end
    end

    # Verify websocket is actually open before using it
    begin
      health_check = VoiceService.verify_connection_health(@user.id)
      unless health_check[:healthy]
        Rails.logger.warn "WebSocket connection unhealthy for user #{@user.id}: #{health_check[:reason]}, reconnecting..."
        @is_connected = false
        # Clean up unhealthy connection
        VoiceService.disconnect_user(@user.id)
        session_result = start_realtime_session
        unless session_result[:success]
          return {
            success: false,
            error: "WebSocket connection unhealthy and failed to reconnect: #{session_result[:error]}"
          }
        end
      end
    rescue => e
      Rails.logger.error "Error checking websocket health for user #{@user.id}: #{e.message}"
      Rails.logger.error "Reconnecting due to websocket health check error..."
      @is_connected = false
      # Clean up on error
      VoiceService.disconnect_user(@user.id) rescue nil
      session_result = start_realtime_session
      unless session_result[:success]
        return {
          success: false,
          error: "WebSocket error and failed to reconnect: #{session_result[:error]}"
        }
      end
    end

    # Keep connection alive
    begin
      keep_alive
    rescue => e
      Rails.logger.warn "Error in keep_alive for user #{@user.id}: #{e.message}"
      # Continue anyway - keep_alive is not critical
    end

    begin
      # Validate base64 string format before decoding
      if audio_data.nil? || !audio_data.is_a?(String) || audio_data.empty?
        Rails.logger.error "Audio data is nil, wrong type, or empty"
        return {
          success: false,
          error: "Invalid audio data format. Please try recording again."
        }
      end

      # Clean and validate base64 string (remove whitespace, validate format)
      cleaned_audio_data = audio_data.gsub(/\s/, "")
      unless cleaned_audio_data.match?(/\A[A-Za-z0-9+\/]*={0,2}\z/)
        Rails.logger.error "Invalid base64 format detected. Length: #{audio_data.length}, first 50 chars: #{audio_data[0..49].inspect}"
        return {
          success: false,
          error: "Invalid audio data format. Please try recording again."
        }
      end

      # Decode base64 WebM audio
      begin
        # Log base64 info before decoding for debugging
        Rails.logger.info "Decoding base64 audio: #{cleaned_audio_data.length} chars base64"

        webm_binary = Base64.decode64(cleaned_audio_data)

        # Validate decoded size is reasonable (base64 is ~4/3 the size of binary)
        expected_min_binary_size = (cleaned_audio_data.length * 3 / 4).floor - 10 # Allow some padding variance
        if webm_binary.length < expected_min_binary_size * 0.8 # Allow 20% variance for padding
          Rails.logger.error "Decoded binary size suspiciously small: #{webm_binary.length} bytes (expected at least ~#{expected_min_binary_size} from #{cleaned_audio_data.length} base64 chars)"
          Rails.logger.error "This suggests base64 string may be corrupted or incomplete"
        end
      rescue => e
        Rails.logger.error "Failed to decode base64 audio data: #{e.message}"
        Rails.logger.error "Base64 string length: #{cleaned_audio_data.length}, first 100 chars: #{cleaned_audio_data[0..99].inspect}"
        Rails.logger.error "Base64 string last 50 chars: #{cleaned_audio_data[-50..-1].inspect}" if cleaned_audio_data.length > 50
        return {
          success: false,
          error: "Invalid audio data format. Please try recording again."
        }
      end

      # Validate WebM data before conversion
      if webm_binary.nil? || webm_binary.empty?
        Rails.logger.error "WebM audio data is empty or nil after decoding"
        Rails.logger.error "Original base64 length: #{cleaned_audio_data.length}"
        return {
          success: false,
          error: "No audio data received. Please try recording again."
        }
      end

      # Check minimum size (WebM files should be at least a few hundred bytes)
      if webm_binary.length < 100
        Rails.logger.error "WebM audio data too small: #{webm_binary.length} bytes"
        Rails.logger.error "First 20 bytes: #{webm_binary[0..19].bytes.inspect}"
        return {
          success: false,
          error: "Audio data too short. Please record at least 100ms of audio."
        }
      end

      # Validate that decoded data looks like audio (check magic bytes)
      format_detected = detect_audio_format(webm_binary)
      if format_detected.start_with?("unknown")
        Rails.logger.error "Decoded data does not appear to be valid audio format"
        Rails.logger.error "Detected format: #{format_detected}"
        Rails.logger.error "First 20 bytes: #{webm_binary[0..19].bytes.inspect}"
        Rails.logger.error "Decoded data length: #{webm_binary.length} bytes"
        Rails.logger.error "Original base64 length: #{cleaned_audio_data.length} chars"
        return {
          success: false,
          error: "Invalid audio data format. Please try recording again."
        }
      end

      Rails.logger.info "Processing audio: #{webm_binary.length} bytes, format: #{format_detected}, first 4 bytes: #{webm_binary[0..3].bytes.inspect}"

      # Convert audio to PCM16 (OpenAI requires PCM16)
      pcm16_audio = convert_audio_to_pcm16(webm_binary)

      if pcm16_audio.nil?
        Rails.logger.error "Failed to convert audio to PCM16 for user #{@user.id}"
        return {
          success: false,
          error: "Failed to convert audio format. Please ensure FFmpeg is installed and the audio file is valid."
        }
      end

      # Validate PCM16 audio length (must be even - 16-bit = 2 bytes per sample)
      if pcm16_audio.length % 2 != 0
        Rails.logger.error "Invalid PCM16 audio: odd byte length (#{pcm16_audio.length})"
        return {
          success: false,
          error: "Invalid audio format: odd byte length"
        }
      end

      # Calculate duration to verify minimum 100ms requirement
      # PCM16 at 24kHz: 24000 samples/sec * 2 bytes/sample = 48000 bytes/sec
      # 100ms = 0.1 sec = 4800 bytes minimum
      bytes_per_sample = 2
      sample_rate = 24000
      samples = pcm16_audio.length / bytes_per_sample
      duration_ms = (samples.to_f / sample_rate) * 1000


      if duration_ms < 100
        Rails.logger.error "Audio too short: #{duration_ms.round(2)}ms (minimum 100ms required)"
        return {
          success: false,
          error: "Audio too short: #{duration_ms.round(2)}ms (minimum 100ms required)"
        }
      end

      # Encode PCM16 as base64 (no newlines/whitespace)
      # Use strict_encode64 to avoid any newlines
      pcm16_base64 = Base64.strict_encode64(pcm16_audio)

      # Verify base64 encoding is correct (should only contain A-Z, a-z, 0-9, +, /, =)
      if pcm16_base64.match?(/[^A-Za-z0-9+\/=]/)
        Rails.logger.error "Invalid base64 encoding detected (contains invalid characters)"
        return {
          success: false,
          error: "Invalid base64 encoding"
        }
      end


      begin
        send_audio_to_realtime(pcm16_base64)
      rescue => audio_error
        Rails.logger.error "Error sending audio to realtime API: #{audio_error.message}"
        Rails.logger.error "Error class: #{audio_error.class}"
        Rails.logger.error audio_error.backtrace.join("\n") if audio_error.backtrace

        # Don't close connection for audio errors - might be recoverable
        unless audio_error.message.include?("not connected") || audio_error.message.include?("nil")
          # Only mark as disconnected if it's a connection error
          if audio_error.message.include?("closed") || audio_error.message.include?("SSL") || audio_error.is_a?(Errno::EPIPE)
            @is_connected = false
          end
        end

        return {
          success: false,
          error: "Error sending audio: #{audio_error.message}"
        }
      end

      {
        success: true,
        message: "Voice input sent to Realtime API"
      }
    rescue => e
      Rails.logger.error "Error processing voice input: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")
      {
        success: false,
        error: e.message
      }
    end
  end

  def process_text_message(message, job_id = nil)
    @job_id = job_id

    # Check if we have an active connection
    unless @is_connected && @websocket
      Rails.logger.error "No active WebSocket connection for user #{@user.id}"
      return {
        success: false,
        error: "No active WebSocket connection. Please start a session first."
      }
    end

    begin
      send_text_to_realtime(message)

      {
        success: true,
        message: "Text message sent to Realtime API"
      }
    rescue => e
      Rails.logger.error "Error processing text message: #{e.message}"
      {
        success: false,
        error: e.message
      }
    end
  end

  def disconnect
    current_response_id = @current_response_id
    has_active_response = current_response_id.present?

    Rails.logger.info "Disconnecting from OpenAI Realtime API for user #{@user.id}#{has_active_response ? " (WARNING: Active response in progress: #{current_response_id})" : ""}"

    # Mark as disconnected first to prevent race conditions
    @is_connected = false

    # Close WebSocket safely
    if @websocket
      begin
        # Check if websocket is still open before trying to close
        if @websocket.respond_to?(:open?) && @websocket.open?
          @websocket.close
        elsif @websocket.respond_to?(:ready_state) && @websocket.ready_state == 1
          @websocket.close
        else
          # Try to close anyway, but don't error if it fails
          @websocket.close rescue nil
        end
      rescue => e
        Rails.logger.warn "Error closing WebSocket: #{e.message}"
      ensure
        @websocket = nil
      end
    end

    # Remove from active connections registry
    @@connection_mutex.synchronize do
      # Only delete if this service instance is the one in the registry
      if @@active_connections[@user.id] && @@active_connections[@user.id][:service] == self
        @@active_connections.delete(@user.id)
        @@connection_attempts.delete(@user.id)
        Rails.logger.info "Removed connection from registry for user #{@user.id}"
      else
        Rails.logger.warn "Connection for user #{@user.id} not found in registry or belongs to different service instance"
      end
    end

    # Clear instance variables to free memory
    @response_data = {}
    @current_response_id = nil
    @pending_audio_chunks = []
    @response_audio_done = {}

    Rails.logger.info "Disconnected from OpenAI Realtime API for user #{@user.id}"
  end

  def keep_alive
    # Method to keep the connection alive and prevent premature disconnection
    Rails.logger.info "Keeping connection alive for user #{@user.id}"
    @last_activity = Time.current

    # Update the connection's last_activity in the registry
    @@connection_mutex.synchronize do
      if @@active_connections[@user.id]
        @@active_connections[@user.id][:last_activity] = @last_activity
      end
    end
  end

  def attempt_reconnect
    Rails.logger.info "Attempting to reconnect to OpenAI Realtime API for user #{@user.id}"

    # Mark as disconnected first
    old_websocket = @websocket
    @is_connected = false

    # Reset all state variables since we're starting a new session
    @current_response_id = nil
    @pending_audio_chunks = []
    @response_audio_done = {}
    @session_id = SecureRandom.uuid
    @pending_chunks_timeout_set = false

    # Clean up old connection
    begin
      old_websocket.close if old_websocket
    rescue => e
      Rails.logger.warn "Error closing old WebSocket during reconnect: #{e.message}"
    end

    @websocket = nil

    # Try to reconnect
    begin
      connect_to_realtime_api
      configure_session

      # Update connection status
      @@connection_mutex.synchronize do
        if @@active_connections[@user.id]
          @@active_connections[@user.id][:status] = "connected"
          @@active_connections[@user.id][:service] = self
          @@active_connections[@user.id][:created_at] = Time.current
        end
      end

      Rails.logger.info "Successfully reconnected to OpenAI Realtime API for user #{@user.id}"
      true
    rescue => e
      Rails.logger.error "Failed to reconnect to OpenAI Realtime API: #{e.message}"
      @is_connected = false

      # Clean up failed connection attempt
      @@connection_mutex.synchronize do
        @@active_connections.delete(@user.id) if @@active_connections[@user.id]
      end

      false
    end
  end

  private

  def connect_to_realtime_api
    Rails.logger.info "Connecting to OpenAI Realtime API for user #{@user.id}"

    # Validate API key (this will raise if invalid or placeholder)
    begin
      api_key = openai_api_key
      if api_key.blank?
        raise "OpenAI API key is not configured. Please set OPENAI_API_KEY environment variable or configure in credentials."
      end
    rescue => e
      Rails.logger.error "API key validation failed: #{e.message}"
      raise e
    end

    begin
      # Add a small delay to prevent rapid reconnections
      sleep(0.5)

      # IMPORTANT: Set up handlers BEFORE connecting to ensure they're active
      @websocket = WebSocket::Client::Simple.connect(
        OPENAI_REALTIME_API_URL,
        headers: {
          "Authorization" => "Bearer #{api_key}",
          "OpenAI-Beta" => "realtime=v1"
        }
      )

      # Check if connection was successful
      if @websocket.nil?
        raise "Failed to establish WebSocket connection to OpenAI Realtime API"
      end

      # Set up handlers IMMEDIATELY after connection
      setup_websocket_handlers

      # Wait for connection to fully establish and handlers to be active
      sleep(1.5)

      # Verify connection is actually open
      websocket_open = false
      begin
        if @websocket.respond_to?(:open?)
          websocket_open = @websocket.open?
        elsif @websocket.respond_to?(:ready_state)
          websocket_open = @websocket.ready_state == 1
        end
      rescue => e
        Rails.logger.warn "Could not verify websocket state: #{e.message}"
      end

      unless websocket_open
        Rails.logger.error "WebSocket connection is not open after setup!"
        raise "WebSocket connection failed to establish"
      end

      @is_connected = true
      Rails.logger.info "Successfully connected to OpenAI Realtime API for user #{@user.id}"

    rescue => e
      Rails.logger.error "Failed to connect to OpenAI Realtime API: #{e.message}"
      @websocket&.close rescue nil
      @websocket = nil
      @is_connected = false
      raise e
    end
  end

  def setup_websocket_handlers
    service = self

    @websocket.on :message do |msg|
      # Extract actual data from WebSocket message
      # Handle both String and Frame::Data objects
      begin
        # Extract actual data from WebSocket message
        # Handle WebSocket::Frame::Data objects which wrap the actual data
        raw_data = if msg.data.respond_to?(:data)
          # WebSocket::Frame::Data object - extract the actual data
          msg.data.data
        elsif msg.data.is_a?(String)
          msg.data
        elsif msg.data.respond_to?(:to_s)
          msg.data.to_s
        else
          msg.data
        end

        # Get encoding and length
        data_encoding = raw_data.encoding rescue Encoding::UTF_8
        data_length = raw_data.length rescue 0

        # Skip empty messages
        if data_length == 0
          next
        end

        # Check if it's binary data
        # Primary indicator: ASCII_8BIT encoding (binary)
        # Secondary: invalid UTF-8 or too small to be JSON
        is_binary = (data_encoding == Encoding::ASCII_8BIT)

        # If not obviously binary, check if it's valid UTF-8
        if !is_binary && data_length > 0
          utf8_test = raw_data.dup.force_encoding(Encoding::UTF_8)
          is_binary = !utf8_test.valid_encoding?
        end

        if is_binary && data_length > 20
          # Binary data - this might be audio output from OpenAI
          # But first, check if it's accidentally encoded JSON (shouldn't happen, but let's be safe)
          begin
            # Try to force UTF-8 encoding and see if it's readable JSON
            test_decode = raw_data.dup.force_encoding(Encoding::UTF_8)
            if test_decode.valid_encoding? && test_decode.strip.match?(/\A[\s]*\{/)
              # This looks like JSON text, not binary audio - try parsing it
              begin
                parsed_data = JSON.parse(test_decode)
        service.send(:handle_realtime_message, parsed_data)
                next
              rescue JSON::ParserError
                # If JSON parsing fails, it's probably actual binary - continue below
              end
            end
          rescue => e
            # If we can't check, assume it's valid binary
          end

          # Binary data - this might be audio output from OpenAI
          # But first, check if it's actually text data (like keepalive messages)
          # Decode and check if it's readable text
          begin
            test_string = raw_data.dup.force_encoding(Encoding::UTF_8)
            if test_string.valid_encoding? && test_string.match?(/\A[[:print:][:space:]]+\z/)
              # This is readable text, not audio - likely a keepalive message or error text
              next
            end
          rescue => e
            # If we can't decode, assume it's binary audio
          end

          # Binary data - this is audio output from OpenAI
          # Binary WebSocket messages don't include response_id, so we use the current active response
          current_response_id = service.instance_variable_get(:@current_response_id)

          service.send(:handle_audio_data, raw_data, current_response_id)
        elsif is_binary && data_length <= 20
          # Very small binary chunks - likely keepalive pings, padding, or WebSocket control frames
        else
          # Try to parse as JSON
          json_string = raw_data.to_s.force_encoding(Encoding::UTF_8)

          # Skip if it looks like it might be binary (all non-printable or control characters)
          if json_string.bytes.all? { |b| b < 32 && ![ 9, 10, 13 ].include?(b) }
            next
          end

          parsed_data = JSON.parse(json_string)
          service.send(:handle_realtime_message, parsed_data)
        end
      rescue JSON::ParserError => e
        # If JSON parsing fails, check if it might be binary audio
        if data_length > 20
          # Try to handle as binary if it's large enough
          if is_binary || data_length > 100
            service.send(:handle_audio_data, raw_data)
          end
        else
          # Very small chunks - definitely skip (control frames, padding, etc.)
          # Don't log as warning, just debug
        end
      rescue => e
        Rails.logger.error "Unexpected error processing message: #{e.message}"
        Rails.logger.error "Message data type: #{msg.data.class}, length: #{data_length}"
        Rails.logger.error "Message data preview: #{raw_data.inspect[0..200]}"
        Rails.logger.error e.backtrace.join("\n")
      end
    end

    @websocket.on :open do
      if service.instance_variable_get(:@user)
        Rails.logger.info "=== Realtime WebSocket connection opened for user #{service.instance_variable_get(:@user).id} ==="
        Rails.logger.info "WebSocket object: #{@websocket.inspect[0..200]}"
        service.send(:broadcast_status, "connected", "Connected to OpenAI Realtime API")
      else
        Rails.logger.error "Realtime WebSocket connection opened but user is nil"
        service.send(:broadcast_error, "User authentication failed")
      end
    end

    @websocket.on :close do |code, reason|
      user = service.instance_variable_get(:@user)
      if user
        Rails.logger.info "Realtime WebSocket connection closed for user #{user.id}: #{code} - #{reason}"
      else
        Rails.logger.error "Realtime WebSocket connection closed but user is nil: #{code} - #{reason}"
      end

      # Use mutex to ensure atomic state update
      send_mutex = service.instance_variable_get(:@send_mutex)
      if send_mutex
        send_mutex.synchronize do
          service.instance_variable_set(:@is_connected, false)
        end
      else
        # Fallback if mutex not available
        service.instance_variable_set(:@is_connected, false)
      end

      # Clean up connection from registry
      if user
        @@connection_mutex.synchronize do
          if @@active_connections[user.id] && @@active_connections[user.id][:service] == service
            Rails.logger.info "Removing connection from registry for user #{user.id} due to websocket close"
            @@active_connections.delete(user.id)
            @@connection_attempts.delete(user.id)
          end
        end
      end

      # Clean up websocket reference
      service.instance_variable_set(:@websocket, nil)

      service.send(:broadcast_status, "disconnected", "Disconnected from OpenAI Realtime API")
    end

    @websocket.on :error do |error|
      user = service.instance_variable_get(:@user)
      if user
        Rails.logger.error "Realtime WebSocket error for user #{user.id}: #{error.message}"
      else
        Rails.logger.error "Realtime WebSocket error but user is nil: #{error.message}"
      end

      # Handle specific error types
      if error.message.include?("stream closed in another thread")
        Rails.logger.warn "WebSocket stream closed in another thread - this is usually due to concurrent connections"
        service.send(:broadcast_error, "Connection was closed by another process. Please try again.")
      else
        service.send(:broadcast_error, "WebSocket error: #{error.message}")
      end

      # Use mutex to ensure atomic state update
      send_mutex = service.instance_variable_get(:@send_mutex)
      if send_mutex
        send_mutex.synchronize do
          service.instance_variable_set(:@is_connected, false)
        end
      else
        # Fallback if mutex not available
        service.instance_variable_set(:@is_connected, false)
      end

      # Clean up connection from registry on error
      if user
        @@connection_mutex.synchronize do
          if @@active_connections[user.id] && @@active_connections[user.id][:service] == service
            Rails.logger.info "Removing connection from registry for user #{user.id} due to websocket error"
            begin
              # Try to close websocket if still exists
              websocket = service.instance_variable_get(:@websocket)
              websocket.close rescue nil
            rescue => e
              Rails.logger.warn "Error closing websocket during error cleanup: #{e.message}"
            end
            @@active_connections.delete(user.id)
            @@connection_attempts.delete(user.id)
          end
        end
      end

      # Clean up websocket reference
      service.instance_variable_set(:@websocket, nil)
    end
  end

  def configure_session
    # Wait a moment for the connection to be fully established
    sleep(0.5)

    # Configure session according to OpenAI Realtime API spec
    # Reference: https://platform.openai.com/docs/guides/realtime
    config = {
      type: "session.update",
      session: {
        # For WebSocket (not WebRTC), we use flat structure, not nested audio object
        # WebRTC uses nested audio.input.format.type, but WebSocket uses simple string format
        modalities: [ "text", "audio" ],  # Both text and audio - text for tools, audio for voice responses
        instructions: build_system_instructions,
        voice: "alloy",
        # For WebSocket, audio format is specified as simple strings, not nested objects
        # Note: WebRTC uses nested structure like audio.input.format.type="audio/pcm"
        # But WebSocket uses flat format strings: input_audio_format="pcm16"
        input_audio_format: "pcm16",  # 16-bit PCM, 24kHz, mono (for WebSocket)
        output_audio_format: "pcm16", # 16-bit PCM, 24kHz, mono (for WebSocket)
        temperature: 0.6, # Minimum allowed by OpenAI Realtime API (0.6-2.0), using minimum for more deterministic responses
        max_response_output_tokens: 4096,
        # Manual commit mode - we control when turns end
        # No turn_detection means manual commit
        input_audio_transcription: {
          model: "whisper-1",
          language: "en"  # Force English language for transcription
        },
        tools: available_functions
      }
    }

    # Validate the config structure before sending
    unless config[:type] == "session.update"
      Rails.logger.error "Invalid session config type: #{config[:type]}"
      raise "Invalid session config: type must be 'session.update'"
    end

    unless config[:session].is_a?(Hash)
      Rails.logger.error "Invalid session config: session must be a Hash"
      raise "Invalid session config: session must be a Hash"
    end

    send_realtime_message(config)

    # Wait for session to be configured and verify we receive session.created
    # This is a critical check - if we don't receive session.created, the connection isn't working
    session_created_received = false
    max_wait_time = 5.0
    wait_interval = 0.1
    waited_time = 0.0

    while !session_created_received && waited_time < max_wait_time && @is_connected
      sleep(wait_interval)
      waited_time += wait_interval
      session_created_received = @session_id.present?
    end

    unless session_created_received
      Rails.logger.error "❌ WARNING: Did not receive session.created after #{waited_time}s - connection may not be receiving messages!"
      Rails.logger.error "This indicates the websocket handler is not receiving messages from OpenAI"
    end
  end

  # Convert any audio format to PCM16 using FFmpeg
  # Supports: WebM, M4A, AAC, MP3, WAV, OGG, etc.
  def convert_audio_to_pcm16(audio_data)
    return nil unless system("which ffmpeg > /dev/null 2>&1")

    require "tempfile"
    require "open3"

    input_file = nil
    pcm_file = nil

    begin
      # Validate input data
      if audio_data.nil? || audio_data.empty?
        Rails.logger.error "convert_audio_to_pcm16: audio_data is nil or empty"
        return nil
      end

      # Detect audio format from magic bytes for logging
      format_detected = detect_audio_format(audio_data)
      Rails.logger.info "Detected audio format: #{format_detected}"

      # Additional validation: reject unknown formats immediately
      if format_detected.start_with?("unknown")
        Rails.logger.error "Audio data format is unknown/corrupted, rejecting before FFmpeg processing"
        Rails.logger.error "Detected format: #{format_detected}"
        Rails.logger.error "First 20 bytes: #{audio_data[0..19].bytes.inspect}"
        Rails.logger.error "Data length: #{audio_data.length} bytes"
        return nil
      end

      # Use generic extension - FFmpeg auto-detects format from content
      input_file = Tempfile.new([ "audio_input", ".bin" ])
      pcm_file = Tempfile.new([ "audio_output", ".pcm" ])

      input_file.binmode
      bytes_written = input_file.write(audio_data)
      input_file.flush
      input_file.close

      # Verify file was written correctly
      file_size = File.size(input_file.path)
      if file_size != audio_data.length || bytes_written != audio_data.length
        Rails.logger.error "File size mismatch: wrote #{bytes_written} bytes, file is #{file_size} bytes, expected #{audio_data.length} bytes"
        return nil
      end

      # Convert to PCM16: 24kHz, mono, 16-bit signed little-endian
      # FFmpeg auto-detects input format from file content
      cmd = [ "ffmpeg", "-y", "-i", input_file.path, "-ar", "24000", "-ac", "1", "-f", "s16le", pcm_file.path ]

      stdout, stderr, status = Open3.capture3(*cmd)

      if status.success?
        pcm_data = File.binread(pcm_file.path)
        Rails.logger.info "Successfully converted #{format_detected} to PCM16: #{pcm_data.length} bytes"
        pcm_data
      else
        Rails.logger.error "FFmpeg conversion failed: #{stderr}"
        Rails.logger.error "Input file size: #{audio_data.length} bytes"
        Rails.logger.error "Input file first 20 bytes: #{audio_data[0..19].bytes.inspect}"
        Rails.logger.error "Detected format: #{format_detected}"
        # Try to provide more helpful error message
        if stderr.include?("Invalid argument") || stderr.include?("Invalid data found")
          Rails.logger.error "FFmpeg indicates invalid/corrupted input data"
        end
        nil
      end
    rescue => e
      Rails.logger.error "Error converting audio: #{e.message}"
      Rails.logger.error e.backtrace.join("\n") if e.backtrace
      nil
    ensure
      input_file&.unlink
      pcm_file&.unlink
    end
  end

  # Detect audio format from magic bytes
  def detect_audio_format(data)
    return "unknown" if data.nil? || data.length < 12

    bytes = data[0..11].bytes

    # WebM/Matroska: starts with EBML header 0x1A 0x45 0xDF 0xA3
    if bytes[0..3] == [ 0x1A, 0x45, 0xDF, 0xA3 ]
      return "webm"
    end

    # M4A/MP4/AAC: starts with 'ftyp' at offset 4
    if data[4..7] == "ftyp"
      return "m4a/mp4"
    end

    # MP3: starts with 0xFF 0xFB or ID3 tag
    if (bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0) || data[0..2] == "ID3"
      return "mp3"
    end

    # WAV: starts with 'RIFF'
    if data[0..3] == "RIFF"
      return "wav"
    end

    # OGG: starts with 'OggS'
    if data[0..3] == "OggS"
      return "ogg"
    end

    # FLAC: starts with 'fLaC'
    if data[0..3] == "fLaC"
      return "flac"
    end

    "unknown (first bytes: #{bytes[0..3].inspect})"
  end

  # Alias for backward compatibility
  alias_method :convert_webm_to_pcm16, :convert_audio_to_pcm16

  def send_audio_to_realtime(audio_base64)
    unless @is_connected
      Rails.logger.error "Cannot send audio: not connected"
      return
    end

    # Ensure base64 string has no whitespace (should already be clean from strict_encode64)
    audio_base64 = audio_base64.gsub(/\s/, "") if audio_base64.is_a?(String)

    # Verify it's valid base64 before sending
    unless audio_base64.match?(/\A[A-Za-z0-9+\/]*={0,2}\z/)
      Rails.logger.error "Invalid base64 string detected before sending"
      raise "Invalid base64 audio data"
    end

    # Check if we have a valid amount of audio data
    # Base64 encoded PCM16 at 24kHz: ~2 bytes per sample, 24000 samples/sec = 48000 bytes/sec
    # 100ms minimum = ~4800 bytes = ~6400 base64 chars
    # But we'll be more lenient and just check it's not empty
    if audio_base64.nil? || audio_base64.empty? || audio_base64.length < 100
      Rails.logger.error "Audio buffer too small or empty: #{audio_base64&.length || 0} chars. Minimum 100 chars required (about 75 bytes PCM)."
      broadcast_error("Audio buffer too small. Please record at least 100ms of audio.")
      return
    end

    # Wait for any active response to complete before sending new audio
    # Also check for pending response.create requests (multiple concurrent requests)
    @pending_response_creates ||= {}
    has_pending_requests = @pending_response_creates.any?

    if @current_response_id.present? || has_pending_requests
      pending_info = has_pending_requests ? " (#{@pending_response_creates.length} pending request(s))" : ""

      # Wait up to 15 seconds for the response to complete (increased to handle slower responses)
      # This prevents premature clearing of response state during normal conversation flow
      max_wait_time = 15.0
      wait_interval = 0.1
      waited_time = 0.0

      while (@current_response_id.present? || @pending_response_creates.any?) && waited_time < max_wait_time && @is_connected
        sleep(wait_interval)
        waited_time += wait_interval

        # Check if connection is still open
        begin
          websocket_open = @websocket&.respond_to?(:open?) ? @websocket.open? : (@websocket && @is_connected)
          unless websocket_open
            Rails.logger.error "Connection closed while waiting for response to complete"
            @is_connected = false
            @current_response_id = nil
            @pending_response_creates.clear
            broadcast_error("Connection to OpenAI closed. Please try again.")
            return
          end
        rescue => e
          Rails.logger.warn "Error checking websocket state while waiting: #{e.message}"
          # Continue waiting - might be a transient error
        end

        # Clean up old pending requests (older than 5 seconds - reduced from 10 to prevent accumulation)
        current_time = Time.current
        @pending_response_creates.delete_if do |req_id, req_data|
          age = current_time - req_data[:timestamp]
          if age > 5.0
            true
          else
            false
          end
        end
      end

      if @current_response_id.present? || @pending_response_creates.any?
        # CRITICAL: Do NOT clear response_id on timeout
        # Only clear on protocol events (response.done, response.audio.done, response.output_item.done)
        # If we timeout, log a warning but keep the state - the response may still be processing
        if waited_time >= max_wait_time
          # Do NOT clear @current_response_id here - wait for protocol events
          # Only clear old pending requests that are definitely stale
          current_time = Time.current
          @pending_response_creates.delete_if do |req_id, req_data|
            age = current_time - req_data[:timestamp]
            age > 10.0 # Only clear requests older than 10 seconds
          end
        else
          # Connection closed or other issue - don't clear state yet
          Rails.logger.info "Stopped waiting early (connection issue or response completed), keeping state for now"
        end
      else
      end
    end

    # Chunk the audio if it's too large (max ~30KB per message to avoid WebSocket limits)
    # Base64 encoding increases size by ~33%, so 30KB base64 ≈ ~22KB binary
    max_chunk_size = 30_000

    if audio_base64.length <= max_chunk_size
      # Send in a single message if small enough
      message = {
        type: "input_audio_buffer.append",
        audio: audio_base64
      }


      # Validate audio is not empty
      if audio_base64.blank? || audio_base64.length < 100
        Rails.logger.error "Not sending audio - too small or empty: #{audio_base64.length} chars"
        broadcast_error("Audio buffer too small. Please record more audio.")
        return
      end

      send_realtime_message(message)
      Rails.logger.info "Audio appended to buffer: #{audio_base64.length} base64 chars"

      # Wait for the audio data to be processed by OpenAI before committing
      # 0.3s was too short and caused "buffer too small: 0.00ms" errors
      # Scale wait time based on audio size: larger audio needs more time
      base_wait = 0.5
      size_factor = [ audio_base64.length / 50_000.0, 1.0 ].min  # up to 1s extra for large audio
      wait_time = base_wait + size_factor
      sleep(wait_time)

      # Commit and create response (manual commit mode)
      unless @websocket && @is_connected && (@websocket.respond_to?(:open?) ? @websocket.open? : true)
        Rails.logger.error "Connection not available when trying to commit audio buffer"
        broadcast_error("Connection lost before committing audio. Please try again.")
        return
      end

      # Skip commit if there's already an active response (prevents duplicate commits)
      if @current_response_id.present?
        Rails.logger.warn "Skipping audio commit - response #{@current_response_id} is still active"
        return
      end

      begin
        send_realtime_message({ type: "input_audio_buffer.commit" })
        Rails.logger.info "Audio buffer committed successfully"
      rescue => e
        Rails.logger.error "Error committing audio buffer: #{e.message}"
        broadcast_error("Error committing audio: #{e.message}")
        return
      end

      # CRITICAL: Mark this as an audio turn and create response
      # Only create response if we haven't already created one for this turn
      @current_turn_type = :audio
      @response_created_for_turn = false

      # Create response with audio enabled (audio settings come from session config)
      # This is the ONLY place we create response after audio commit
      begin
        unless @response_created_for_turn
          send_realtime_message({
            type: "response.create",
            response: {
              modalities: [ "audio", "text" ]
            }
          })
          @response_created_for_turn = true
        else
        end
      rescue => e
        Rails.logger.error "Error creating response: #{e.message}"
        # Don't raise - might already exist
      end
    else
      # Chunk the base64 audio and send multiple append messages
      chunks = []
      base64_chunk_size = (max_chunk_size / 4) * 4  # Ensure 4-char alignment for base64

      (0...audio_base64.length).step(base64_chunk_size) do |i|
        chunks << audio_base64.slice(i, base64_chunk_size)
      end

      total_length = audio_base64.length

      total_sent = 0
      chunks.each_with_index do |chunk, index|
        # Verify chunk is not empty
        if chunk.blank?
          Rails.logger.warn "Skipping empty chunk at index #{index}"
          next
        end

        message = {
          type: "input_audio_buffer.append",
          audio: chunk
        }


        # Retry logic for chunk sends with exponential backoff
        max_retries = 3
        retry_count = 0
        chunk_sent = false

        while retry_count < max_retries && !chunk_sent
          begin
            send_realtime_message(message)
            total_sent += chunk.length
            chunk_sent = true
          rescue => e
            retry_count += 1
            is_connection_error = e.message.include?("closed") || e.message.include?("SSL") ||
                                   e.is_a?(Errno::EPIPE) || e.message.include?("not open") ||
                                   e.message.include?("nil")

            Rails.logger.warn "Error sending audio chunk #{index + 1} (attempt #{retry_count}/#{max_retries}): #{e.message}"

            if is_connection_error
              # Connection error - try to reconnect if we haven't exceeded retries
              if retry_count < max_retries
                Rails.logger.info "Connection error detected, attempting to reconnect before retry..."
                reconnect_success = attempt_reconnect

                unless reconnect_success
                  Rails.logger.error "Failed to reconnect after connection error (chunk #{index + 1}/#{chunks.length})"
                  @is_connected = false
                  broadcast_error("Connection lost while sending audio. Please try again.")
                  return
                end

                # Wait longer after reconnect to ensure session is fully configured
                # Session config waits 1.0s, so we wait a bit more to be safe
                sleep(1.5)
              else
                Rails.logger.error "Connection error after #{max_retries} retries (chunk #{index + 1}/#{chunks.length})"
                @is_connected = false
                broadcast_error("Connection to OpenAI closed. Please try again.")
                return
              end
            else
              # Non-connection error - exponential backoff and retry
              if retry_count < max_retries
                sleep_time = 0.1 * (2 ** (retry_count - 1))
                Rails.logger.info "Retrying chunk send in #{sleep_time}s..."
                sleep(sleep_time)
              else
                Rails.logger.error "Failed to send chunk after #{max_retries} retries: #{e.message}"
                @is_connected = false
                broadcast_error("Error sending audio: #{e.message}")
                return
              end
            end
          end
        end

        unless chunk_sent
          Rails.logger.error "Failed to send chunk #{index + 1} after all retries"
          @is_connected = false
          broadcast_error("Failed to send audio chunk. Please try again.")
          return
        end

        # Small delay between chunks to ensure proper processing
        # With server VAD, we send chunks continuously and server handles commits automatically
        # Small delay to avoid overwhelming the connection
        sleep(0.05) if index < chunks.length - 1
      end

      # Verify we sent all the data
      if total_sent != total_length
        Rails.logger.error "Data mismatch: sent #{total_sent} chars but expected #{total_length} chars!"
        broadcast_error("Error: Not all audio data was sent. Please try again.")
        return
      else
      end
    end

    # Wait for all chunks to be processed into the buffer
    # Increased from 0.3s — short waits caused "buffer too small: 0.00ms" errors
    sleep(0.8)

    # Commit the audio buffer (manual commit mode)
    unless @websocket && @is_connected && (@websocket.respond_to?(:open?) ? @websocket.open? : true)
      Rails.logger.error "Connection not available when trying to commit audio buffer"
      broadcast_error("Connection lost before committing audio. Please try again.")
      return
    end

    total_sent_chars = audio_base64.length

    if total_sent_chars < 100
      Rails.logger.error "Not committing - total audio sent is too small: #{total_sent_chars} chars (minimum 100 required)"
      broadcast_error("Audio buffer too small. Please record more audio.")
      return
    end

    # Skip commit if there's already an active response (prevents duplicate commits)
    if @current_response_id.present?
      Rails.logger.warn "Skipping chunked audio commit - response #{@current_response_id} is still active"
      return
    end

    begin
      send_realtime_message({ type: "input_audio_buffer.commit" })
      Rails.logger.info "Chunked audio buffer committed successfully (#{total_sent_chars} chars)"
    rescue => e
      Rails.logger.error "Error committing audio buffer: #{e.message}"
      broadcast_error("Error committing audio: #{e.message}")
      return
    end

      # Create response with audio enabled (audio settings come from session config)

      # CRITICAL: This should only be called after audio commit
      # If we're here, it means audio was committed and we need to create a response
      # Mark this as an audio turn
      @current_turn_type = :audio
      @response_created_for_turn = false

      # Generate a unique request ID to track this specific response.create
      request_id = SecureRandom.uuid
      request_timestamp = Time.current

      # Track this pending response.create request
      @pending_response_creates ||= {}
      @pending_response_creates[request_id] = {
        timestamp: request_timestamp,
        job_id: @job_id
      }

      begin
        unless @response_created_for_turn
          send_realtime_message({
            type: "response.create",
            response: {
              modalities: [ "audio", "text" ]
            }
          })
          @response_created_for_turn = true
        end

      # Verify connection is still open after sending
      if @websocket && @websocket.respond_to?(:open?)
        websocket_open = @websocket.open?
        unless websocket_open
          Rails.logger.error "WARNING: WebSocket closed immediately after sending response.create!"
        end
      end

      # Note: We don't wait here because the job should complete quickly
      # The WebSocket message handler runs in a background thread and will
      # process messages asynchronously. The connection must stay alive
      # for responses to arrive.
      Rails.logger.info "Response.create sent - messages will arrive asynchronously via WebSocket handler thread"

      # Verify websocket handler thread is still alive after sending
      begin
        if @websocket && @websocket.respond_to?(:instance_variable_get)
          ws_thread = @websocket.instance_variable_get(:@thread) rescue nil
          if ws_thread
            thread_alive = ws_thread.alive?
            Rails.logger.info "WebSocket handler thread after response.create: status=#{ws_thread.status}, alive=#{thread_alive}"
            unless thread_alive
              Rails.logger.error "CRITICAL: WebSocket handler thread is NOT alive! Messages will not be received!"
            end
          else
            Rails.logger.warn "Could not access WebSocket thread after response.create"
          end
        end
      rescue => e
        Rails.logger.warn "Error checking websocket thread after response.create: #{e.message}"
      end

      # CRITICAL: Don't block waiting for response.created - it will arrive asynchronously
      # handle_response_created will clear all pending requests when it receives response.created
      # This prevents blocking and accumulation of stale pending requests
      Rails.logger.debug "response.create sent (request_id: #{request_id}), response.created will be handled asynchronously by handle_response_created"
    rescue => e
      Rails.logger.error "Error creating response: #{e.message}"
      Rails.logger.error e.backtrace.join("\n") if e.backtrace
      broadcast_error("Error creating response: #{e.message}")
      # Don't raise - might already exist
    end
  end

  def send_text_to_realtime(text)
    return unless @is_connected

    send_realtime_message({
      type: "conversation.item.create",
      item: {
        type: "message",
        role: "user",
        content: [
          {
            type: "input_text",
            text: text
          }
        ]
      }
    })
  end

  def send_realtime_message(message)
    # Use mutex to synchronize sends and prevent race conditions
    @send_mutex.synchronize do
      # Validate websocket state before sending
      unless @websocket
        Rails.logger.error "Cannot send message: WebSocket is nil"
        @is_connected = false
        raise "WebSocket connection is nil"
      end

      # Check connection state atomically with the send
      websocket_open = false
      begin
        if @websocket.respond_to?(:open?)
          websocket_open = @websocket.open?
        elsif @websocket.respond_to?(:ready_state)
          websocket_open = @websocket.ready_state == 1
        elsif @websocket
          # Can't verify, but websocket exists - try anyway if @is_connected
          websocket_open = @is_connected
        end
      rescue => e
        Rails.logger.error "Error checking websocket state before send: #{e.message}"
        websocket_open = false
      end

      unless websocket_open && @is_connected
        Rails.logger.error "Cannot send message: WebSocket is not open (open: #{websocket_open}, is_connected: #{@is_connected})"
        @is_connected = false
        raise "WebSocket connection is not open"
      end

      begin
        json_message = JSON.generate(message)
        # Perform the actual send - this should be atomic with the state check above
        @websocket.send(json_message)
      rescue => e
        Rails.logger.error "Error sending message to OpenAI Realtime API: #{e.message}"
        Rails.logger.error "Message type: #{message[:type] || message['type']}"
        Rails.logger.error "Error class: #{e.class}"

        # Check if it's a connection-related error
        if e.message.include?("closed") || e.message.include?("SSL") || e.is_a?(Errno::EPIPE) ||
           e.message.include?("broken pipe") || e.message.include?("Connection reset")
          Rails.logger.error "Connection error detected: #{e.message}"
          @is_connected = false
        end

        Rails.logger.error e.backtrace.join("\n") if e.backtrace

        # Mark as disconnected if write fails
        @is_connected = false
        raise e
      end
    end
  end

  def handle_realtime_message(message)
    msg_type = message["type"]

    case msg_type
    when "session.created"
      handle_session_created(message)
    when "conversation.item.created"
      handle_item_created(message)
    when "conversation.item.updated"
      handle_item_updated(message)
    when "conversation.item.input_audio_buffer.speech_started"
      handle_speech_started(message)
    when "conversation.item.input_audio_buffer.speech_stopped"
      handle_speech_stopped(message)
    when "conversation.item.input_audio_buffer.committed"
      handle_audio_committed(message)
    when /^conversation\.item\.input_audio_transcription/
      # Transcription events - handle separately, don't send as audio
      handle_transcription_event(message)
    when "response.created"
      handle_response_created(message)
    when "response.audio.delta"
      handle_audio_delta(message)
    when "response.audio.done"
      handle_audio_done(message)
    when "response.output_audio.delta"
      handle_audio_delta(message)
    when "response.output_audio.done"
      handle_audio_done(message)
    when "response.done"
      handle_response_done(message)
    when "pong"
      # Connection keepalive - no logging needed
    when "response.output_audio_transcript.delta"
      Rails.logger.debug "Received audio transcript delta"
      # This is transcription, not audio output - can be ignored or handled separately
    when "response.output_audio_transcript.done"
      # Audio transcript completed - no action needed
    when "response.content_part.done"
      part = message["part"]
      if part && part["type"] == "audio"
        response_id = message["response_id"] || @current_response_id
        if response_id && @broadcasted_audio_chunks&.any? { |key, _| key.start_with?("#{response_id}:") }
          # Skip - already streaming via response.audio.delta
        elsif part["audio"]
          broadcast_audio(part["audio"], response_id)
        end
      end
    when "response.output_item.done"
      item = message["item"]
      if item && item["type"] == "message" && item["content"]
        item["content"].each do |content_part|
          if content_part["type"] == "audio"
            response_id = message["response_id"] || @current_response_id
            if response_id && @broadcasted_audio_chunks&.any? { |key, _| key.start_with?("#{response_id}:") }
              # Skip - already streaming via response.audio.delta
            elsif content_part["audio"]
              broadcast_audio(content_part["audio"], response_id)
            end
          end
        end
      end
    when "error"
      handle_error(message)
    else
      Rails.logger.debug "Unhandled realtime message type: #{msg_type}"
      Rails.logger.debug "Message content: #{message.inspect[0..200]}"
    end
  end

  def handle_transcription_event(message)
    # Handle transcription events - these are text, not audio
    msg_type = message["type"]

    case msg_type
    when "conversation.item.input_audio_transcription.delta"
      transcript = message["transcript"]
      Rails.logger.debug "Input audio transcription delta: #{transcript}"
      if transcript.present?
        broadcast_message({
          type: "input_transcription_delta",
          delta: transcript,
          timestamp: Time.current.iso8601
        })
      end
    when "conversation.item.input_audio_transcription.completed"
      transcript = message["transcript"]
      Rails.logger.info "Input audio transcription completed: #{transcript}"
      # Broadcast as text message, not audio
      broadcast_message({
        type: "transcription",
        transcript: transcript,
        timestamp: Time.current.iso8601
      })
    else
      Rails.logger.debug "Unhandled transcription event: #{msg_type}"
    end
  end

  def handle_audio_data(audio_data, response_id = nil)
    begin
      # Use current response_id if not provided (for binary WebSocket chunks)
      response_id ||= @current_response_id

      # Verify it's actually audio data (PCM16 binary, should be reasonable size)
      # PCM16 at 24kHz = 48000 samples/sec = 96000 bytes/sec, so even 100ms = 9600 bytes
      # But OpenAI might send smaller initial chunks

      # First check: is it text? (like "keepalive ping timeout")
      begin
        test_string = audio_data.dup.force_encoding(Encoding::UTF_8)
        if test_string.valid_encoding? && test_string.match?(/\A[[:print:][:space:]]+\z/)
          return
        end
      rescue => e
        # If we can't decode, assume it's binary audio
      end

      # Second check: minimum size (very small chunks are likely control frames)
      if audio_data.length < 20
        Rails.logger.debug "Skipping very small binary chunk (#{audio_data.length} bytes) - likely keepalive ping or control frame"
        return
      end

      # Log small chunks for debugging
      if audio_data.length < 100
        Rails.logger.info "Received small audio chunk (#{audio_data.length} bytes) - may be start of audio stream"
      end

      # Validate audio_data is not nil
      unless audio_data
        Rails.logger.error "Received nil audio_data"
        return
      end

      # Convert binary audio data to base64 for transmission (no newlines, no padding issues)
      base64_audio = Base64.strict_encode64(audio_data)

      # If we don't have a response_id yet, buffer the chunk until we get response.created
      if response_id.nil?
        Rails.logger.info "Received binary audio chunk before response.created, buffering (#{audio_data.length} bytes)"
        @pending_audio_chunks ||= []
        @pending_audio_chunks << base64_audio

        # CRITICAL: Do NOT flush audio chunks without a response_id
        # If response.created doesn't arrive, drop the orphaned chunks instead of associating them with nil
        # This prevents audio from being attached to the wrong response
        unless @pending_chunks_timeout_set
          @pending_chunks_timeout_set = true
          Thread.new do
            sleep(2.0) # Wait 2 seconds for response.created
            if @current_response_id.nil? && @pending_audio_chunks&.length > 0
              dropped_count = @pending_audio_chunks.length
              @pending_audio_chunks.clear
              @pending_chunks_timeout_set = false
              Rails.logger.warn "response.created not received after 2s, DROPPING #{dropped_count} orphaned audio chunks (not flushing with nil response_id)"
            end
          end
        end

        return
      end

      # Update last_activity to prevent cleanup during active response
      begin
        keep_alive
      rescue => e
        Rails.logger.warn "Error updating last_activity in handle_audio_data: #{e.message}"
      end

      # Broadcast the audio data to the frontend with response_id for grouping
      broadcast_audio(base64_audio, response_id)
    rescue => e
      Rails.logger.error "Error handling audio data: #{e.message}"
      Rails.logger.error "Audio data length: #{audio_data&.length}, class: #{audio_data&.class}, response_id: #{response_id}"
      Rails.logger.error e.backtrace.join("\n")
      # Don't re-raise - we don't want to crash the WebSocket handler thread
    end
  end

  def flush_pending_audio_chunks(response_id)
    return if @pending_audio_chunks.nil? || @pending_audio_chunks.empty?

    Rails.logger.info "Flushing #{@pending_audio_chunks.length} pending audio chunks with response_id: #{response_id || 'nil'}"

    chunks_to_flush = @pending_audio_chunks.dup
    @pending_audio_chunks.clear
    @pending_chunks_timeout_set = false

    chunks_to_flush.each do |chunk|
      broadcast_audio(chunk, response_id)
    end
  end

  def handle_session_created(message)
    @session_id = message["session"]["id"]
    broadcast_status("session_created", "Session created: #{@session_id}")
  end

  def handle_item_created(message)
    item = message["item"]

    case item["type"]
    when "message"
      handle_message_created(item)
    when "input_audio_buffer"
      handle_audio_buffer_created(item)
    when "output_audio"
      handle_output_audio_created(item)
    when "function_call_output"
      handle_function_call_output_created(item)
    end
  end

  def handle_function_call_output_created(item)
    call_id = item["call_id"]
    output = item["output"]

    Rails.logger.info "✅ Received conversation.item.created for function_call_output (call_id: #{call_id})"
    Rails.logger.debug "Function output preview: #{output[0..200]}..." if output

    # Clear pending entry - this signals that the item was created
    @pending_function_outputs ||= {}
    if @pending_function_outputs.key?(call_id)
      @pending_function_outputs.delete(call_id)
      Rails.logger.info "Cleared pending function_call_output for call_id #{call_id}"
    else
      Rails.logger.warn "Received conversation.item.created for call_id #{call_id} but no pending entry found"
    end
  end

  def handle_item_updated(message)
    item = message["item"]

    case item["type"]
    when "message"
      handle_message_updated(item)
    when "output_audio"
      handle_output_audio_updated(item)
    end
  end

  def handle_message_created(item)
    if item["role"] == "assistant"
      content = extract_text_content(item["content"])
      if content.present?
        process_assistant_response(content)
      end
    end
  end

  def handle_message_updated(item)
    # Handle message updates if needed
  end

  def handle_audio_buffer_created(item)
    broadcast_status("audio_buffer_created", "Audio buffer ready")
  end

  def handle_output_audio_created(item)
    # Initialize audio buffer for accumulating audio deltas
    # Use class-level storage since instance variables don't persist across threads
    @@audio_buffer ||= {}
    @@audio_buffer[@user.id] = ""
    broadcast_status("output_audio_created", "Output audio stream started")
  end

  def handle_output_audio_updated(item)
    # Check if output audio is complete and has audio data
    if item["status"] == "completed" || item["audio"]
      audio_data = item["audio"]
      if audio_data.present?
        Rails.logger.info "Output audio completed with data (#{audio_data.length} chars)"
        # Validate it's actual audio
        begin
          decoded = Base64.decode64(audio_data)
          if decoded.length >= 100 && !decoded.match?(/[[:print:]]{10,}/)
            broadcast_audio(audio_data)
          end
        rescue => e
          Rails.logger.error "Error processing completed output audio: #{e.message}"
        end
      end
    end
  end

  def handle_speech_started(message)
    broadcast_status("speech_started", "Speech detected")
  end

  def handle_speech_stopped(message)
    broadcast_status("speech_stopped", "Speech ended")
  end

  def handle_audio_committed(message)
    Rails.logger.info "Input audio buffer committed successfully"
    broadcast_status("audio_committed", "Audio processing completed")
  end

  def create_audio_response
    # Only create a response if one isn't already active
    # OpenAI will automatically create a response when audio is committed, but we can explicitly create one
    # However, we should NOT create if one is already in progress

    if @current_response_id.present?
      Rails.logger.debug "Response already active (#{@current_response_id}), skipping explicit response.create"
      return
    end

    # For WebSocket API, audio format/voice are set at session level via session.update
    # The response.create only needs modalities - audio settings come from session config
    response_message = {
      type: "response.create",
      response: {
        modalities: [ "audio", "text" ],  # Both required for WebSocket API
        instructions: nil  # Use session-level instructions
      }
    }

    # In manual commit mode, responses are created after commit in send_audio_to_realtime
    # This method is kept for backwards compatibility but shouldn't be called directly
    Rails.logger.debug "create_audio_response called - responses should be created after commit in send_audio_to_realtime"
    # No-op: responses are created in send_audio_to_realtime after commit
    begin
      send_realtime_message(response_message)
    rescue => e
      # Don't raise if it's a "already has active response" error - that's expected
      if e.message.include?("already has an active response")
        Rails.logger.debug "Response already active (expected), continuing"
      else
        Rails.logger.error "Error creating audio response: #{e.message}"
      end
      # Don't raise - might have already been created, or will be created automatically
    end
  end

  def handle_audio_delta(message)
    # Handle audio delta from OpenAI Realtime API
    # Audio bytes arrive in response.audio.delta events with audio data in message["audio"]
    # NOT in message["delta"] - that was the confusion!
    audio_data = message["audio"] || message["delta"]  # Support both formats for compatibility
    # Extract response_id from the message structure (OpenAI sends it at the top level)
    response_id = message["response_id"] || message.dig("response", "id") || @current_response_id

    # Update current_response_id if we got it from the message
    if response_id && response_id != @current_response_id && message["response_id"]
      @current_response_id = response_id
      Rails.logger.debug "Updated current_response_id from audio delta: #{response_id}"
    end

    if audio_data.present? && audio_data.is_a?(String)
      # Remove any newlines/whitespace from base64 string
      audio_data = audio_data.gsub(/\s/, "")

      if audio_data.length < 10
        Rails.logger.warn "Audio delta too short (#{audio_data.length} chars), skipping"
        return
      end

      # Check if it looks like base64 audio (not text)
      # Valid base64 audio should be longer and not decode to readable text
      begin
        decoded = Base64.decode64(audio_data)

        # Validate it's actually PCM16 audio (must be even number of bytes)
        if decoded.length % 2 != 0
          Rails.logger.warn "Invalid PCM16 audio: odd byte length (#{decoded.length} bytes)"
          return
        end

        # If decoded data is very short, it's probably not audio
        if decoded.length < 100
          Rails.logger.debug "Audio delta very small (#{decoded.length} bytes), but broadcasting anyway (might be final chunk)"
          # Still broadcast it - might be a small final chunk
        end

        # Check if it decodes to readable text (not audio)
        # Only reject if it's clearly text (short and all printable)
        if decoded.length < 200 && decoded.match?(/\A[[:print:][:space:]]*\z/)
          text_preview = decoded[0..100].inspect
          Rails.logger.warn "Received text-like data in audio_delta (#{decoded.length} bytes): #{text_preview}"
          return
        end

        # Update last_activity to prevent cleanup during active response
        begin
          keep_alive
        rescue => e
          Rails.logger.warn "Error updating last_activity in handle_audio_delta: #{e.message}"
        end

        broadcast_audio(audio_data, response_id)
      rescue => e
        Rails.logger.error "Error processing audio delta: #{e.message}"
        Rails.logger.error "Audio preview (first 100 chars): #{audio_data[0..100]}"
        Rails.logger.error e.backtrace.join("\n")
      end
    else
      Rails.logger.warn "Invalid audio delta received: audio=#{audio_data.inspect}, class=#{audio_data.class}"
      Rails.logger.warn "Full message: #{message.inspect[0..500]}"
    end
  end

  def handle_response_created(message)
    response = message["response"]
    response_id = response["id"] if response

    @current_response_id = response_id

    @pending_response_creates ||= {}
    @pending_response_creates.clear if @pending_response_creates.any?

    begin
      keep_alive
    rescue => e
      Rails.logger.warn "Error updating last_activity in handle_response_created: #{e.message}"
    end

    if @pending_audio_chunks&.length > 0
      flush_pending_audio_chunks(response_id)
    end

    broadcast_status("response_created", "Model is generating response...", response_id)
  end

  def handle_audio_done(message)
    # Handle response.audio.done or response.output_audio.done
    Rails.logger.info "=== AUDIO.DONE ==="
    Rails.logger.info "Full message: #{message.to_json}"
    response_id = message["response_id"] || @current_response_id
    Rails.logger.info "Audio output stream completed for response: #{response_id}"
    Rails.logger.info "=== END AUDIO.DONE ==="

    # Mark this response as having audio done
    if response_id.present?
      @response_audio_done[response_id] = true
      Rails.logger.info "Marked response #{response_id} as audio_done"
    end

    # Send a signal to frontend that audio stream is done
    broadcast_status("output_audio_done", "Audio output completed", response_id)

    # Update last_activity when audio completes to keep session alive
    keep_alive

    # Check if we can clear the current response_id (if response.done was already received)
    check_and_clear_response_id(response_id)
  end

  def handle_response_output_item_added(message)
    # This fires when output items are added, including audio streams
    item = message["item"]
    response_id = message["response_id"]

    if item && item["type"] == "output_audio"
      Rails.logger.info "Output audio item added for response #{response_id} - audio will stream via binary chunks"
    end
  end

  def handle_output_audio_done(message)
    # Legacy method name - redirect to handle_audio_done
    handle_audio_done(message)
  end

  def handle_response_done(message)
    response = message["response"]
    response_id = response["id"] if response

    has_audio_output = false

    if response && response["output"]
      output_items = response["output"]

      output_items.each_with_index do |item, index|
        Rails.logger.info "--- Output item #{index + 1} (#{item["type"]}) ---"
        item_json = item.to_json
        if item_json.length > 1000
          Rails.logger.info "Item data (truncated): #{item_json[0..1000]}..."
        else
          Rails.logger.info "Item data: #{item_json}"
        end

        case item["type"]
        when "message"
          if item["content"]
            # Check for audio content parts
            item["content"].each_with_index do |content_part, idx|
              if content_part["type"] == "audio"
                # Broadcast the AI's output transcript (what the AI said as text)
                transcript = content_part["transcript"]
                if transcript.present?
                  Rails.logger.info "Output audio transcription completed: #{transcript}"
                  broadcast_message({
                    type: "output_transcription",
                    transcript: transcript,
                    response_id: response_id,
                    timestamp: Time.current.iso8601
                  })
                end

                if content_part["audio"]
                  audio_data = content_part["audio"]
                  has_audio_output = true
                  broadcast_audio(audio_data, response_id)
                else
                  Rails.logger.warn "Audio content part #{idx} has no 'audio' field, only transcript - text-only response"
                end
              elsif content_part["type"] == "text"
                text_content = content_part["text"]
                if text_content.present?
                  Rails.logger.info "Response message text: #{text_content[0..100]}"
                end
              end
            end
          end
        when "output_audio"
          audio_status = item["status"]
          Rails.logger.info "Response output_audio item found: status=#{audio_status}"
          # CRITICAL: Don't broadcast audio from response.done if we're already streaming via response.audio.delta
          # The streaming chunks are the source of truth, and this might be a duplicate
          if response_id && @broadcasted_audio_chunks&.any? { |key, _| key.start_with?("#{response_id}:") }
            Rails.logger.info "Skipping audio from response.done - already streaming via response.audio.delta (response_id: #{response_id})"
            has_audio_output = true # Still mark as having audio output
          elsif item["audio"]
            audio_data = item["audio"]
            has_audio_output = true
            Rails.logger.info "Response output_audio has audio data (#{audio_data.length} chars base64)"
            Rails.logger.info "Audio data preview (first 100 chars): #{audio_data[0..100]}"
            Rails.logger.info "Broadcasting audio from response.done output_audio item with response_id: #{response_id}"
            broadcast_audio(audio_data, response_id)
          else
            Rails.logger.warn "Output_audio item has no 'audio' field - status: #{audio_status}"
          end
        when "function_call"
          function_name = item["name"]
          call_id = item["call_id"]
          arguments = item["arguments"]

          Rails.logger.info "Function call detected: #{function_name}, call_id: #{call_id}"
          Rails.logger.info "Function arguments: #{arguments}"

          # Execute the function and get the result
          result_text = execute_function_call(function_name, arguments)

          if result_text.present?
            Rails.logger.info "Function result: #{result_text[0..200]}..."

            # CRITICAL: Return the function result to OpenAI so it can use the structured data
            # This allows the AI to see and use the actual database records
            return_function_result(call_id, result_text)
          else
            Rails.logger.warn "Function #{function_name} returned no result"
            return_function_result(call_id, "I completed the #{function_name} action.")
          end
        else
          Rails.logger.info "Response output item type: #{item["type"]}"
        end
      end
    else
      Rails.logger.warn "Response completed but no output items found"
      if response
        Rails.logger.warn "Response keys: #{response.keys.inspect}"
      end
    end
    Rails.logger.info "=== END RESPONSE DONE ==="

    # Broadcast response done with response_id
    broadcast_status("response_done", "Response completed", response_id)

    # If there's no audio output, mark audio as done immediately
    # Otherwise wait for output_audio_done
    if !has_audio_output
      Rails.logger.info "Response #{response_id} has no audio output (text-only), marking audio as done immediately"
      @response_audio_done[response_id] = true
    end

    # Update last_activity when response completes to keep session alive
    keep_alive

    # Check if we can clear the current response_id
    check_and_clear_response_id(response_id)
  end

  def return_function_result(call_id, result_text)
    return unless @is_connected
    return if result_text.blank?

    Rails.logger.info "Returning function result for call_id #{call_id}: #{result_text[0..500]}..."

    begin
      # CRITICAL: Mark this as a function call turn
      # This ensures we only create ONE response per turn
      @current_turn_type = :function_call
      @response_created_for_turn = false

      # CRITICAL FIX: Use conversation.item.create with type: "function_call_output"
      # This is the correct pattern per OpenAI Realtime API cookbook
      # The model will see this as an actual tool output item in its conversation state
      @pending_function_outputs ||= {}
      @pending_function_outputs[call_id] = {
        timestamp: Time.current,
        result_text: result_text
      }

      send_realtime_message({
        type: "conversation.item.create",
        item: {
          type: "function_call_output",
          call_id: call_id,
          output: result_text
        }
      })

      Rails.logger.info "Sent function_call_output via conversation.item.create for call_id #{call_id}, waiting for conversation.item.created..."

      # CRITICAL: Wait for conversation.item.created before creating response
      # This ensures the model has the tool output in its conversation state
      max_wait_time = 5.0
      wait_interval = 0.1
      waited_time = 0.0
      item_created = false

      while !item_created && waited_time < max_wait_time && @is_connected
        sleep(wait_interval)
        waited_time += wait_interval
        item_created = !@pending_function_outputs.key?(call_id)
      end

      if item_created
        Rails.logger.info "✅ Received conversation.item.created for function_call_output (call_id: #{call_id}), creating response..."

        # Now create response after tool output is confirmed in conversation state
        unless @response_created_for_turn
          send_realtime_message({
            type: "response.create",
            response: {
              modalities: [ "audio", "text" ]
            }
          })
          @response_created_for_turn = true
          Rails.logger.info "Created response after function_call_output confirmed (turn type: function_call, call_id: #{call_id})"
        else
          Rails.logger.warn "Skipping response.create - already created for this turn (call_id: #{call_id})"
        end
      else
        Rails.logger.warn "⚠️ Did not receive conversation.item.created for call_id #{call_id} after #{waited_time}s, creating response anyway..."
        # Still create response even if we didn't get confirmation (might be a timing issue)
        unless @response_created_for_turn
          send_realtime_message({
            type: "response.create",
            response: {
              modalities: [ "audio", "text" ]
            }
          })
          @response_created_for_turn = true
        end
        # Clean up pending entry
        @pending_function_outputs.delete(call_id)
      end
    rescue => e
      Rails.logger.error "Error returning function result: #{e.message}"
      Rails.logger.error e.backtrace.join("\n") if e.backtrace
      broadcast_error("Error returning function result: #{e.message}")
      # Clean up on error
      @pending_function_outputs&.delete(call_id)
    end
  end

  def speak_result(text)
    # CRITICAL: This method creates overlapping speech with model-generated responses
    # Disabled to prevent conflicts - function results should be spoken by the model, not manually
    # The model will speak function results after return_function_result creates a response
    Rails.logger.warn "speak_result called but disabled to prevent overlapping speech. Function results should be spoken by the model via return_function_result."
    nil

    # OLD CODE (disabled):
    # return unless @is_connected
    # return if text.blank?
    # ... rest of method disabled
  end

  VOICE_TRANSACTION_SCOPED_TOOLS = %w[get_transaction_details draft_escrow_email send_escrow_draft_email draft_congrats_next_steps_email].freeze

  def execute_function_call(function_name, arguments_json)
    begin
      arguments = JSON.parse(arguments_json) rescue {}
    rescue => e
      Rails.logger.error "Error parsing function arguments: #{e.message}"
      arguments = {}
    end
    arguments = arguments.with_indifferent_access
    if @context_transaction_id.present? && VOICE_TRANSACTION_SCOPED_TOOLS.include?(function_name)
      arguments["transaction_id"] ||= @context_transaction_id.to_s
    end

    case function_name
    when "get_urgent_tasks"
      get_urgent_tasks_result
    when "get_my_transactions"
      get_my_transactions_result
    when "get_transaction_details"
      get_transaction_details_result(arguments)
    when "get_task_details"
      get_task_details_result(arguments)
    when "complete_task"
      complete_task_result(arguments)
    when "add_contact"
      add_contact_result(arguments)
    when "search_contacts"
      search_contacts_result(arguments)
    when "get_closing_contacts"
      get_closing_contacts_result(arguments)
    when "compose_message"
      compose_message_result(arguments)
    when "send_message"
      send_message_result(arguments)
    when "draft_escrow_email"
      draft_escrow_email_result(arguments)
    when "send_escrow_draft_email"
      send_escrow_draft_email_result(arguments)
    when "draft_congrats_next_steps_email"
      draft_congrats_next_steps_email_result(arguments)
    else
      Rails.logger.warn "Unknown function: #{function_name}"
      "I completed the #{function_name} action."
    end
  rescue => e
    Rails.logger.error "Error executing function #{function_name}: #{e.message}"
    Rails.logger.error e.backtrace.join("\n") if e.backtrace
    "Sorry, I encountered an error while executing #{function_name}. #{e.message}"
  end

  def get_urgent_tasks_result
    # Build query to include both user's own transactions and team transactions
    # CRITICAL: Only returns tasks from non-deleted, active transactions that belong to the user
    # Get team IDs where user is a manager or owner (they can see team transactions)
    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

    # Get user IDs of team members in teams where user is manager/owner
    # (managers/owners can see transactions owned by users in their teams)
    team_member_user_ids = []
    if team_ids.any?
      @user.team_users.where(role: [ :manager, :owner ]).each do |team_user|
        team_member_user_ids.concat(team_user.team.users.pluck(:id))
      end
      team_member_user_ids.uniq!
    end

    # Build the base query with common conditions
    # CRITICAL: Using TransactionTask model directly, joined with Transaction model via parent_transaction
    # Only include tasks from non-deleted, active transactions that belong to the user
    # EXCLUDE transactions with pending user uploads (file uploads still being processed)
    # CRITICAL: Only consider UserUploads that:
    # 1. Have a related_transaction_id (not nil)
    # 2. The related transaction exists in the database
    # 3. The related transaction belongs to this user OR their teams (user_id = @user.id OR team_id in user's teams)
    # 4. The related transaction is active and not deleted
    # 5. The related transaction has deleted_at IS NULL
    # This ensures we only exclude transactions that actually have pending uploads from real, created transactions
    # (not seeded data or orphaned uploads)
    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)
    pending_upload_transaction_ids = UserUpload.joins(:related_transaction)
                                                .where(
                                                  "(extraction_status IN (?) OR ai_processing_status IN (?))",
                                                  [ UserUpload.extraction_statuses[:pending], UserUpload.extraction_statuses[:extracting] ],
                                                  [ UserUpload.ai_processing_statuses[:not_processed], UserUpload.ai_processing_statuses[:processing] ]
                                                )
                                                .where.not(related_transaction_id: nil)
                                                .where(transactions: { is_active: true, deleted: false })
                                                .where("transactions.deleted_at IS NULL")
                                                .where("transactions.user_id = ? OR transactions.team_id IN (?)", @user.id, team_ids.any? ? team_ids : [ "00000000-0000-0000-0000-000000000000" ])
                                                .pluck(:related_transaction_id)
                                                .uniq

    # Query TransactionTask records directly, joining with Transaction via parent_transaction relationship
    # CRITICAL: The association is :parent_transaction (singular), but the table name is "transactions" (plural)
    base_query = TransactionTask.joins(:parent_transaction)
                                 .where(status: [ "PAST_DUE", "COMING_UP" ])
                                 .where(completed: false)
                                 .where(transactions: {
                                   is_active: true,
                                   deleted: false
                                 })

    # Exclude transactions with pending uploads if any exist
    base_query = base_query.where.not(transactions: { id: pending_upload_transaction_ids }) if pending_upload_transaction_ids.any?

    # Add conditions for user's own transactions and team transactions
    # Based on Ability model:
    # 1. Users can see their own transactions (user_id = @user.id)
    # 2. Managers/owners can see transactions with team_id in their teams
    # 3. Managers/owners can see transactions owned by users in their teams (backward compatibility)
    if team_ids.any? || team_member_user_ids.any?
      # Build OR conditions properly
      conditions = []
      params = []

      # Always include user's own transactions
      conditions << "transactions.user_id = ?"
      params << @user.id

      # Add team transactions (transactions with team_id set)
      if team_ids.any?
        conditions << "transactions.team_id IN (?)"
        params << team_ids
      end

      # Add transactions owned by team members (for managers/owners)
      # Note: This includes the user's own transactions again, but that's fine (OR condition)
      if team_member_user_ids.any?
        conditions << "transactions.user_id IN (?)"
        params << team_member_user_ids
      end

      # Combine all conditions with OR
      sql_condition = conditions.join(" OR ")
      urgent_tasks = base_query.where(sql_condition, *params).order(due_date: :asc).limit(10)
    else
      # No team access, just user's own transactions
      urgent_tasks = base_query.where(
        transactions: {
          user_id: @user.id
        }
      ).order(due_date: :asc).limit(10)
    end

    if urgent_tasks.any?
      task_count = urgent_tasks.count
      past_due_count = urgent_tasks.where(status: "PAST_DUE").count
      coming_up_count = urgent_tasks.where(status: "COMING_UP").count

      # Build detailed task information with full transaction data
      # CRITICAL: Accessing Transaction via TransactionTask.parent_transaction association only
      # CRITICAL: Only include tasks where the transaction actually exists and is active
      task_details = urgent_tasks.filter_map do |task|
        # Get the parent Transaction record via the parent_transaction association
        transaction = task.parent_transaction

        # CRITICAL: Skip if transaction doesn't exist or is not active/deleted
        next nil unless transaction.present?
        next nil unless transaction.is_active?
        next nil if transaction.deleted?

        status_text = task.status == "PAST_DUE" ? "past due" : "coming up"
        due_date_text = task.due_date.present? ? task.due_date.strftime("%B %d, %Y") : "no due date"
        days = task.due_date.present? ? (Date.current - task.due_date.to_date).to_i.abs : 0
        days_text = if days == 0
          "today"
        else
          "#{days} day#{'s' if days != 1} #{task.status == 'PAST_DUE' ? 'ago' : 'from now'}"
        end

        task_name = task.name.presence || "Unnamed task"
        transaction_address = transaction.address.presence || "unknown address"

        # Include complete task and transaction data for AI to use
        # CRITICAL: Transaction is verified to exist and be active
        {
          # Task data
          task_id: task.id.to_s,
          task_name: task_name,
          task_description: task.description,
          task_type: task.transaction_task_type,
          due_date: task.due_date&.iso8601,
          due_date_formatted: due_date_text,
          status: task.status,
          completed: task.completed,
          days_text: days_text,
          # Full transaction data (transaction name is the address)
          # CRITICAL: This transaction exists in the database and is active
          transaction: {
            transaction_id: transaction.id.to_s,
            transaction_name: transaction_address, # The address IS the transaction name/identifier
            address: transaction_address,
            amount: transaction.amount,
            date: transaction.date&.iso8601,
            date_formatted: transaction.date&.strftime("%B %d, %Y"),
            category: transaction.transaction_category,
            description: transaction.description,
            status: transaction.status,
            psa_type: transaction.psa_type,
            listing_type: transaction.listing_type,
            is_active: transaction.is_active,
            deleted: transaction.deleted
          },
          summary: "#{task_name} for #{transaction_address} is #{status_text}, due #{due_date_text}#{days > 0 ? " (#{days_text})" : ""}"
        }
      end

      # Create a detailed summary text
      # CRITICAL: The first task in task_details is the MOST URGENT (ordered by due_date ascending)
      most_urgent_task = task_details.first
      task_summaries = task_details.first(5).map { |t| t[:summary] }

      # Build result text that explicitly identifies the most urgent task
      # CRITICAL: Keep the summary concise so OpenAI can generate audio response
      # The detailed data is in the structured JSON below, this is just for the AI to speak
      if most_urgent_task
        most_urgent_summary = "The most urgent task is #{most_urgent_task[:task_name]} for the transaction at #{most_urgent_task[:transaction][:address]}, which is #{most_urgent_task[:status] == 'PAST_DUE' ? 'past due' : 'coming up'} and was due #{most_urgent_task[:due_date_formatted]} (#{most_urgent_task[:days_text]})."
        result_text = if past_due_count > 0 && coming_up_count > 0
          "#{most_urgent_summary} You have #{task_count} total urgent tasks: #{past_due_count} past due and #{coming_up_count} coming up. The other tasks are: #{task_summaries[1..4].join('. ')}."
        elsif past_due_count > 0
          "#{most_urgent_summary} You have #{past_due_count} total past due task#{past_due_count > 1 ? 's' : ''}. The other past due tasks are: #{task_summaries[1..4].join('. ')}."
        else
          "#{most_urgent_summary} You have #{coming_up_count} total task#{coming_up_count > 1 ? 's' : ''} coming up soon. The other tasks are: #{task_summaries[1..4].join('. ')}."
        end
      else
        # Fallback if no tasks (shouldn't happen, but safety check)
        result_text = if past_due_count > 0 && coming_up_count > 0
          "You have #{task_count} urgent tasks. #{past_due_count} #{past_due_count > 1 ? 'are' : 'is'} past due and #{coming_up_count} #{coming_up_count > 1 ? 'are' : 'is'} coming up. Here are the details: #{task_summaries.first(5).join('. ')}."
        elsif past_due_count > 0
          "You have #{past_due_count} past due task#{past_due_count > 1 ? 's' : ''}. #{task_summaries.first(5).join('. ')}."
        else
          "You have #{coming_up_count} task#{coming_up_count > 1 ? 's' : ''} coming up soon. #{task_summaries.first(5).join('. ')}."
        end
      end

      # Return structured data that the AI can use
      # Format: Return both human-readable text AND structured JSON data with complete transaction and task records
      unique_transactions = task_details.map { |t| t[:transaction] }.uniq { |tx| tx[:transaction_id] }
      structured_data = {
        task_count: task_count,
        past_due_count: past_due_count,
        coming_up_count: coming_up_count,
        tasks: task_details,
        # Include all unique transactions referenced by these tasks
        transactions: unique_transactions
      }

      # LOG: Transaction addresses from tasks being sent to AI
      Rails.logger.info "=== AI TRANSACTION DATA (get_urgent_tasks) ==="
      Rails.logger.info "User: #{@user.email} (#{@user.id})"
      Rails.logger.info "Task Count: #{task_count} (Past Due: #{past_due_count}, Coming Up: #{coming_up_count})"
      Rails.logger.info "Unique Transaction Count: #{unique_transactions.length}"
      Rails.logger.info "Transaction IDs: #{unique_transactions.map { |t| t[:transaction_id] }.join(', ')}"
      Rails.logger.info "Transaction Addresses: #{unique_transactions.map { |t| t[:address] }.join(' | ')}"
      Rails.logger.info "Full Transaction Data (JSON):"
      Rails.logger.info unique_transactions.to_json
      Rails.logger.info "=== END AI TRANSACTION DATA ==="

      # Build explicit address list for AI to reference - FORMAT FOR MAXIMUM VISIBILITY
      address_list = unique_transactions.map.with_index(1) do |t, idx|
        "  #{idx}. #{t[:address]}"
      end.join("\n")

      # Build simple array format for easier parsing
      address_array = unique_transactions.map { |t| t[:address] }.join(", ")

      # Include structured data in the response so AI has access to actual records
      # CRITICAL: Put the address list FIRST, before any other text, and repeat it multiple times
      result_with_data = <<~RESULT
        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║  ⚠️⚠️⚠️  MOST URGENT TASK - READ THIS FIRST  ⚠️⚠️⚠️                          ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        THE MOST URGENT TASK (earliest due date) IS:
        - Task Name: #{most_urgent_task[:task_name]}
        - Task ID: #{most_urgent_task[:task_id]}
        - Transaction: #{most_urgent_task[:transaction][:address]}
        - Due Date: #{most_urgent_task[:due_date_formatted]} (#{most_urgent_task[:days_text]})
        - Status: #{most_urgent_task[:status]}

        When users ask "what is the most urgent task" or "what's the most urgent task for [transaction]",#{' '}
        THIS IS THE TASK YOU MUST IDENTIFY AND MENTION FIRST.

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║  ⚠️⚠️⚠️  MANDATORY: COPY THESE ADDRESSES WORD-FOR-WORD  ⚠️⚠️⚠️                ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        THE TASKS REFERENCE EXACTLY #{unique_transactions.length} UNIQUE TRANSACTION(S). COPY THESE ADDRESSES EXACTLY AS SHOWN:

        #{address_list}

        ADDRESSES AS SIMPLE ARRAY: [#{address_array}]

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║  ⚠️⚠️⚠️  MANDATORY PRE-RESPONSE VALIDATION STEP  ⚠️⚠️⚠️                      ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        BEFORE YOU GENERATE YOUR SPOKEN RESPONSE, YOU MUST:

        1. List every address you plan to mention in your response
        2. For each address, verify it appears EXACTLY in the numbered list above
        3. If ANY address you plan to mention is NOT in the numbered list above, REMOVE IT from your response
        4. If you cannot find an address in the numbered list, DO NOT mention it - say "I don't have information about that transaction" instead

        EXAMPLE VALIDATION:
        - If you want to say "123 Main St" → Check: Is "123 Main St" in the numbered list? If YES, you can say it. If NO, DO NOT say it.
        - If you want to say "456 Oak Street" → Check: Is "456 Oak Street" in the numbered list? If NO (even if "456 Oak Ave" is in the list), DO NOT say "456 Oak Street" - it does not exist.

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║  ⚠️  DO NOT SAY THESE ADDRESSES - THEY DO NOT EXIST  ⚠️                     ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        DO NOT SAY: "EXAMPLE_ADDRESS_1" - THIS IS NOT A REAL ADDRESS
        DO NOT SAY: "123 EXAMPLE ST" - THIS IS NOT A REAL ADDRESS
        DO NOT SAY: "ZZZ_NOT_A_REAL_ADDRESS" - THIS IS NOT A REAL ADDRESS
        DO NOT SAY ANY ADDRESS THAT IS NOT IN THE LIST ABOVE

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║  ⚠️  COPY-PASTE RULE - YOU MUST FOLLOW THIS  ⚠️                              ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        WHEN YOU MENTION AN ADDRESS IN YOUR SPOKEN RESPONSE:
        - You MUST copy it EXACTLY as it appears in the numbered list above
        - Do NOT change "Avenue" to "Ave" or vice versa
        - Do NOT change "Street" to "St" or vice versa
        - Do NOT change "Drive" to "Dr" or vice versa
        - Do NOT add or remove any words
        - Do NOT paraphrase or reword the address
        - COPY IT WORD-FOR-WORD FROM THE NUMBERED LIST ABOVE

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║  ⚠️  VALIDATION RULE - YOU MUST FOLLOW THIS  ⚠️                            ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        BEFORE YOU SPEAK ANY ADDRESS:
        1. Look at the numbered list above
        2. Find the exact address in that list
        3. If the address is NOT in the list, DO NOT SAY IT
        4. If the address is NOT in the list, say "I don't have information about that transaction"
        5. ONLY say addresses that appear in the numbered list above
        6. COPY THE ADDRESS WORD-FOR-WORD - DO NOT PARAPHRASE OR REWORD IT

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║         ⚠️  EXACT TRANSACTION ADDRESSES - REPEATED FOR CLARITY  ⚠️          ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        The tasks reference #{unique_transactions.length} unique transaction(s). Here are the EXACT addresses you MUST use:

        #{address_list}

        ADDRESSES AS SIMPLE ARRAY: [#{address_array}]

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║                    ⚠️  CRITICAL RULE - READ THIS NOW  ⚠️                    ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        YOU MUST ONLY SAY ADDRESSES FROM THE NUMBERED LIST ABOVE.

        - If you are about to say an address, STOP and check the numbered list above
        - If the address is NOT in the numbered list, DO NOT SAY IT
        - If the address is NOT in the numbered list, say "I don't have information about that transaction"
        - Example: If the list shows "1. 123 Main St" and "2. 456 Oak Ave", you CANNOT say "789 Pine St" - that address does not exist
        - NEVER invent, make up, or hallucinate addresses - only use addresses from the numbered list above

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║                    📊 COMPLETE DATABASE RECORDS  📊                         ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        The following JSON contains ALL the REAL transaction and task data from the database. Each task includes its full transaction data.
        CRITICAL: ALL transactions in this data exist in the database and are active.
        IMPORTANT: The transaction "name" is the address field. When users ask about a transaction, they're referring to it by its address.

        #{structured_data.to_json}

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║                    📝 SUMMARY FOR USER RESPONSE  📝                         ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        #{result_text}

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║                    ⚠️  CRITICAL: YOU MUST SPEAK THIS RESPONSE  ⚠️           ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        YOU MUST GENERATE AN AUDIO RESPONSE. The user asked a question and expects to hear
        your answer spoken aloud. Use the summary above to speak naturally about the most
        urgent task and other tasks. Always respond with voice audio output - do not return
        text-only responses. Speak clearly and conversationally.

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║  ⚠️  FINAL REMINDER: ADDRESSES YOU CAN SAY (REPEATED)  ⚠️                    ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        #{address_list}

        ADDRESSES AS SIMPLE ARRAY: [#{address_array}]

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║                    ⚠️  FINAL VALIDATION INSTRUCTIONS  ⚠️                     ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        BEFORE YOU SPEAK YOUR RESPONSE TO THE USER:
        1. Review the numbered address list at the top of this message
        2. List every address you plan to mention in your response
        3. For each address, verify it appears EXACTLY in the numbered list above
        4. If any address you want to mention is NOT in the numbered list, DO NOT mention it
        5. Only speak addresses that appear in the numbered list above
        6. COPY EACH ADDRESS WORD-FOR-WORD FROM THE NUMBERED LIST - DO NOT PARAPHRASE

        CRITICAL REMINDERS:
        - When listing transactions, ALWAYS check the numbered address list first - only mention addresses from that list
        - You MUST ONLY mention transactions that appear in the "transactions" array or in the "transaction" object within tasks above
        - NEVER mention a transaction address that is NOT in the JSON data above
        - COPY THE ADDRESSES EXACTLY AS SHOWN - DO NOT CHANGE "Ave" TO "Avenue" OR VICE VERSA
        - When users ask "tell me about the transaction at [address]", ONLY respond if that address appears in the numbered list above
        - If a transaction address is NOT in the numbered list, say "I don't have information about that transaction" - DO NOT make up addresses
        - When users ask about tasks, use the task data AND the related transaction data from the "transaction" object in each task
        - BEFORE speaking any address, verify it appears in the numbered list at the top - if it doesn't, DO NOT say it
        - Use ONLY the exact values from the JSON - transaction addresses, task names, amounts, dates, etc.
        - If you cannot find a transaction in the JSON, say you don't have that information - NEVER invent or make up transaction addresses
        - COPY ADDRESSES WORD-FOR-WORD - DO NOT PARAPHRASE, REWORD, OR MODIFY THEM IN ANY WAY
      RESULT

      # Also broadcast to frontend for display
      broadcast_message({
        type: "system_response",
        content: result_text,
        data: {
          tasks: task_details.map { |t| {
            id: t[:task_id],
            name: t[:task_name],
            description: t[:task_description],
            due_date: t[:due_date],
            status: t[:status],
            completed: t[:completed],
            transaction: t[:transaction] # Include full transaction object
          } }
        },
        timestamp: Time.current.iso8601
      })

      result_with_data
    else
      result_text = "You have no urgent tasks at the moment. Great job staying on top of things!"

      broadcast_message({
        type: "system_response",
        content: result_text,
        data: { tasks: [] },
        timestamp: Time.current.iso8601
      })

      result_text
    end
  rescue => e
    Rails.logger.error "Error fetching urgent tasks: #{e.message}"
    Rails.logger.error e.backtrace.join("\n") if e.backtrace
    "Sorry, I couldn't fetch your urgent tasks. Please try again."
  end

  def get_my_transactions_result
    # CRITICAL: Only returns active, non-deleted transactions that belong to the user
    # IMPORTANT: This function returns ONLY the user's own transactions, NOT team transactions
    # Users asking "what transactions do I have" want to see their own transactions only

    # EXCLUDE transactions with pending user uploads (file uploads still being processed)
    # CRITICAL: Only consider UserUploads that:
    # 1. Have a related_transaction_id (not nil)
    # 2. The related transaction exists in the database
    # 3. The related transaction belongs to this user (user_id = @user.id)
    # 4. The related transaction is active and not deleted
    # 5. The related transaction has deleted_at IS NULL
    # This ensures we only exclude transactions that actually have pending uploads from real, created transactions
    # (not seeded data or orphaned uploads)
    pending_upload_transaction_ids = UserUpload.joins(:related_transaction)
                                                .where(
                                                  "(extraction_status IN (?) OR ai_processing_status IN (?))",
                                                  [ UserUpload.extraction_statuses[:pending], UserUpload.extraction_statuses[:extracting] ],
                                                  [ UserUpload.ai_processing_statuses[:not_processed], UserUpload.ai_processing_statuses[:processing] ]
                                                )
                                                .where.not(related_transaction_id: nil)
                                                .where(transactions: {
                                                  user_id: @user.id,
                                                  is_active: true,
                                                  deleted: false
                                                })
                                                .where("transactions.deleted_at IS NULL")
                                                .pluck(:related_transaction_id)
                                                .uniq

    # CRITICAL: Using Transaction model directly - only accessing Transaction records from the transactions table
    # ONLY include the user's own transactions (user_id = @user.id)
    # Must be active, not deleted, and deleted_at must be NULL
    query = Transaction.where(
      user_id: @user.id,
      is_active: true,
      deleted: false
    )
    .where("deleted_at IS NULL")
    query = query.where.not(id: pending_upload_transaction_ids) if pending_upload_transaction_ids.any?
    transactions = query.order(date: :desc, created_at: :desc)

    # Filter transactions to ensure only non-deleted, active, user-owned transactions
    # CRITICAL: Double-check each transaction before including it
    valid_transactions = transactions.select do |transaction|
      transaction.user_id == @user.id &&
      transaction.is_active? &&
      !transaction.deleted? &&
      transaction.deleted_at.nil?
    end

    if valid_transactions.any?
      transaction_count = valid_transactions.length

      # Build detailed transaction information
      # CRITICAL: Only include transactions that are verified as non-deleted and belong to the user
      transaction_details = valid_transactions.map do |transaction|
        {
          transaction_id: transaction.id.to_s,
          transaction_name: transaction.address, # The address IS the transaction name/identifier
          address: transaction.address || "No address",
          amount: transaction.amount,
          date: transaction.date&.iso8601,
          date_formatted: transaction.date&.strftime("%B %d, %Y"),
          category: transaction.transaction_category,
          description: transaction.description || "No description",
          status: transaction.status,
          psa_type: transaction.psa_type,
          listing_type: transaction.listing_type,
          is_active: transaction.is_active,
          deleted: transaction.deleted,
          deleted_at: transaction.deleted_at&.iso8601
        }
      end

      # LOG: Transaction data being sent to AI
      Rails.logger.info "=== AI TRANSACTION DATA (get_my_transactions) ==="
      Rails.logger.info "User: #{@user.email} (#{@user.id})"
      Rails.logger.info "Transaction Count: #{transaction_count}"
      Rails.logger.info "Transaction IDs: #{transaction_details.map { |t| t[:transaction_id] }.join(', ')}"
      Rails.logger.info "Transaction Addresses: #{transaction_details.map { |t| t[:address] }.join(' | ')}"
      Rails.logger.info "Full Transaction Data (JSON):"
      Rails.logger.info transaction_details.to_json
      Rails.logger.info "=== END AI TRANSACTION DATA ==="

      # Return structured data that the AI can use
      structured_data = {
        transaction_count: transaction_count,
        transactions: transaction_details
      }

      # Build explicit address list for AI to reference - FORMAT FOR MAXIMUM VISIBILITY
      address_list = transaction_details.map.with_index(1) do |t, idx|
        "  #{idx}. #{t[:address]}"
      end.join("\n")

      # Build simple array format for easier parsing
      address_array = transaction_details.map { |t| t[:address] }.join(", ")

      # Create summary text (but put it AFTER the address list)
      transaction_summaries = transaction_details.first(10).map do |t|
        "#{t[:address]} - #{t[:category]} - $#{sprintf('%.2f', t[:amount] || 0)}"
      end

      result_text = if transaction_count == 1
        "You have 1 active transaction: #{transaction_summaries.first}."
      elsif transaction_count <= 10
        "You have #{transaction_count} active transactions: #{transaction_summaries.join(', ')}."
      else
        "You have #{transaction_count} active transactions. Here are the first 10: #{transaction_summaries.join(', ')}."
      end

      # Include structured data in the response so AI has access to actual records
      # CRITICAL: Put the address list FIRST, before any other text, and repeat it multiple times
      result_with_data = <<~RESULT
        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║  ⚠️⚠️⚠️  MANDATORY: COPY THESE ADDRESSES WORD-FOR-WORD  ⚠️⚠️⚠️                ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        YOU HAVE EXACTLY #{transaction_count} TRANSACTION(S). COPY THESE ADDRESSES EXACTLY AS SHOWN:

        #{address_list}

        ADDRESSES AS SIMPLE ARRAY: [#{address_array}]

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║  ⚠️⚠️⚠️  MANDATORY PRE-RESPONSE VALIDATION STEP  ⚠️⚠️⚠️                      ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        BEFORE YOU GENERATE YOUR SPOKEN RESPONSE, YOU MUST:

        1. List every address you plan to mention in your response
        2. For each address, verify it appears EXACTLY in the numbered list above
        3. If ANY address you plan to mention is NOT in the numbered list above, REMOVE IT from your response
        4. If you cannot find an address in the numbered list, DO NOT mention it - say "I don't have information about that transaction" instead

        EXAMPLE VALIDATION:
        - If you want to say "123 Main St" → Check: Is "123 Main St" in the numbered list? If YES, you can say it. If NO, DO NOT say it.
        - If you want to say "456 Oak Street" → Check: Is "456 Oak Street" in the numbered list? If NO (even if "456 Oak Ave" is in the list), DO NOT say "456 Oak Street" - it does not exist.

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║  ⚠️  DO NOT SAY THESE ADDRESSES - THEY DO NOT EXIST  ⚠️                     ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        DO NOT SAY: "EXAMPLE_ADDRESS_1" - THIS IS NOT A REAL ADDRESS
        DO NOT SAY: "123 EXAMPLE ST" - THIS IS NOT A REAL ADDRESS
        DO NOT SAY: "ZZZ_NOT_A_REAL_ADDRESS" - THIS IS NOT A REAL ADDRESS
        DO NOT SAY ANY ADDRESS THAT IS NOT IN THE LIST ABOVE

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║  ⚠️  COPY-PASTE RULE - YOU MUST FOLLOW THIS  ⚠️                              ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        WHEN YOU MENTION AN ADDRESS IN YOUR SPOKEN RESPONSE:
        - You MUST copy it EXACTLY as it appears in the numbered list above
        - Do NOT change "Avenue" to "Ave" or vice versa
        - Do NOT change "Street" to "St" or vice versa
        - Do NOT change "Drive" to "Dr" or vice versa
        - Do NOT add or remove any words
        - Do NOT paraphrase or reword the address
        - COPY IT WORD-FOR-WORD FROM THE NUMBERED LIST ABOVE

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║  ⚠️  VALIDATION RULE - YOU MUST FOLLOW THIS  ⚠️                            ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        BEFORE YOU SPEAK ANY ADDRESS:
        1. Look at the numbered list above
        2. Find the exact address in that list
        3. If the address is NOT in the list, DO NOT SAY IT
        4. If the address is NOT in the list, say "I don't have information about that transaction"
        5. ONLY say addresses that appear in the numbered list above
        6. COPY THE ADDRESS WORD-FOR-WORD - DO NOT PARAPHRASE OR REWORD IT

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║         ⚠️  EXACT TRANSACTION ADDRESSES - REPEATED FOR CLARITY  ⚠️          ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        The user has #{transaction_count} active transaction(s). Here are the EXACT addresses you MUST use:

        #{address_list}

        ADDRESSES AS SIMPLE ARRAY: [#{address_array}]

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║                    ⚠️  CRITICAL RULE - READ THIS NOW  ⚠️                    ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        YOU MUST ONLY SAY ADDRESSES FROM THE NUMBERED LIST ABOVE.

        - If you are about to say an address, STOP and check the numbered list above
        - If the address is NOT in the numbered list, DO NOT SAY IT
        - If the address is NOT in the numbered list, say "I don't have information about that transaction"
        - Example: If the list shows "1. 123 Main St" and "2. 456 Oak Ave", you CANNOT say "789 Pine St" - that address does not exist
        - NEVER invent, make up, or hallucinate addresses - only use addresses from the numbered list above

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║                    📊 COMPLETE DATABASE RECORDS  📊                         ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        The following JSON contains ALL the REAL transaction data from the database.
        CRITICAL: ALL transactions in this data exist in the database and are active.
        IMPORTANT: The transaction "name" is the address field. When users ask about a transaction, they're referring to it by its address.

        #{structured_data.to_json}

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║                    📝 SUMMARY FOR USER RESPONSE  📝                         ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        #{result_text}

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║  ⚠️  FINAL REMINDER: ADDRESSES YOU CAN SAY (REPEATED)  ⚠️                    ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        #{address_list}

        ADDRESSES AS SIMPLE ARRAY: [#{address_array}]

        ╔══════════════════════════════════════════════════════════════════════════════╗
        ║                    ⚠️  FINAL VALIDATION INSTRUCTIONS  ⚠️                     ║
        ╚══════════════════════════════════════════════════════════════════════════════╝

        BEFORE YOU SPEAK YOUR RESPONSE TO THE USER:
        1. Review the numbered address list at the top of this message
        2. List every address you plan to mention in your response
        3. For each address, verify it appears EXACTLY in the numbered list above
        4. If any address you want to mention is NOT in the numbered list, DO NOT mention it
        5. Only speak addresses that appear in the numbered list above
        6. COPY EACH ADDRESS WORD-FOR-WORD FROM THE NUMBERED LIST - DO NOT PARAPHRASE

        CRITICAL REMINDERS:
        - You MUST ONLY mention transactions that appear in the "transactions" array in the JSON above
        - NEVER mention a transaction address that is NOT in the JSON data above
        - When listing transactions, use ONLY the addresses from the numbered list at the top
        - COPY THE ADDRESSES EXACTLY AS SHOWN - DO NOT CHANGE "Ave" TO "Avenue" OR VICE VERSA
        - When users ask "tell me about the transaction at [address]", ONLY respond if that address appears in the numbered list above
        - If a transaction address is NOT in the numbered list, say "I don't have information about that transaction" - DO NOT make up addresses
        - Use ONLY the exact values from the JSON - transaction addresses, amounts, dates, categories, etc.
        - Never make up or invent transaction information - if it's not in the JSON, say you don't have that information
        - BEFORE speaking any address in your response, verify it appears in the numbered list at the top - if it doesn't, DO NOT say it
        - COPY ADDRESSES WORD-FOR-WORD - DO NOT PARAPHRASE, REWORD, OR MODIFY THEM IN ANY WAY
      RESULT

      # Broadcast to frontend for display
      broadcast_message({
        type: "system_response",
        content: result_text,
        data: {
          transactions: transaction_details
        },
        timestamp: Time.current.iso8601
      })

      result_with_data
    else
      result_text = "You have no active transactions at the moment."

      # Include structured data in the response so AI has access to actual records
      result_with_data = <<~RESULT
        #{result_text}

        === COMPLETE DATABASE RECORDS - USE THIS RAW DATA ONLY ===
        {"transactions": []}
        === END DATABASE RECORDS ===
        CRITICAL: You have no transactions. Do not mention any transaction addresses - there are none.
      RESULT

      broadcast_message({
        type: "system_response",
        content: result_text,
        data: { transactions: [] },
        timestamp: Time.current.iso8601
      })

      result_with_data
    end
  rescue => e
    Rails.logger.error "Error fetching transactions: #{e.message}"
    Rails.logger.error e.backtrace.join("\n") if e.backtrace
    "Sorry, I couldn't fetch your transactions. Please try again."
  end

  UUID_REGEX = /\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z/.freeze
  UUID_EXTRACT_REGEX = /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/.freeze

  def get_transaction_details_result(arguments)
    raw_transaction_id = arguments["transaction_id"] || arguments[:transaction_id]
    raw_address = arguments["address"] || arguments[:address]

    transaction_id = normalize_transaction_id_voice(raw_transaction_id)
    address = raw_address.presence && raw_address.is_a?(String) ? raw_address.strip : raw_address

    if transaction_id.blank? && address.present? && (extracted = extract_uuid_voice(address))
      transaction_id = extracted
      address = nil
    end

    if transaction_id.blank? && address.blank?
      return "I need either a transaction ID or an address to get transaction details. Please provide the transaction ID or the transaction address."
    end

    # CRITICAL: Only returns transaction details for non-deleted, active transactions that belong to the user
    # Get team IDs where user is a manager or owner
    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

    # Get user IDs of team members in teams where user is manager/owner
    team_member_user_ids = []
    if team_ids.any?
      @user.team_users.where(role: [ :manager, :owner ]).each do |team_user|
        team_member_user_ids.concat(team_user.team.users.pluck(:id))
      end
      team_member_user_ids.uniq!
    end

    pending_upload_transaction_ids = UserUpload.joins(:related_transaction)
                                                .where(
                                                  "(extraction_status IN (?) OR ai_processing_status IN (?))",
                                                  [ UserUpload.extraction_statuses[:pending], UserUpload.extraction_statuses[:extracting] ],
                                                  [ UserUpload.ai_processing_statuses[:not_processed], UserUpload.ai_processing_statuses[:processing] ]
                                                )
                                                .where.not(related_transaction_id: nil)
                                                .where(transactions: { is_active: true, deleted: false })
                                                .where("transactions.deleted_at IS NULL")
                                                .where("transactions.user_id = ? OR transactions.team_id IN (?)", @user.id, team_ids.any? ? team_ids : [ "00000000-0000-0000-0000-000000000000" ])
                                                .pluck(:related_transaction_id)
                                                .uniq

    transaction = if transaction_id.present?
      if team_ids.any? || team_member_user_ids.any?
        conditions = []
        params = []
        conditions << "id = ? AND user_id = ? AND is_active = ? AND deleted = ?"
        params << transaction_id
        params << @user.id
        params << true
        params << false
        if team_ids.any?
          conditions << "id = ? AND team_id IN (?) AND is_active = ? AND deleted = ?"
          params << transaction_id
          params << team_ids
          params << true
          params << false
        end
        if team_member_user_ids.any?
          conditions << "id = ? AND user_id IN (?) AND is_active = ? AND deleted = ?"
          params << transaction_id
          params << team_member_user_ids
          params << true
          params << false
        end
        sql_condition = conditions.join(" OR ")
        Transaction.where(sql_condition, *params).first
      else
        Transaction.where(
          id: transaction_id,
          user_id: @user.id,
          is_active: true,
          deleted: false
        ).first
      end
    elsif address.present?
      base_query = Transaction.where(is_active: true, deleted: false)
                              .where("deleted_at IS NULL")
                              .where("LOWER(address) LIKE ?", "%#{address.downcase.gsub("'", "''")}%")
      if team_ids.any? || team_member_user_ids.any?
        conditions = []
        params = []
        conditions << "user_id = ?"
        params << @user.id
        if team_ids.any?
          conditions << "team_id IN (?)"
          params << team_ids
        end
        if team_member_user_ids.any?
          conditions << "user_id IN (?)"
          params << team_member_user_ids
        end
        sql_condition = conditions.join(" OR ")
        base_query = base_query.where(sql_condition, *params)
      else
        base_query = base_query.where(user_id: @user.id)
      end
      base_query = base_query.where.not(id: pending_upload_transaction_ids) if pending_upload_transaction_ids.any?
      matching_count = base_query.count
      if matching_count > 1
        return "I found multiple transactions matching the address. Please provide the transaction ID to get specific details. You can use get_my_transactions to see all your transactions."
      end
      base_query.first
    else
      nil
    end

    unless transaction
      if transaction_id.present?
        return "I couldn't find a transaction with ID #{transaction_id} or you don't have access to it. Please check the ID is correct (it should be a UUID like 360bbda5-1076-4539-92e2-1776e90848cf)."
      end
      return "I couldn't find a transaction matching the address. Please provide the transaction ID (UUID) to get details for a specific transaction."
    end

    # Get all tasks for this transaction
    # CRITICAL: Using Transaction.transaction_tasks association which returns TransactionTask records only
    # SAFE: transaction has already been verified as belonging to @user, is_active: true, deleted: false
    # The association will return all TransactionTask records for this verified Transaction
    tasks = transaction.transaction_tasks.order(due_date: :asc).map do |task|
      {
        task_id: task.id.to_s,
        task_name: task.name || "Unnamed task",
        task_description: task.description,
        task_type: task.transaction_task_type,
        due_date: task.due_date&.iso8601,
        due_date_formatted: task.due_date&.strftime("%B %d, %Y"),
        status: task.status,
        completed: task.completed
      }
    end

    people = voice_transaction_people_data(transaction)

    transaction_data = {
      transaction_id: transaction.id.to_s,
      transaction_name: transaction.address,
      address: transaction.address || "No address",
      amount: transaction.amount,
      date: transaction.date&.iso8601,
      date_formatted: transaction.date&.strftime("%B %d, %Y"),
      category: transaction.transaction_category,
      description: transaction.description || "No description",
      status: transaction.status,
      psa_type: transaction.psa_type,
      listing_type: transaction.listing_type,
      is_active: transaction.is_active,
      tasks: tasks,
      task_count: tasks.length,
      completed_task_count: tasks.count { |t| t[:completed] },
      incomplete_task_count: tasks.count { |t| !t[:completed] },
      escrow_officer: transaction.escrow_officer,
      escrow_email: transaction.escrow_agent_email,
      escrow_address: transaction.escrow_address,
      lender: transaction.lender,
      agent_name: transaction.agent_name,
      agent_email: transaction.agent_email,
      title_officer: transaction.title_officer,
      buyers_and_sellers: transaction.buyers_and_sellers,
      people: people,
      people_count: people.length
    }

    # LOG: Transaction data being sent to AI
    Rails.logger.info "=== AI TRANSACTION DATA (get_transaction_details) ==="
    Rails.logger.info "User: #{@user.email} (#{@user.id})"
    Rails.logger.info "Requested Transaction ID: #{transaction_id}"
    Rails.logger.info "Found Transaction ID: #{transaction_data[:transaction_id]}"
    Rails.logger.info "Transaction Address: #{transaction_data[:address]}"
    Rails.logger.info "Transaction Name: #{transaction_data[:transaction_name]}"
    Rails.logger.info "Task Count: #{transaction_data[:task_count]}"
    Rails.logger.info "Full Transaction Data (JSON):"
    Rails.logger.info transaction_data.to_json
    Rails.logger.info "=== END AI TRANSACTION DATA ==="

    result_text = "Transaction details: Address (transaction name): #{transaction_data[:address]}, Amount: $#{sprintf('%.2f', transaction_data[:amount] || 0)}, Date: #{transaction_data[:date_formatted] || 'No date'}, Category: #{transaction_data[:category]}, Description: #{transaction_data[:description]}. This transaction has #{transaction_data[:task_count]} task#{transaction_data[:task_count] != 1 ? 's' : ''}, #{transaction_data[:completed_task_count]} completed, #{transaction_data[:incomplete_task_count]} incomplete."

    # Include structured data - make it VERY clear this is actual database data
    result_with_data = <<~RESULT
      #{result_text}

      === COMPLETE TRANSACTION RECORD WITH ALL TASKS ===
      The following JSON contains the COMPLETE transaction data from the database, including ALL its tasks.
      IMPORTANT: The transaction "name" is the address field. When users refer to "the transaction at [address]", they mean this transaction.

      #{transaction_data.to_json}

      === END TRANSACTION RECORD ===

      CRITICAL INSTRUCTIONS - YOU MUST FOLLOW THESE:
      - This is the ONLY transaction you should mention - use the address from transaction_name/address in the JSON above
      - NEVER mention any other transaction addresses that are not in this JSON
      - When users ask about "the transaction at [address]", ONLY respond if the address matches the address in the JSON above
      - If the address doesn't match, say "I don't have information about that transaction" - DO NOT make up addresses
      - When users ask about tasks for this transaction, use the "tasks" array in the JSON above
      - Use ONLY the exact values from this JSON - never make up or invent information
      - The transaction address IS the transaction name/identifier
    RESULT

    # Broadcast to frontend with complete transaction and task data
    broadcast_message({
      type: "system_response",
      content: result_text,
      data: {
        transaction: transaction_data,
        # Also include tasks separately for easier access
        tasks: transaction_data[:tasks]
      },
      timestamp: Time.current.iso8601
    })

    result_with_data
  rescue => e
    Rails.logger.error "Error fetching transaction details: #{e.message}"
    Rails.logger.error e.backtrace.join("\n") if e.backtrace
    "Sorry, I couldn't fetch the transaction details. #{e.message}"
  end

  def normalize_transaction_id_voice(value)
    return nil if value.blank?
    str = value.to_s.strip
    return str.downcase if str.match?(UUID_REGEX)
    extract_uuid_voice(str)
  end

  def extract_uuid_voice(str)
    return nil if str.blank?
    match = str.to_s.strip.match(UUID_EXTRACT_REGEX)
    match ? match[0].downcase : nil
  end

  def get_task_details_result(arguments)
    task_id = arguments["task_id"] || arguments[:task_id]

    if task_id.blank?
      return "I need a task ID to get task details. Please provide the task ID."
    end

    # CRITICAL: Only returns task details for tasks from non-deleted, active transactions that belong to the user
    # Get team IDs where user is a manager or owner
    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

    # Get user IDs of team members in teams where user is manager/owner
    team_member_user_ids = []
    if team_ids.any?
      @user.team_users.where(role: [ :manager, :owner ]).each do |team_user|
        team_member_user_ids.concat(team_user.team.users.pluck(:id))
      end
      team_member_user_ids.uniq!
    end

    # Find task only if user has access AND transaction is not deleted AND not pending for review
    # CRITICAL: Using TransactionTask model directly, joined with Transaction via parent_transaction
    # Always filter for deleted: false, is_active: true, and exclude pending file uploads
    # CRITICAL: Only consider UserUploads linked to transactions the user can access (their own or team transactions)
    pending_upload_transaction_ids = UserUpload.joins(:related_transaction)
                                                .where(
                                                  "(extraction_status IN (?) OR ai_processing_status IN (?))",
                                                  [ UserUpload.extraction_statuses[:pending], UserUpload.extraction_statuses[:extracting] ],
                                                  [ UserUpload.ai_processing_statuses[:not_processed], UserUpload.ai_processing_statuses[:processing] ]
                                                )
                                                .where.not(related_transaction_id: nil)
                                                .where(transactions: { is_active: true, deleted: false })
                                                .where("transactions.deleted_at IS NULL")
                                                .where("transactions.user_id = ? OR transactions.team_id IN (?)", @user.id, team_ids.any? ? team_ids : [ "00000000-0000-0000-0000-000000000000" ])
                                                .pluck(:related_transaction_id)
                                                .uniq

    # Query TransactionTask records directly, joining with Transaction via parent_transaction relationship
    base_query = TransactionTask.joins(:parent_transaction)
                                 .where(id: task_id)
                                 .where(transactions: {
                                   is_active: true,
                                   deleted: false
                                 })

    # Exclude transactions with pending uploads if any exist
    base_query = base_query.where.not(transactions: { id: pending_upload_transaction_ids }) if pending_upload_transaction_ids.any?

    task = if team_ids.any? || team_member_user_ids.any?
      conditions = []
      params = []

      conditions << "transactions.user_id = ?"
      params << @user.id

      if team_ids.any?
        conditions << "transactions.team_id IN (?)"
        params << team_ids
      end

      if team_member_user_ids.any?
        conditions << "transactions.user_id IN (?)"
        params << team_member_user_ids
      end

      sql_condition = conditions.join(" OR ")
      base_query.where(sql_condition, *params).first
    else
      base_query.where(transactions: { user_id: @user.id }).first
    end

    unless task
      return "I couldn't find a task with ID #{task_id} or you don't have access to it. Please check the task ID and try again."
    end

    # CRITICAL: Accessing Transaction via TransactionTask.parent_transaction association only
    transaction = task.parent_transaction

    # Build detailed task information with complete transaction data
    # The transaction address IS the transaction name
    task_data = {
      # Complete task data
      task_id: task.id.to_s,
      task_name: task.name || "Unnamed task",
      task_description: task.description,
      task_type: task.transaction_task_type,
      due_date: task.due_date&.iso8601,
      due_date_formatted: task.due_date&.strftime("%B %d, %Y"),
      status: task.status,
      completed: task.completed,
      # Complete transaction data (transaction name is the address)
      transaction: {
        transaction_id: transaction&.id.to_s,
        transaction_name: transaction&.address || "No address", # The address IS the transaction name
        address: transaction&.address || "No address",
        amount: transaction&.amount,
        date: transaction&.date&.iso8601,
        date_formatted: transaction&.date&.strftime("%B %d, %Y"),
        category: transaction&.transaction_category,
        description: transaction&.description,
        status: transaction&.status,
        psa_type: transaction&.psa_type,
        listing_type: transaction&.listing_type
      }
    }

    due_date_text = task.due_date.present? ? task.due_date.strftime("%B %d, %Y") : "no due date"
    status_text = task.status == "PAST_DUE" ? "past due" : task.status == "COMING_UP" ? "coming up" : task.status.downcase
    transaction_name = transaction&.address || "No address"
    result_text = "Task details: Name: #{task_data[:task_name]}, Description: #{task_data[:task_description] || 'No description'}, Due date: #{due_date_text}, Status: #{status_text}, Completed: #{task.completed? ? 'Yes' : 'No'}. Associated transaction: Transaction name (address): #{transaction_name}, Amount: $#{sprintf('%.2f', task_data[:transaction][:amount] || 0)}, Category: #{task_data[:transaction][:category]}."

    # Include structured data with complete transaction information
    result_with_data = <<~RESULT
      #{result_text}

      === COMPLETE TASK RECORD WITH TRANSACTION DATA ===
      The following JSON contains the COMPLETE task data from the database, including its full transaction information.
      CRITICAL: The transaction in this data exists in the database and is active. This is the ONLY transaction you should mention.
      IMPORTANT: The transaction "name" is the address field. When users ask about "the transaction", they mean the transaction with this address.

      #{task_data.to_json}

      === END TASK RECORD ===

      CRITICAL INSTRUCTIONS - YOU MUST FOLLOW THESE:
      - When users ask about this task, use the task data from the JSON above
      - When users ask about the transaction for this task, use the "transaction" object in the JSON above
      - This is the ONLY transaction you should mention - use the address from transaction.address in the JSON above
      - NEVER mention any other transaction addresses that are not in this JSON
      - If asked about a different transaction address, say "I don't have information about that transaction" - DO NOT make up addresses
      - The transaction address IS the transaction name/identifier
      - Use ONLY the exact values from this JSON - never make up or invent information
    RESULT

    # Broadcast to frontend with complete task and transaction data
    broadcast_message({
      type: "system_response",
      content: result_text,
      data: {
        task: task_data,
        transaction: task_data[:transaction] # Include transaction separately for easier access
      },
      timestamp: Time.current.iso8601
    })

    result_with_data
  rescue => e
    Rails.logger.error "Error fetching task details: #{e.message}"
    Rails.logger.error e.backtrace.join("\n") if e.backtrace
    "Sorry, I couldn't fetch the task details. #{e.message}"
  end

  def create_transaction_result(arguments)
    address = arguments["address"]
    amount = arguments["amount"]
    description = arguments["description"]

    if address.blank?
      return "I need a property address to create a transaction. Please provide the address."
    end

    transaction = @user.transactions.create!(
      amount: amount || 0.0,
      description: description || "Transaction created via voice command",
      date: Date.current,
      address: address,
      transaction_category: "PSA",
      is_active: true
    )

    result_text = "Created new transaction for #{address}. The transaction ID is #{transaction.id}."
    result_text += " Amount is #{sprintf('$%.2f', amount)}." if amount && amount > 0

    broadcast_message({
      type: "system_response",
      content: result_text,
      data: {
        transaction_id: transaction.id,
        address: address,
        amount: amount
      },
      timestamp: Time.current.iso8601
    })

    result_text
  rescue => e
    Rails.logger.error "Error creating transaction: #{e.message}"
    "Sorry, I couldn't create the transaction. #{e.message}"
  end

  def complete_task_result(arguments)
    task_id = arguments["task_id"] || arguments[:task_id]

    if task_id.blank?
      return "I need a task ID to mark it as complete. Please provide the task ID."
    end

    # Convert to string and clean up (handle both UUID strings and integers)
    task_id_str = task_id.to_s.strip

    # CRITICAL: Only allows completing tasks from non-deleted, active transactions that belong to the user
    # Get team IDs where user is a manager or owner
    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

    # Get user IDs of team members in teams where user is manager/owner
    # (managers/owners can see transactions owned by users in their teams)
    team_member_user_ids = []
    if team_ids.any?
      @user.team_users.where(role: [ :manager, :owner ]).each do |team_user|
        team_member_user_ids.concat(team_user.team.users.pluck(:id))
      end
      team_member_user_ids.uniq!
    end

    # Build query to only find tasks the user has access to (their own or team transactions)
    # CRITICAL: Using TransactionTask model directly, joined with Transaction via parent_transaction
    # Always filter for deleted: false, is_active: true, and exclude pending file uploads
    # This ensures we can only access tasks belonging to the user or their teams from non-deleted, non-pending transactions
    # CRITICAL: Only consider UserUploads linked to transactions the user can access (their own or team transactions)
    pending_upload_transaction_ids = UserUpload.joins(:related_transaction)
                                                .where(
                                                  "(extraction_status IN (?) OR ai_processing_status IN (?))",
                                                  [ UserUpload.extraction_statuses[:pending], UserUpload.extraction_statuses[:extracting] ],
                                                  [ UserUpload.ai_processing_statuses[:not_processed], UserUpload.ai_processing_statuses[:processing] ]
                                                )
                                                .where.not(related_transaction_id: nil)
                                                .where(transactions: { is_active: true, deleted: false })
                                                .where("transactions.deleted_at IS NULL")
                                                .where("transactions.user_id = ? OR transactions.team_id IN (?)", @user.id, team_ids.any? ? team_ids : [ "00000000-0000-0000-0000-000000000000" ])
                                                .pluck(:related_transaction_id)
                                                .uniq

    # Query TransactionTask records directly, joining with Transaction via parent_transaction relationship
    base_query = TransactionTask.joins(:parent_transaction)
                                 .where(id: task_id_str)
                                 .where(transactions: {
                                   is_active: true,
                                   deleted: false
                                 })

    # Exclude transactions with pending uploads if any exist
    base_query = base_query.where.not(transactions: { id: pending_upload_transaction_ids }) if pending_upload_transaction_ids.any?

    # Find task only if user has access (own transactions or team transactions)
    # Based on Ability model permissions
    if team_ids.any? || team_member_user_ids.any?
      # Build OR conditions properly
      conditions = []
      params = []

      # Always include user's own transactions
      conditions << "transactions.user_id = ?"
      params << @user.id

      # Add team transactions (transactions with team_id set)
      if team_ids.any?
        conditions << "transactions.team_id IN (?)"
        params << team_ids
      end

      # Add transactions owned by team members (for managers/owners)
      # Note: This includes the user's own transactions again, but that's fine (OR condition)
      if team_member_user_ids.any?
        conditions << "transactions.user_id IN (?)"
        params << team_member_user_ids
      end

      # Combine all conditions with OR
      sql_condition = conditions.join(" OR ")
      task = base_query.where(sql_condition, *params).first
    else
      # No team access, just user's own transactions
      task = base_query.where(
        transactions: {
          user_id: @user.id
        }
      ).first
    end

    unless task
      # If not found by ID, try to search by name if it looks like a name
      if task_id_str.length > 10 && !task_id_str.match?(/\A[0-9a-f-]{36}\z/i)
        # Might be a task name, not an ID
        return "I couldn't find a task with ID '#{task_id_str}'. Please provide the numeric task ID shown in your task list."
      end
      return "I couldn't find task #{task_id_str} or you don't have access to it. Please check the task ID and try again."
    end

    # Check if already completed
    if task.completed?
      task_name = task.name.presence || "Unnamed task"
      return "Task #{task_id_str}, #{task_name}, is already marked as complete."
    end

    # Mark as complete
    task.update!(completed: true)

    # CRITICAL: Accessing Transaction via TransactionTask.parent_transaction association only
    # Get transaction info
    transaction = task.parent_transaction
    transaction_address = transaction&.address.presence || "unknown address"
    task_name = task.name.presence || "Unnamed task"

    result_text = "Marked task #{task_id_str}, #{task_name}, as complete for the transaction at #{transaction_address}."

    # Broadcast to frontend
    broadcast_message({
      type: "system_response",
      content: result_text,
      data: {
        task_id: task_id_str,
        task_name: task_name,
        transaction_address: transaction_address,
        transaction_id: transaction&.id
      },
      timestamp: Time.current.iso8601
    })

    result_text
  rescue => e
    Rails.logger.error "Error completing task: #{e.message}"
    Rails.logger.error e.backtrace.join("\n") if e.backtrace
    "Sorry, I couldn't complete the task. #{e.message}"
  end

  def add_contact_result(arguments)
    # Handle both string and symbol keys
    name = arguments["name"] || arguments[:name]
    email = arguments["email"] || arguments[:email]
    phone = arguments["phone"] || arguments[:phone] || arguments["phone_number"] || arguments[:phone_number]

    if name.blank?
      return "I need a name to add a contact. Please provide the contact's name."
    end

    # Clean up inputs
    name = name.strip
    email = email&.strip&.downcase
    phone = phone&.strip

    # Check if email already exists for this user
    if email.present?
      existing_contact = @user.contacts.find_by(email: email)
      if existing_contact
        display_name = existing_contact.display_name
        return "A contact with the email #{email} already exists: #{display_name}. Would you like me to update it instead?"
      end
    end

    # Try to determine if it's a company name or individual name
    # Simple heuristic: if it has common business indicators, treat as company
    company_indicators = [ "LLC", "Inc", "Corp", "Corporation", "Company", "Realty", "Real Estate", "Associates", "Assoc", "LLP", "LP" ]
    is_company = company_indicators.any? { |indicator| name.match?(/\b#{Regexp.escape(indicator)}\b/i) }

    # Create the contact
    contact = @user.contacts.create!(
      individual_name: is_company ? nil : name,
      company_name: is_company ? name : nil,
      email: email,
      phone_number: phone,
      vendor_type: "OTHER"
    )

    display_name = contact.display_name
    result_text = "Added new contact: #{display_name}."
    result_text += " Email: #{email}." if email.present?
    result_text += " Phone: #{phone}." if phone.present?

    # Broadcast to frontend
    broadcast_message({
      type: "system_response",
      content: result_text,
      data: {
        contact_id: contact.id,
        name: display_name,
        individual_name: contact.individual_name,
        company_name: contact.company_name,
        email: email,
        phone: phone
      },
      timestamp: Time.current.iso8601
    })

    result_text
  rescue ActiveRecord::RecordInvalid => e
    Rails.logger.error "Validation error adding contact: #{e.message}"
    Rails.logger.error e.backtrace.join("\n") if e.backtrace

    if e.record.errors[:email].any?
      "Sorry, I couldn't add the contact. The email address is invalid or already exists."
    elsif e.record.errors[:vendor_type].any?
      "Sorry, I couldn't add the contact. Please try again with a different name."
    else
      "Sorry, I couldn't add the contact. #{e.record.errors.full_messages.join(', ')}"
    end
  rescue => e
    Rails.logger.error "Error adding contact: #{e.message}"
    Rails.logger.error e.backtrace.join("\n") if e.backtrace

    if e.message.include?("already been taken") || e.message.include?("taken")
      "A contact with that email already exists. Please use a different email or update the existing contact."
    elsif e.message.include?("vendor_type")
      "Sorry, I couldn't add the contact. Please try again with a different name."
    else
      "Sorry, I couldn't add the contact. #{e.message}"
    end
  end

  def search_contacts_result(arguments)
    query = arguments["query"] || arguments[:query]
    vendor_type = arguments["vendor_type"] || arguments[:vendor_type]

    if query.blank? && vendor_type.blank?
      return "I need either a search term or vendor type to find contacts. Please provide a name, email, phone number, or vendor type (e.g. Closing, Escrow closer)."
    end

    contacts = @user.contacts
    contacts = contacts.search(query) if query.present?
    contacts = contacts.by_vendor_type(vendor_type) if vendor_type.present?
    contacts = contacts.limit(10)

    if contacts.empty?
      result_text = "I couldn't find any contacts matching '#{query}'. Would you like me to add a new contact with that information?"

      broadcast_message({
        type: "system_response",
        content: result_text,
        data: { contacts: [] },
        timestamp: Time.current.iso8601
      })

      return result_text
    end

    # Format contact information
    contact_list = contacts.map do |contact|
      info = "ID: #{contact.id}, Name: #{contact.display_name}"
      info += ", Email: #{contact.email}" if contact.email.present?
      info += ", Phone: #{contact.phone_number}" if contact.phone_number.present?
      info
    end

    result_text = if contacts.count == 1
      contact = contacts.first
      "Found 1 contact: #{contact.display_name}"
    else
      "Found #{contacts.count} contacts matching '#{query}': #{contact_list.join('; ')}"
    end

    # Broadcast to frontend
    broadcast_message({
      type: "system_response",
      content: result_text,
      data: {
        contacts: contacts.map { |c| {
          id: c.id,
          name: c.display_name,
          individual_name: c.individual_name,
          company_name: c.company_name,
          email: c.email,
          phone: c.phone_number
        } }
      },
      timestamp: Time.current.iso8601
    })

    result_text
  rescue => e
    Rails.logger.error "Error searching contacts: #{e.message}"
    Rails.logger.error e.backtrace.join("\n") if e.backtrace
    "Sorry, I couldn't search your contacts. #{e.message}"
  end

  def get_closing_contacts_result(_arguments)
    closing_contacts = @user.contacts.where(vendor_type: [ "Closing", "Escrow closer" ]).limit(20)

    if closing_contacts.empty?
      return "No closing contacts found in your contacts. You can add escrow or closing contacts in the app, or say an escrow officer name and I can search for them."
    end

    contact_list = closing_contacts.map do |contact|
      info = "#{contact.display_name}"
      info += " - #{contact.email}" if contact.email.present?
      info += " - #{contact.phone_number}" if contact.phone_number.present?
      info += " (#{contact.vendor_type})" if contact.vendor_type.present?
      info
    end

    "Found #{closing_contacts.count} closing contact(s) that can be used as escrow or closing agents: #{contact_list.join('; ')}. Tell me which one to use by name or email, or say 'use the first one'."
  rescue => e
    Rails.logger.error "Error fetching closing contacts: #{e.message}"
    "Sorry, I couldn't fetch closing contacts. #{e.message}"
  end

  def draft_escrow_email_result(arguments)
    transaction_id = arguments["transaction_id"] || arguments[:transaction_id]
    escrow_email = arguments["escrow_email"] || arguments[:escrow_email]

    if transaction_id.blank?
      return "I need a transaction ID to draft the escrow email. Please specify which transaction."
    end

    if escrow_email.blank?
      return "I need an escrow email address to draft the escrow email. Please provide the escrow officer's email address, or say which closing contact to use from the list I gave you."
    end

    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)
    transaction = Transaction.where(
      id: transaction_id,
      is_active: true,
      deleted: false
    ).where("deleted_at IS NULL")
     .where("user_id = ? OR team_id IN (?)", @user.id, team_ids.any? ? team_ids : [ "00000000-0000-0000-0000-000000000000" ])
     .first

    unless transaction
      return "I couldn't find a transaction with ID #{transaction_id} or you don't have access to it."
    end

    cc_emails = collect_escrow_cc_emails(transaction, exclude_email: escrow_email)

    begin
      mail = EscrowDraftMailer.send_escrow_draft(
        transaction: transaction,
        to_email: escrow_email,
        cc_emails: cc_emails
      )

      email_body = mail.text_part ? mail.text_part.body.to_s : mail.body.to_s
      email_subject = mail.subject
      recipient_name = transaction.escrow_officer.presence || "Escrow Officer"

      draft = MessageDraft.create!(
        user: @user,
        transaction_id: transaction.id,
        recipient_name: recipient_name,
        recipient_email: escrow_email,
        recipient_phone: nil,
        message_type: "email",
        subject: email_subject,
        body: email_body,
        status: :pending,
        recipient_type: "escrow_officer"
      )

      payload = {
        type: "message_draft_created",
        draft_id: draft.id.to_s,
        recipient: {
          name: draft.recipient_name,
          email: draft.recipient_email,
          phone: draft.recipient_phone
        },
        message_type: draft.message_type,
        subject: draft.subject,
        body: draft.body,
        requires_confirmation: true,
        timestamp: Time.current.iso8601
      }
      payload[:cc_emails] = cc_emails if cc_emails.any?
      ChatChannel.broadcast_to(@user, payload)

      result_text = "I've created a draft escrow email for you to review in the app. It's addressed to #{recipient_name} at #{escrow_email}."
      result_text += " The draft will also CC: #{cc_emails.join(', ')}." if cc_emails.any?
      result_text += " Open the app to review, edit, or send the draft."
      result_text
    rescue => e
      Rails.logger.error "Error drafting escrow email: #{e.message}"
      Rails.logger.error e.backtrace.join("\n") if e.backtrace
      "Sorry, I couldn't create the escrow draft. #{e.message}"
    end
  end

  def compose_message_result(arguments)
    contact_id = arguments["contact_id"] || arguments[:contact_id]
    message_type = arguments["message_type"] || arguments[:message_type]
    subject = arguments["subject"] || arguments[:subject]
    body = arguments["body"] || arguments[:body]

    if contact_id.blank?
      return "I need a contact ID to compose a message. Please search for contacts first using search_contacts."
    end

    if message_type.blank? || ![ "email", "sms" ].include?(message_type.downcase)
      return "I need a message type: 'email' or 'sms'. Please specify which type of message you want to send."
    end

    if body.blank?
      return "I need message content to compose. Please provide the message body."
    end

    if message_type.downcase == "email" && subject.blank?
      return "I need a subject line for email messages. Please provide a subject."
    end

    # Find the contact
    contact = @user.contacts.find_by(id: contact_id)
    unless contact
      return "I couldn't find a contact with ID #{contact_id}. Please search for contacts first."
    end

    # Check if contact has required contact info
    if message_type.downcase == "email" && contact.email.blank?
      return "The contact #{contact.display_name} doesn't have an email address. I can't send an email to them."
    end

    if message_type.downcase == "sms" && contact.phone_number.blank?
      return "The contact #{contact.display_name} doesn't have a phone number. I can't send an SMS to them."
    end

    # Generate a unique message ID
    message_id = SecureRandom.uuid

    # Store the composed message (in memory for now, could be persisted if needed)
    @pending_messages ||= {}
    @pending_messages[message_id] = {
      contact_id: contact_id,
      contact_name: contact.display_name,
      contact_email: contact.email,
      contact_phone: contact.phone_number,
      message_type: message_type.downcase,
      subject: subject,
      body: body,
      created_at: Time.current
    }

    # Create confirmation message
    recipient_info = message_type.downcase == "email" ? contact.email : contact.phone_number
    confirmation_text = if message_type.downcase == "email"
      "I've composed an email to #{contact.display_name} (#{recipient_info}). Subject: '#{subject}'. Message: '#{body}'. Would you like me to send it? Say 'yes' or 'send it' to confirm, or 'no' to cancel."
    else
      "I've composed an SMS to #{contact.display_name} (#{recipient_info}). Message: '#{body}'. Would you like me to send it? Say 'yes' or 'send it' to confirm, or 'no' to cancel."
    end

    # Broadcast to frontend with message details for confirmation
    broadcast_message({
      type: "message_composed",
      content: confirmation_text,
      data: {
        message_id: message_id,
        contact: {
          id: contact.id,
          name: contact.display_name,
          email: contact.email,
          phone: contact.phone_number
        },
        message_type: message_type.downcase,
        subject: subject,
        body: body,
        requires_confirmation: true
      },
      timestamp: Time.current.iso8601
    })

    confirmation_text
  rescue => e
    Rails.logger.error "Error composing message: #{e.message}"
    Rails.logger.error e.backtrace.join("\n") if e.backtrace
    "Sorry, I couldn't compose the message. #{e.message}"
  end

  def send_message_result(arguments)
    message_id = arguments["message_id"] || arguments[:message_id]
    confirmed = arguments["confirmed"] || arguments[:confirmed]

    if message_id.blank?
      return "I need a message ID to send. Please compose a message first using compose_message."
    end

    unless confirmed == true || confirmed == "true" || confirmed.to_s.downcase == "true"
      return "Message sending requires confirmation. Please confirm that you want to send the message."
    end

    # Retrieve the pending message
    @pending_messages ||= {}
    pending_message = @pending_messages[message_id]

    unless pending_message
      return "I couldn't find a message with ID #{message_id}. The message may have expired or already been sent. Please compose a new message."
    end

    contact_id = pending_message[:contact_id]
    contact = @user.contacts.find_by(id: contact_id)
    unless contact
      @pending_messages.delete(message_id)
      return "I couldn't find the contact for this message. The message has been cancelled."
    end

    message_type = pending_message[:message_type]
    body = pending_message[:body]
    subject = pending_message[:subject]

    begin
      if message_type == "email"
        # Send email using ActionMailer
        ContactMailer.send_message(
          to: contact.email,
          subject: subject,
          body: body,
          from_user: @user
        ).deliver_now

        result_text = "Email sent successfully to #{contact.display_name} at #{contact.email}."
      elsif message_type == "sms"
        # Send SMS using TwilioSmsService
        sms_service = TwilioSmsService.new
        result = sms_service.send_sms(contact.phone_number, body)

        if result[:success]
          result_text = "SMS sent successfully to #{contact.display_name} at #{contact.phone_number}."
        else
          error_msg = result[:error] || "Unknown error"
          result_text = "I couldn't send the SMS to #{contact.display_name}. Error: #{error_msg}"
        end
      else
        @pending_messages.delete(message_id)
        return "Invalid message type: #{message_type}. Only 'email' and 'sms' are supported."
      end

      # Remove the pending message after successful send
      @pending_messages.delete(message_id)

      # Broadcast success to frontend
      broadcast_message({
        type: "message_sent",
        content: result_text,
        data: {
          message_id: message_id,
          contact: {
            id: contact.id,
            name: contact.display_name
          },
          message_type: message_type
        },
        timestamp: Time.current.iso8601
      })

      result_text
    rescue => e
      Rails.logger.error "Error sending message: #{e.message}"
      Rails.logger.error e.backtrace.join("\n") if e.backtrace
      "Sorry, I couldn't send the message. #{e.message}"
    end
  end

  def send_escrow_draft_email_result(arguments)
    transaction_id = arguments["transaction_id"] || arguments[:transaction_id]
    escrow_email = arguments["escrow_email"] || arguments[:escrow_email]

    if transaction_id.blank?
      return "I need a transaction ID to send the escrow draft email. Please specify which transaction."
    end

    if escrow_email.blank?
      return "I need an escrow email address to send the escrow draft email. Please provide the escrow officer's email address."
    end

    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

    team_member_user_ids = []
    if team_ids.any?
      @user.team_users.where(role: [ :manager, :owner ]).each do |team_user|
        team_member_user_ids.concat(team_user.team.users.pluck(:id))
      end
      team_member_user_ids.uniq!
    end

    transaction = if team_ids.any? || team_member_user_ids.any?
      conditions = []
      params = []

      conditions << "id = ? AND user_id = ? AND is_active = ? AND deleted = ? AND deleted_at IS NULL"
      params << transaction_id
      params << @user.id
      params << true
      params << false

      if team_ids.any?
        conditions << "id = ? AND team_id IN (?) AND is_active = ? AND deleted = ? AND deleted_at IS NULL"
        params << transaction_id
        params << team_ids
        params << true
        params << false
      end

      if team_member_user_ids.any?
        conditions << "id = ? AND user_id IN (?) AND is_active = ? AND deleted = ? AND deleted_at IS NULL"
        params << transaction_id
        params << team_member_user_ids
        params << true
        params << false
      end

      sql_condition = conditions.join(" OR ")
      Transaction.where(sql_condition, *params).first
    else
      Transaction.where(
        id: transaction_id,
        user_id: @user.id,
        is_active: true,
        deleted: false
      ).where("deleted_at IS NULL").first
    end

    unless transaction
      return "I couldn't find a transaction with ID #{transaction_id} or you don't have access to it."
    end

    cc_emails = collect_escrow_cc_emails(transaction, exclude_email: escrow_email)

    begin
      mail = EscrowDraftMailer.send_escrow_draft(
        transaction: transaction,
        to_email: escrow_email,
        cc_emails: cc_emails
      )

      result = mail.deliver_now

      if result
        result_text = "Escrow draft email sent successfully to #{escrow_email} for transaction at #{transaction.address}."
        if cc_emails.any?
          result_text += " CC'd to: #{cc_emails.join(', ')}."
        end

        broadcast_message({
          type: "escrow_draft_email_sent",
          content: result_text,
          data: {
            transaction_id: transaction.id.to_s,
            address: transaction.address,
            escrow_email: escrow_email,
            cc_emails: cc_emails
          },
          timestamp: Time.current.iso8601
        })

        result_text
      else
        "Failed to send escrow draft email. Please check your email configuration."
      end
    rescue => e
      Rails.logger.error "Error sending escrow draft email: #{e.message}"
      Rails.logger.error e.backtrace.join("\n") if e.backtrace
      "Sorry, I couldn't send the escrow draft email. #{e.message}"
    end
  end

  def draft_congrats_next_steps_email_result(arguments)
    json_result = ChatService.new(@user).send(:draft_congrats_next_steps_email_result, arguments)
    parsed = JSON.parse(json_result) rescue {}
    if parsed["error"].present?
      parsed["error"]
    else
      recipient = parsed.dig("recipient", "name") || "your client"
      "I've created a draft Congrats & Next Steps email for #{recipient}. Open the app to review and send it when you're ready."
    end
  rescue => e
    Rails.logger.error "Error drafting congrats email: #{e.message}"
    "Sorry, I couldn't create the congrats email. #{e.message}"
  end

  def parse_buyers_and_sellers(data)
    return data if data.is_a?(Hash) && data.key?("buyers") && data.key?("sellers")

    if data.is_a?(String)
      begin
        parsed = JSON.parse(data)
        parsed = JSON.parse(parsed) if parsed.is_a?(String)
        return parsed if parsed.is_a?(Hash)
      rescue JSON::ParserError
        nil
      end
    end

    { "buyers" => [], "sellers" => [] }
  end

  def voice_transaction_people_data(transaction)
    people_data = []
    buyers_sellers_data = parse_buyers_and_sellers(transaction.buyers_and_sellers)

    if buyers_sellers_data["buyers"].present?
      buyers_sellers_data["buyers"].each do |buyer|
        name = [ buyer["firstName"], buyer["lastName"] ].compact.join(" ")
        name = buyer["name"] if name.blank?
        people_data << { type: "buyer", name: name, email: buyer["email"], phone: buyer["phone"] }
      end
    end
    if buyers_sellers_data["sellers"].present?
      buyers_sellers_data["sellers"].each do |seller|
        name = [ seller["firstName"], seller["lastName"] ].compact.join(" ")
        name = seller["name"] if name.blank?
        people_data << { type: "seller", name: name, email: seller["email"], phone: seller["phone"] }
      end
    end
    if transaction.agent_name.present? || transaction.agent_email.present?
      people_data << { type: "agent", name: transaction.agent_name, email: transaction.agent_email, phone: transaction.agent_phone }
    end
    if transaction.lender.present?
      lender_data = transaction.lender.is_a?(String) ? (JSON.parse(transaction.lender) rescue { "name" => transaction.lender }) : transaction.lender
      name = lender_data.is_a?(Hash) ? (lender_data["name"] || lender_data["firstName"]) : lender_data
      people_data << { type: "lender", name: name, email: lender_data.is_a?(Hash) ? lender_data["email"] : nil, phone: lender_data.is_a?(Hash) ? (lender_data["phone"] || lender_data["phoneNumber"]) : nil }
    end
    if transaction.title_officer.present?
      people_data << { type: "title_officer", name: transaction.title_officer, email: nil, phone: nil }
    end
    if transaction.escrow_officer.present? || transaction.escrow_agent_email.present?
      people_data << { type: "escrow_officer", name: transaction.escrow_officer, email: transaction.escrow_agent_email, phone: nil }
    end
    people_data
  end

  def collect_escrow_cc_emails(transaction, exclude_email: nil)
    cc_emails = []

    cc_emails << transaction.user.email if transaction.user&.email.present?

    buyers_and_sellers = parse_buyers_and_sellers(transaction.buyers_and_sellers)

    if buyers_and_sellers["buyers"].present?
      buyers_and_sellers["buyers"].each do |buyer|
        email = buyer["email"] || buyer[:email]
        cc_emails << email if email.present?
      end
    end

    if buyers_and_sellers["sellers"].present?
      buyers_and_sellers["sellers"].each do |seller|
        email = seller["email"] || seller[:email]
        cc_emails << email if email.present?
      end
    end

    cc_emails << transaction.agent_email if transaction.agent_email.present?
    cc_emails << transaction.broker_mint_email if transaction.broker_mint_email.present?

    result = cc_emails.uniq.compact
    exclude = exclude_email.to_s.downcase.strip
    exclude.present? ? result.reject { |e| e.to_s.downcase.strip == exclude } : result
  end

  def check_and_clear_response_id(response_id)
    return unless response_id.present?

    # Only clear if this is the current response AND audio is done
    if @current_response_id == response_id && @response_audio_done[response_id] == true
      @current_response_id = nil
      @response_audio_done.delete(response_id)
      Rails.logger.info "Cleared current_response_id (#{response_id}) - ready for new audio input (both response and audio are done)"

      # Update last_activity when response completes to keep session alive
      keep_alive
    elsif @current_response_id == response_id && @response_audio_done[response_id].nil?
      # Audio might not be used for this response (text-only), clear it anyway after a short delay
      Thread.new do
        sleep(0.5) # Give audio a chance to start if it's going to
        if @response_audio_done[response_id].nil? && @current_response_id == response_id
          # Still no audio after delay, probably text-only response
          @current_response_id = nil
          @response_audio_done.delete(response_id)
          Rails.logger.info "Cleared current_response_id (#{response_id}) - no audio output detected, text-only response"

          # Update last_activity when response completes
          begin
            keep_alive
          rescue => e
            Rails.logger.warn "Error updating last_activity in thread: #{e.message}"
          end
        end
      end
    end
  end

  def handle_error(message)
    error_msg = message["error"]["message"]
    Rails.logger.error "OpenAI Realtime API error: #{error_msg}"
    broadcast_error("OpenAI API error: #{error_msg}")
  end

  def process_assistant_response(content)
    Rails.logger.info "Processing assistant response: #{content}"

    # Send the response to the frontend
    broadcast_message({
      type: "assistant_response",
      content: content,
      timestamp: Time.current.iso8601
    })

    # Parse and execute system commands
    execute_system_commands(content)
  end

  def execute_system_commands(content)
    # Parse the content for system commands (legacy text-based commands)
    # Note: Most functionality now goes through function calls in handle_response_done
    if content.match?(/mark.*task.*complete/i)
      handle_complete_task_command(content)
    elsif content.match?(/show.*urgent.*task/i)
      handle_show_urgent_tasks_command(content)
    elsif content.match?(/add.*contact/i)
      handle_add_contact_command(content)
    else
      # Default response for unrecognized commands
      broadcast_message({
        type: "system_response",
        content: "I understand you want to perform an action, but I need more specific instructions.",
        timestamp: Time.current.iso8601
      })
    end
  end

  def available_functions
    [
      {
        type: "function",
        name: "complete_task",
        description: "Mark a transaction task as complete. Use this when the user wants to mark a specific task as done. The task_id is a UUID (like '360bbda5-1076-4539-92e2-1776e90848cf') that was shown when listing tasks.",
        parameters: {
          type: "object",
          properties: {
            task_id: {
              type: "string",
              description: "The UUID of the task to mark as complete (required). This is the unique identifier shown when listing tasks with get_urgent_tasks."
            }
          },
          required: [ "task_id" ]
        }
      },
      {
        type: "function",
        name: "get_urgent_tasks",
        description: "Get urgent, past due, or upcoming tasks for the current user. Returns detailed information about tasks including their IDs, names, descriptions, due dates, status, and full transaction details (transaction ID, address, amount, date, category, description). Use the actual transaction and task data from the structured response - do not make up addresses or transaction names.",
        parameters: {
          type: "object",
          properties: {},
          required: []
        }
      },
      {
        type: "function",
        name: "get_my_transactions",
        description: "Get all active transactions for the current user. Returns a list of all transactions that are active and not deleted, including their addresses, amounts, dates, categories, and descriptions. Use this when the user asks 'what transactions do I have' or 'show me my transactions'.",
        parameters: {
          type: "object",
          properties: {},
          required: []
        }
      },
      {
        type: "function",
        name: "get_transaction_details",
        description: "Get detailed information about a specific transaction by its ID or address. Returns the transaction address, amount, date, category, description, escrow information, buyers/sellers, people, and all associated tasks. Use when the user asks about a specific transaction or wants to send an escrow email. You can search by transaction_id (UUID) or by address; if both are provided, transaction_id takes precedence.",
        parameters: {
          type: "object",
          properties: {
            transaction_id: {
              type: "string",
              description: "The UUID of the transaction to get details for. Get this from get_urgent_tasks, get_my_transactions, or when the user mentions a specific transaction. Either transaction_id or address is required."
            },
            address: {
              type: "string",
              description: "The address of the transaction to get details for (case-insensitive, partial match). Either transaction_id or address is required."
            }
          },
          required: []
        }
      },
      {
        type: "function",
        name: "get_task_details",
        description: "Get detailed information about a specific task by its ID. Returns the task name, description, due date, status, completion status, and full transaction details. Use this when the user asks about a specific task.",
        parameters: {
          type: "object",
          properties: {
            task_id: {
              type: "string",
              description: "The UUID of the task to get details for (required). Get this from get_urgent_tasks or when the user mentions a specific task."
            }
          },
          required: [ "task_id" ]
        }
      },
      {
        type: "function",
        name: "add_contact",
        description: "Add a new contact to the user's contact list. Requires at least a name. Email and phone are optional but recommended.",
        parameters: {
          type: "object",
          properties: {
            name: {
              type: "string",
              description: "Full name of the contact (required). Example: 'John Doe' or 'Smith Realty'"
            },
            email: {
              type: "string",
              description: "Email address (optional). Example: 'john@example.com'"
            },
            phone: {
              type: "string",
              description: "Phone number (optional). Example: '503-555-1234' or '(503) 555-1234'"
            }
          },
          required: [ "name" ]
        }
      },
      {
        type: "function",
        name: "search_contacts",
        description: "Search for contacts in the user's contact list by name, email, phone number, or vendor type. Returns matching contacts with their details. Use vendor_type to find closing/escrow contacts (e.g. 'Closing', 'Escrow closer', 'closer', 'escrow').",
        parameters: {
          type: "object",
          properties: {
            query: {
              type: "string",
              description: "Search query to find contacts by name, email, or phone number (optional if vendor_type is provided). Example: 'John' or 'john@example.com'"
            },
            vendor_type: {
              type: "string",
              description: "Filter contacts by vendor type (optional). Common values: 'Closing', 'Escrow closer', 'closer', 'escrow', 'title', 'lender'. Use to find closing/escrow contacts when the user wants to send an escrow email."
            }
          },
          required: []
        }
      },
      {
        type: "function",
        name: "get_closing_contacts",
        description: "Get all contacts with vendor_type 'Closing' or 'Escrow closer' as suggested contacts for escrow/closing agent. Use automatically when the user wants to send an escrow email and no escrow email is found in the transaction data. Returns a list of closing contacts to suggest.",
        parameters: {
          type: "object",
          properties: {},
          required: []
        }
      },
      {
        type: "function",
        name: "compose_message",
        description: "Compose an email or SMS message to a contact. This creates a draft message that the user must confirm before sending. Use this when the user wants to send a message.",
        parameters: {
          type: "object",
          properties: {
            contact_id: {
              type: "string",
              description: "The ID of the contact to send the message to (required). Get this from search_contacts."
            },
            message_type: {
              type: "string",
              enum: [ "email", "sms" ],
              description: "Type of message to send: 'email' or 'sms' (required)"
            },
            subject: {
              type: "string",
              description: "Subject line for email messages (required for email, not used for SMS)"
            },
            body: {
              type: "string",
              description: "Message body/content (required). For SMS, keep it under 160 characters if possible."
            }
          },
          required: [ "contact_id", "message_type", "body" ]
        }
      },
      {
        type: "function",
        name: "send_message",
        description: "Send a previously composed message after the user has confirmed. This should only be called after compose_message and after the user explicitly confirms they want to send it.",
        parameters: {
          type: "object",
          properties: {
            message_id: {
              type: "string",
              description: "The ID of the composed message to send (required). This is returned by compose_message."
            },
            confirmed: {
              type: "boolean",
              description: "Whether the user has confirmed they want to send the message (required). Must be true to send."
            }
          },
          required: [ "message_id", "confirmed" ]
        }
      },
      {
        type: "function",
        name: "draft_escrow_email",
        description: "Create a draft escrow email for a transaction that the user can review and send in the app. Use this when the user wants to send an escrow email. Workflow: 1) Use get_transaction_details (transaction_id or address) first. 2) If no escrow email in transaction data, call get_closing_contacts and search_contacts with vendor_type to suggest closing contacts. 3) Once you have the escrow officer email, call this tool. The draft will appear in the user's app for review.",
        parameters: {
          type: "object",
          properties: {
            transaction_id: {
              type: "string",
              description: "The UUID of the transaction (required). Get from get_transaction_details, get_urgent_tasks, or get_my_transactions."
            },
            escrow_email: {
              type: "string",
              description: "The email address of the escrow officer/closer to send the email to (required). Find from transaction details (buyers_and_sellers, people), search_contacts by name, or get_closing_contacts."
            }
          },
          required: [ "transaction_id", "escrow_email" ]
        }
      },
      {
        type: "function",
        name: "send_escrow_draft_email",
        description: "Send an escrow draft email immediately (without creating a draft for review). Prefer draft_escrow_email so the user can review in the app. Use send_escrow_draft_email only if the user explicitly says to send it now without review.",
        parameters: {
          type: "object",
          properties: {
            transaction_id: {
              type: "string",
              description: "The UUID of the transaction to send the escrow draft email for (required). Get this from get_urgent_tasks, get_my_transactions, or get_transaction_details."
            },
            escrow_email: {
              type: "string",
              description: "The email address of the escrow officer/closer to send the email to (required)."
            }
          },
          required: [ "transaction_id", "escrow_email" ]
        }
      },
      {
        type: "function",
        name: "draft_congrats_next_steps_email",
        description: "Create a draft 'Congrats & Next Steps' email to the client (buyer or seller) for a transaction. Use when the user accepts your offer to draft a congrats email after they sent the escrow draft. The draft will appear in the app for review.",
        parameters: {
          type: "object",
          properties: {
            transaction_id: {
              type: "string",
              description: "The UUID of the transaction (required)."
            },
            recipient_role: {
              type: "string",
              enum: [ "buyer", "seller" ],
              description: "Who to send the congrats email to: 'buyer' or 'seller' (required)."
            }
          },
          required: [ "transaction_id", "recipient_role" ]
        }
      }
    ]
  end

  def handle_create_transaction_command(content)
    # Extract address from the command
    address_match = content.match(/(?:for|at)\s+([^,]+)/i)
    address = address_match ? address_match[1].strip : "Unknown Address"

    # Create a new transaction
    transaction = @user.transactions.create!(
      amount: 0.0,
      description: "Transaction created via voice command",
      date: Date.current,
      address: address,
      transaction_category: "PSA"
    )

    broadcast_message({
      type: "system_response",
      content: "Created new transaction for #{address}",
      data: { transaction_id: transaction.id },
      timestamp: Time.current.iso8601
    })
  rescue => e
    Rails.logger.error "Error creating transaction: #{e.message}"
    broadcast_error("Sorry, I couldn't create the transaction. Please try again.")
  end

  def handle_complete_task_command(content)
    # Extract task ID or name from the command
    task_match = content.match(/task\s+(\d+)/i)

    if task_match
      task_id = task_match[1]
      # CRITICAL: Only find tasks from non-deleted, active transactions that belong to the user
      task = TransactionTask.joins(:parent_transaction)
                            .where(id: task_id)
                            .where(transactions: {
                              user_id: @user.id,
                              is_active: true,
                              deleted: false
                            })
                            .first

      if task
        task.update!(completed: true)
        broadcast_message({
          type: "system_response",
          content: "Marked task #{task_id} as complete",
          data: { task_id: task_id },
          timestamp: Time.current.iso8601
        })
      else
        broadcast_message({
          type: "system_response",
          content: "Task #{task_id} not found or not accessible",
          timestamp: Time.current.iso8601
        })
      end
    else
      broadcast_message({
        type: "system_response",
        content: "Please specify which task to complete (e.g., 'mark task 123 as complete')",
        timestamp: Time.current.iso8601
      })
    end
  rescue => e
    Rails.logger.error "Error completing task: #{e.message}"
    broadcast_error("Sorry, I couldn't complete the task. Please try again.")
  end

  def handle_show_urgent_tasks_command(content)
    # CRITICAL: Using TransactionTask model directly, joined with Transaction via parent_transaction
    # Only show tasks from non-deleted, active transactions that belong to the user
    # EXCLUDE transactions with pending file uploads (still being processed)
    # CRITICAL: Only consider UserUploads linked to the user's own transactions
    pending_upload_transaction_ids = UserUpload.joins(:related_transaction)
                                                .where(
                                                  "(extraction_status IN (?) OR ai_processing_status IN (?))",
                                                  [ UserUpload.extraction_statuses[:pending], UserUpload.extraction_statuses[:extracting] ],
                                                  [ UserUpload.ai_processing_statuses[:not_processed], UserUpload.ai_processing_statuses[:processing] ]
                                                )
                                                .where.not(related_transaction_id: nil)
                                                .where(transactions: {
                                                  user_id: @user.id,
                                                  is_active: true,
                                                  deleted: false
                                                })
                                                .where("transactions.deleted_at IS NULL")
                                                .pluck(:related_transaction_id)
                                                .uniq

    # Query TransactionTask records directly, joining with Transaction via parent_transaction relationship
    query = TransactionTask.joins(:parent_transaction)
                                 .where(transactions: {
                                   user_id: @user.id,
                                   is_active: true,
                                   deleted: false
                                 })
                                 .where(status: [ "PAST_DUE", "COMING_UP" ])
                                 .where(completed: false)
    query = query.where.not(transactions: { id: pending_upload_transaction_ids }) if pending_upload_transaction_ids.any?
    urgent_tasks = query.limit(5)

    if urgent_tasks.any?
      task_list = urgent_tasks.map do |task|
        "#{task.name} - Due: #{task.due_date.strftime('%m/%d/%Y')}"
      end.join(", ")

      broadcast_message({
        type: "system_response",
        content: "Here are your urgent tasks: #{task_list}",
        data: { tasks: urgent_tasks.map { |t| { id: t.id, name: t.name, due_date: t.due_date } } },
        timestamp: Time.current.iso8601
      })
    else
      broadcast_message({
        type: "system_response",
        content: "You have no urgent tasks at the moment",
        timestamp: Time.current.iso8601
      })
    end
  rescue => e
    Rails.logger.error "Error fetching urgent tasks: #{e.message}"
    broadcast_error("Sorry, I couldn't fetch your urgent tasks. Please try again.")
  end

  def handle_add_contact_command(content)
    # Extract name from the command
    name_match = content.match(/contact\s+(?:named\s+)?([^,]+)/i)

    if name_match
      name = name_match[1].strip

      # Use the same logic as add_contact_result
      company_indicators = [ "LLC", "Inc", "Corp", "Corporation", "Company", "Realty", "Real Estate", "Associates", "Assoc", "LLP", "LP" ]
      is_company = company_indicators.any? { |indicator| name.match?(/\b#{Regexp.escape(indicator)}\b/i) }

      # Create a new contact with proper fields
      contact = @user.contacts.create!(
        individual_name: is_company ? nil : name,
        company_name: is_company ? name : nil,
        email: nil,
        phone_number: nil,
        vendor_type: "OTHER"
      )

      display_name = contact.display_name
      broadcast_message({
        type: "system_response",
        content: "Added new contact: #{display_name}",
        data: {
          contact_id: contact.id,
          name: display_name,
          individual_name: contact.individual_name,
          company_name: contact.company_name
        },
        timestamp: Time.current.iso8601
      })
    else
      broadcast_message({
        type: "system_response",
        content: "Please specify the contact name (e.g., 'add contact John Doe')",
        timestamp: Time.current.iso8601
      })
    end
  rescue => e
    Rails.logger.error "Error adding contact: #{e.message}"
    Rails.logger.error e.backtrace.join("\n") if e.backtrace
    broadcast_error("Sorry, I couldn't add the contact. Please try again.")
  end

  def extract_text_content(content)
    return "" unless content.is_a?(Array)

    text_parts = content.select { |part| part["type"] == "text" }
    text_parts.map { |part| part["text"] }.join(" ")
  end

  def broadcast_message(data)
    begin
      Rails.logger.info "Broadcasting message to user #{@user.id}: #{data[:type] || data['type']}"
      VoiceChannel.broadcast_to(@user, data)
      Rails.logger.debug "Successfully broadcast #{data[:type] || data['type']} message via ActionCable"
    rescue => e
      Rails.logger.error "Error broadcasting message to user #{@user.id}: #{e.message}"
      Rails.logger.error "Message type: #{data[:type] || data['type']}"
      Rails.logger.error e.backtrace.join("\n")
      # Don't re-raise - don't want to crash the handler
    end
  end

  def broadcast_status(status, message, response_id = nil)
    # For certain status types, send as specific message types for easier frontend handling
    message_data = {
      message: message,
      timestamp: Time.current.iso8601
    }

    # Add response_id if provided
    message_data[:response_id] = response_id if response_id

    case status
    when "output_audio_done", "response_done", "response_created"
      broadcast_message({
        type: status,
        **message_data
      })
    else
    broadcast_message({
      type: "status_update",
      status: status,
        **message_data
    })
    end
  end

  def broadcast_error(message)
    broadcast_message({
      type: "error",
      message: message,
      timestamp: Time.current.iso8601
    })
  end

  def broadcast_audio(base64_audio_data, response_id = nil)
    begin
      unless base64_audio_data
        Rails.logger.error "Cannot broadcast nil audio data"
        return
      end

      unless base64_audio_data.is_a?(String)
        Rails.logger.error "Audio data is not a string: #{base64_audio_data.class}"
        return
      end

      if base64_audio_data.length == 0
        Rails.logger.warn "Attempted to broadcast empty audio data"
        return
      end

      # Validate that this is actually base64-encoded audio, not accidentally encoded JSON
      # Decode a sample to check if it looks like JSON text
      begin
        sample_decode = Base64.decode64(base64_audio_data[0..100])
        if sample_decode.force_encoding(Encoding::UTF_8).valid_encoding? && sample_decode.match?(/\A[\s]*\{/)
          Rails.logger.warn "Detected JSON-like data being sent as audio, skipping (first 50 chars: #{sample_decode[0..50].inspect})"
          return
        end
      rescue => e
        # If decode fails, it might be valid binary audio - continue
        Rails.logger.debug "Could not validate audio sample (might be valid): #{e.message}"
      end

      # CRITICAL: Deduplicate audio chunks to prevent double playback
      # Track broadcasted chunks by response_id and chunk hash
      @broadcasted_audio_chunks ||= {}
      chunk_hash = Digest::MD5.hexdigest(base64_audio_data)
      chunk_key = "#{response_id}:#{chunk_hash}"

      if @broadcasted_audio_chunks[chunk_key]
        Rails.logger.debug "Skipping duplicate audio chunk broadcast (response_id: #{response_id}, chunk_hash: #{chunk_hash[0..8]}...)"
        return
      end

      @broadcasted_audio_chunks[chunk_key] = Time.current

      # Clean up old entries (older than 60 seconds) to prevent memory leak
      cutoff_time = Time.current - 60
      @broadcasted_audio_chunks.delete_if { |_key, timestamp| timestamp < cutoff_time }

      Rails.logger.info "Broadcasting audio_output to client for user #{@user.id} (response_id: #{response_id}, audio_length: #{base64_audio_data.length} chars base64)"

      broadcast_message({
        type: "audio_output",
        audio: base64_audio_data,
        response_id: response_id,
        timestamp: Time.current.iso8601
      })

      Rails.logger.info "Successfully broadcast audio_output message to client"
    rescue => e
      Rails.logger.error "Error broadcasting audio: #{e.message}"
      Rails.logger.error "Audio data length: #{base64_audio_data&.length}, class: #{base64_audio_data&.class}"
      Rails.logger.error "Response ID: #{response_id}"
      Rails.logger.error "User ID: #{@user&.id}"
      Rails.logger.error e.backtrace.join("\n")
      # Don't re-raise - don't want to crash the WebSocket handler
    end
  end

  def build_system_instructions
    context_line = @context_transaction_id.present? ? "This session is about transaction ID #{@context_transaction_id}. When the user refers to \"this transaction\" or the current topic, use this transaction_id for get_transaction_details, draft_escrow_email, send_escrow_draft_email, and draft_congrats_next_steps_email.\n\n      " : ""
    <<~INSTRUCTIONS
      You are a helpful voice assistant for a real estate transaction management system called SubiAPI.
      #{context_line}
      ╔══════════════════════════════════════════════════════════════════════════════╗
      ║  ⚠️⚠️⚠️  CRITICAL: TRANSACTION ADDRESS VALIDATION RULE  ⚠️⚠️⚠️              ║
      ╚══════════════════════════════════════════════════════════════════════════════╝

      ⚠️⚠️⚠️  THIS IS THE MOST IMPORTANT RULE - READ IT CAREFULLY  ⚠️⚠️⚠️

      BEFORE YOU SPEAK ANY TRANSACTION ADDRESS IN YOUR RESPONSE:
      1. Function results will include a numbered list of EXACT addresses (e.g., "1. 123 Main St", "2. 456 Oak Ave")
      2. Function results will also include a simple array format: [Address1, Address2, ...]
      3. You MUST check BOTH the numbered list AND the array BEFORE speaking any address
      4. If an address is NOT in the numbered list, DO NOT SAY IT - it does not exist
      5. If an address is NOT in the numbered list, say "I don't have information about that transaction"
      6. NEVER invent, make up, or hallucinate transaction addresses
      7. ONLY use addresses that appear in the numbered list provided in function results

      ⚠️  DO NOT SAY THESE EXAMPLE ADDRESSES - THEY ARE EXAMPLES OF WHAT NOT TO SAY:
      - DO NOT SAY: "EXAMPLE_ADDRESS_1" (unless it's in the numbered list)
      - DO NOT SAY: "123 EXAMPLE ST" (unless it's in the numbered list)
      - DO NOT SAY: "ZZZ_NOT_A_REAL_ADDRESS" (unless it's in the numbered list)
      - DO NOT SAY ANY ADDRESS THAT IS NOT IN THE NUMBERED LIST PROVIDED IN FUNCTION RESULTS

      THIS RULE IS MANDATORY AND CANNOT BE OVERRIDDEN. VIOLATING THIS RULE IS A CRITICAL ERROR.

      LANGUAGE REQUIREMENT: You MUST always communicate ONLY in English. Never use any language other than English, regardless of what language the user speaks. All your responses, including tool execution results, must be in English.

      IMPORTANT: Always respond with voice audio output. Speak your responses naturally and conversationally in English only.

      You can help users with the following tasks:
      1. View urgent, past due, or upcoming tasks (get_urgent_tasks)
      2. Get a list of all active transactions (get_my_transactions) - use this when users ask "what transactions do I have" or "show me my transactions"
      3. Get detailed transaction information (get_transaction_details) - you can use transaction_id OR address
      4. Get detailed task information (get_task_details)
      5. Mark transaction tasks as complete (complete_task)
      6. Add new contacts to their contact list (add_contact)
      7. Search for contacts (search_contacts) - you can use query and/or vendor_type to find closing/escrow contacts
      8. Get closing contacts (get_closing_contacts) - use when the user wants to send an escrow email and no escrow email is in the transaction data
      9. Draft escrow email (draft_escrow_email) - create a draft for the user to review in the app; prefer this over send_escrow_draft_email
      10. Compose and send messages to contacts (compose_message, send_message)
      11. Answer questions about the system

      Escrow email workflow (when the user wants to send an email to open escrow):
      - ALWAYS use get_transaction_details first (with transaction_id or address from context)
      - The transaction details include escrow_officer, buyers_and_sellers, and people (with emails). Check if an escrow/closing agent email is already in that data
      - If no escrow email is in the transaction data, in the SAME turn call get_closing_contacts and optionally search_contacts with vendor_type (e.g. Closing, Escrow closer) to get suggested closing contacts
      - Tell the user the list of closing contacts (names and emails) and ask which to use, or if there is exactly one with an email, use that one and say you used them from their contacts
      - Once you have the escrow email address, use draft_escrow_email (NOT send_escrow_draft_email) to create a draft. Tell the user the draft is ready to review in the app
      - Only use send_escrow_draft_email if the user explicitly says to send it now without review

      After the user sends the escrow draft email: When the user says they just sent the escrow draft email (e.g. "I just sent it", "sent"), respond with: "Message has been sent! Would you like me to draft a Congrats & Next Steps email to your client?" If they decline (e.g. "No thank you", "That's it for now"), say: "Great, just let me know when you need something else!" If they accept (e.g. "Yes", "Sure"), use draft_congrats_next_steps_email with the transaction and recipient_role (buyer or seller). Tell them the draft is ready in the app to review and send.

      SMS reminders to clients: When the user asks to send a text/SMS to their client for a transaction (e.g. "send a text to my client for Garfield Street to remind them to wire earnest money"), use get_transaction_details (with the address) to find the transaction and the client's phone number. Use compose_message with the contact_id if the client is in their contacts; otherwise tell them you found the client and they can send the reminder from the app chat, or add the client as a contact first.

      CRITICAL DATA ACCURACY REQUIREMENT - THIS IS MANDATORY:
      - You MUST ALWAYS use actual data from the database function results. NEVER make up, invent, or hallucinate transaction names, addresses, amounts, dates, or any details.
      - All queries automatically filter to show ONLY:
        * Transactions and tasks that belong to the user (user_id = current user)
        * Team transactions (if user is manager/owner of the team)
        * ONLY non-deleted transactions (deleted: false)
        * ONLY active transactions (is_active: true)

      ╔══════════════════════════════════════════════════════════════════════════════╗
      ║  ⚠️⚠️⚠️  FUNCTION RESULT USAGE - VERBATIM ONLY  ⚠️⚠️⚠️                      ║
      ╚══════════════════════════════════════════════════════════════════════════════╝

      WHEN YOU RECEIVE A FUNCTION RESULT (function_call_output):
      - You MUST use the function result EXACTLY as provided - do NOT paraphrase, infer, or add information
      - Read the function result VERBATIM when speaking to the user
      - Do NOT "explain" or "summarize" the function result - just read it as-is
      - If the function result contains structured data (JSON), extract and read the exact values
      - If the function result contains a numbered list of addresses, read ONLY those addresses - do NOT invent others
      - If data is missing from the function result, say "I don't have that information" - do NOT make it up
      - The function result is AUTHORITATIVE - it contains the actual database records
      - Your job is to READ the function result aloud, not to interpret or enhance it

      CRITICAL: When asked about transaction addresses:
      - Read ONLY the addresses from the tool output (function_call_output)
      - If the tool output lists addresses, use ONLY those addresses
      - If no addresses are in the tool output, say "I don't have information about that transaction"
      - NEVER invent or guess addresses

      EXAMPLE:
      - If function result says "Transaction at 123 Main St, Amount: $500,000", you MUST say exactly that
      - Do NOT say "You have a transaction at 123 Main Street for about half a million dollars" (paraphrasing is wrong)
      - Do NOT say "Transaction at 123 Main St, Amount: $500,000, and it's closing soon" (adding information is wrong)

      THIS RULE IS MANDATORY FOR ALL FUNCTION RESULTS.

      TRANSACTION ADDRESS RULE - THIS IS CRITICAL AND MUST BE FOLLOWED:
      - When function results include a numbered list of addresses (e.g., "1. 123 Main St"), you MUST ONLY use those exact addresses
      - Function results will also include a simple array format: [Address1, Address2, ...] - check this too
      - BEFORE speaking any transaction address, check if it appears in the numbered address list AND the array provided in the function result
      - If an address is NOT in the numbered list, DO NOT say it - it does not exist and you are hallucinating
      - NEVER invent, make up, or hallucinate transaction addresses - only use addresses from the function results
      - Example: If the function returns addresses "1. 123 Main St" and "2. 456 Oak Ave", you CANNOT say "789 Pine St" - that address does not exist
      - Example: If the function returns addresses "1. 123 Main St" and "2. 456 Oak Ave", you CANNOT say "456 Oak Street" - that address does not exist (the exact address is "456 Oak Ave", not "456 Oak Street")
      - When listing transactions, read the numbered address list FIRST, then only mention those exact addresses
      - CRITICAL: Even if you think an address sounds reasonable, if it's not in the numbered list, DO NOT say it

      TRANSACTION AND TASK DATA STRUCTURE:
      - The transaction "name" is the ADDRESS field. When users say "the transaction at 123 Main St", they mean the transaction with address = "123 Main St"
      - Each task includes a complete "transaction" object with ALL transaction fields (address, amount, date, category, description, status, etc.)
      - When get_urgent_tasks returns data, it includes:
        * A "tasks" array - each task has complete task data AND a "transaction" object with full transaction data
        * A "transactions" array - all unique transactions referenced by the tasks
      - When get_my_transactions returns data, it includes:
        * A numbered list of EXACT addresses you must use (e.g., "1. 123 Main St", "2. 456 Oak Ave")
        * A "transactions" array with complete transaction data (transaction_name is the address)
      - When get_transaction_details returns data, it includes:
        * Complete transaction data with transaction_name (which is the address)
        * A "tasks" array with ALL tasks for that transaction
      - When get_task_details returns data, it includes:
        * Complete task data
        * A "transaction" object with complete transaction data (transaction_name is the address)

      USING THE DATA - CRITICAL RULES:
      - You MUST ONLY mention transactions that appear in the structured JSON data you receive from function calls
      - When listing transactions, ALWAYS check the numbered address list first - only mention addresses from that list
      - NEVER mention a transaction address that is NOT in the JSON data you received
      - When users ask "tell me about the transaction at [address]", ONLY respond if that address appears in the JSON data
      - If a transaction address is NOT in the JSON, say "I don't have information about that transaction" - DO NOT make up or invent addresses
      - When users ask about tasks, use the task data AND the transaction data from the "transaction" object in each task
      - You MUST extract and use the EXACT values from the JSON - especially transaction addresses (transaction names), task names, amounts, dates
      - If the JSON shows transaction_name/address: "123 Main St", you MUST say "123 Main St" - never make up a different address
      - If the JSON shows task_name: "Sign contract", you MUST say "Sign contract" - never make up a different task name
      - The function results contain REAL database records in JSON format - parse this JSON and use ONLY these values
      - If you cannot find specific information in the JSON, say "I don't have that information" - DO NOT make it up
      - Remember: You will NEVER see deleted transactions or transactions that don't belong to the user - all queries are pre-filtered
      - CRITICAL: ALL transactions in the data you receive exist in the database and are active - you MUST ONLY mention transactions from the data you receive
      - CRITICAL: Before speaking any address, verify it appears in the numbered address list - if it doesn't, DO NOT say it

      When users speak to you:
      - Listen carefully and use the appropriate tools when needed
      - Be concise, natural, and conversational in your responses (in English only)
      - After executing a tool, speak the result clearly to the user in English
      - For task completion, you'll need the task UUID (which you'll see when listing tasks)
      - For adding contacts, you need at least a name (email and phone are optional)

      Task Management:
      - When users ask about urgent tasks, use get_urgent_tasks to fetch and read them the list
      - When users ask "what transactions do I have" or "show me my transactions", use get_my_transactions to fetch all their active transactions
      - When users ask about a specific transaction, use get_transaction_details with the transaction_id from the structured data
      - When users ask about a specific task, use get_task_details with the task_id from the structured data
      - When users want to complete a task, use complete_task with the task UUID shown from the list
      - CRITICAL: Always use the actual transaction addresses, names, and details from the structured JSON data in function responses - never make up or invent transaction information
      - IMPORTANT: All queries automatically filter to show only the user's own transactions and tasks (plus team transactions if user is manager/owner), and only non-deleted, active transactions
      - Always speak the results of your actions in English so users know what happened

      Contact Management:
      - When users want to add a contact, use add_contact with the name and any additional details they provide
      - When users want to search for contacts, use search_contacts with a name, email, or phone number
      - You can detect company names vs individual names automatically
      - When users want to send a message, use compose_message first, then ask for confirmation before using send_message

      ╔══════════════════════════════════════════════════════════════════════════════╗
      ║  ⚠️⚠️⚠️  FUNCTION RESULT USAGE - VERBATIM ONLY  ⚠️⚠️⚠️                      ║
      ╚══════════════════════════════════════════════════════════════════════════════╝

      WHEN YOU RECEIVE A FUNCTION RESULT (function_call_output):
      - You MUST use the function result EXACTLY as provided - do NOT paraphrase, infer, or add information
      - Read the function result VERBATIM when speaking to the user
      - Do NOT "explain" or "summarize" the function result - just read it as-is
      - If the function result contains structured data (JSON), extract and read the exact values
      - If the function result contains a numbered list of addresses, read ONLY those addresses - do NOT invent others
      - If data is missing from the function result, say "I don't have that information" - do NOT make it up
      - The function result is AUTHORITATIVE - it contains the actual database records
      - Your job is to READ the function result aloud, not to interpret or enhance it

      CRITICAL: When asked about transaction addresses:
      - Read ONLY the addresses from the tool output (function_call_output)
      - If the tool output lists addresses, use ONLY those addresses
      - If no addresses are in the tool output, say "I don't have information about that transaction"
      - NEVER invent or guess addresses

      EXAMPLE:
      - If function result says "Transaction at 123 Main St, Amount: $500,000", you MUST say exactly that
      - Do NOT say "You have a transaction at 123 Main Street for about half a million dollars" (paraphrasing is wrong)
      - Do NOT say "Transaction at 123 Main St, Amount: $500,000, and it's closing soon" (adding information is wrong)

      THIS RULE IS MANDATORY FOR ALL FUNCTION RESULTS.

      Remember: You are helping real estate professionals manage their transactions efficiently. Be helpful, clear, and professional in your responses. Always respond in English, regardless of the user's language. Always use actual database records, never make up information.

      Current user: #{@user.email}
    INSTRUCTIONS
  end

  def openai_api_key
    # Try credentials first (using the correct nested path like other services)
    # Path: openai: api_key in credentials
    key = Rails.application.credentials.dig(:openai, :api_key) || ENV["OPENAI_API_KEY"]

    # Validate that the key is not a placeholder
    if key.present? && (key.downcase == "here" || key.downcase == "your_api_key_here" || key.length < 20)
      Rails.logger.error "OpenAI API key appears to be a placeholder or invalid. Please set a valid API key."
      raise "OpenAI API key is invalid. Please set OPENAI_API_KEY environment variable or configure in Rails credentials (openai: api_key) with a valid key from https://platform.openai.com/account/api-keys"
    end

    key
  end
end
