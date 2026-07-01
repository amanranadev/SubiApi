#!/usr/bin/env ruby

# Test script to verify WebSocket connection with JWT authentication
require 'rails'
require_relative 'config/environment'
require 'jwt'
require 'websocket-client-simple'

puts "🔌 Testing WebSocket Connection with JWT Authentication"
puts "=" * 60

# Get a user and generate JWT token
user = User.first
if user.nil?
  puts "❌ No users found in database"
  exit 1
end

puts "👤 Testing with user: #{user.email}"

# Generate JWT token
payload = {
  sub: user.id,
  jti: SecureRandom.uuid,
  exp: 24.hours.from_now.to_i
}

jwt_secret = ENV['JWT_SECRET'] || Rails.application.credentials.secret_key_base
token = JWT.encode(payload, jwt_secret, 'HS256')

puts "🔑 Generated JWT token: #{token[0..50]}..."

# Test WebSocket connection
websocket_url = "ws://localhost:8080/cable?token=#{token}"
puts "🌐 WebSocket URL: #{websocket_url}"

begin
  puts "🔌 Attempting to connect to WebSocket..."

  # Create WebSocket connection
  ws = WebSocket::Client::Simple.connect(websocket_url)

  # Set up event handlers
  ws.on :open do
    puts "✅ WebSocket connection opened successfully!"
    puts "📤 Sending subscription message..."

    # Send a subscription message
    subscribe_message = {
      command: 'subscribe',
      identifier: JSON.generate({
        channel: 'VoiceChannel'
      })
    }

    ws.send(JSON.generate(subscribe_message))

    # Wait a moment then send a test voice message
    sleep(1)
    puts "📤 Sending test voice message..."

    test_voice_message = {
      command: 'message',
      identifier: JSON.generate({
        channel: 'VoiceChannel'
      }),
      data: JSON.generate({
        action: 'process_voice',
        audio: 'test_audio_data_base64_encoded'
      })
    }

    ws.send(JSON.generate(test_voice_message))
  end

  ws.on :message do |msg|
    puts "📨 Received message: #{msg.data}"
  end

  ws.on :close do |code, reason|
    puts "🔌 WebSocket connection closed: #{code} - #{reason}"
  end

  ws.on :error do |error|
    puts "❌ WebSocket error: #{error.message}"
  end

  # Keep connection alive for a few seconds
  sleep(3)

  puts "🔌 Closing connection..."
  ws.close

rescue => e
  puts "❌ Error connecting to WebSocket: #{e.message}"
  puts "💡 Make sure the Rails server is running: rails server"
end

puts "\n" + "=" * 60
puts "🎯 WebSocket connection test complete!"
puts "\n💡 If the connection worked, your frontend should be able to connect"
puts "   using the same JWT token in the WebSocket URL."
