class ChatChannel < ApplicationCable::Channel
  def subscribed
    return reject unless current_user

    stream_for current_user

    stream_from "job_progress_#{current_user.id}"

    transmit({
      type: "subscription_confirmed",
      user_id: current_user.id,
      channel: "chat",
      timestamp: Time.current
    })
  end

  def unsubscribed
    # Clean up any subscriptions if needed
  end

  def receive(data)
    case data["type"]
    when "chat_message"
      handle_chat_message(data)
    when "typing_status"
      handle_typing_status(data)
    else
      Rails.logger.warn "Unknown message type received: #{data['type']}"
    end
  end

  private

  def handle_chat_message(data)
    return unless data["message"].present?

    user_chat = current_user.user_chats.find_or_create_by(
      title: data["title"] || "New Chat"
    )

    # Add user message
    user_chat.add_message("user", data["message"])

    # Queue AI response job
    OpenAiChatJob.perform_later(user_chat.id, data["message"])

    # Broadcast the user message immediately
    broadcast_chat_update(user_chat)
  end

  def handle_typing_status(data)
    # Broadcast typing status to other users if needed
    # This could be useful for multi-user chats
  end

  def broadcast_chat_update(user_chat)
    ChatChannel.broadcast_to(
      current_user,
      {
        type: "chat_updated",
        chat_id: user_chat.id,
        messages: user_chat.messages,
        last_message: user_chat.last_message,
        updated_at: user_chat.updated_at,
        timestamp: Time.current
      }
    )
  end
end
