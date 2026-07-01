class VoiceController < ApplicationController
  before_action :authenticate_user!

  # GET /voice/status
  def status
    connection_health = VoiceService.verify_connection_health(current_user.id)

    render json: {
      status: "ready",
      user_id: current_user.id,
      websocket_url: voice_websocket_url,
      connection: {
        active: connection_health[:healthy],
        reason: connection_health[:reason]
      },
      supported_commands: [
        "Create a new transaction for [address]",
        "Mark task [id] as complete",
        "Show me urgent tasks",
        "Add a new contact named [name]"
      ]
    }
  end

  # POST /voice/test
  def test
    # Test endpoint to verify voice service functionality
    begin
      voice_service = VoiceService.new(current_user)

      # Test the service without actually connecting
      render json: {
        status: "success",
        message: "Voice service initialized successfully",
        user_id: current_user.id
      }
    rescue => e
      render json: {
        status: "error",
        message: e.message
      }, status: :unprocessable_entity
    end
  end

  private

  def voice_websocket_url
    protocol = request.ssl? ? "wss" : "ws"
    "#{protocol}://#{request.host_with_port}/voice_cable"
  end
end
