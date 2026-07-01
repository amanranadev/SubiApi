class OpenAiChatJob < ActiveJob::Base
  queue_as :default

  def perform(user_chat_id, user_message)
    user_chat = UserChat.find(user_chat_id)
    user = user_chat.user

    Rails.logger.info "Processing chat message for user #{user.id} in chat #{user_chat_id}"

    begin
      broadcast_typing_status(user_chat, true)

      # Broadcast job started for streaming
      JobNotificationService.broadcast_job_started(
        self.class.name,
        job_id,
        user.id,
        {
          user_chat_id: user_chat.id,
          message: user_message
        }
      )

      chat_service = ChatService.new(user)

      # Process message with streaming support
      ai_response = chat_service.process_message_with_streaming(user_chat, user_message, job_id)

      Rails.logger.info "Successfully processed chat message for user #{user.id}"

      broadcast_typing_status(user_chat, false)
      broadcast_chat_update(user_chat)

      # Broadcast job completed
      JobNotificationService.broadcast_job_completed(
        self.class.name,
        job_id,
        user.id,
        {
          user_chat_id: user_chat.id,
          response: ai_response
        }
      )

    rescue => e
      Rails.logger.error "Error processing chat message: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")

      user_chat.add_message("assistant", "I apologize, but I encountered an error processing your message. Please try again.")

      broadcast_typing_status(user_chat, false)
      broadcast_chat_update(user_chat)

      # Broadcast job failed
      JobNotificationService.broadcast_job_failed(
        self.class.name,
        job_id,
        user.id,
        {
          user_chat_id: user_chat.id,
          error: e.message
        }
      )
    end
  end

  private

  def broadcast_chat_update(user_chat)
    Rails.logger.info "Broadcasting chat update for chat #{user_chat.id}"

    ChatChannel.broadcast_to(
      user_chat.user,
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

  def broadcast_typing_status(user_chat, is_typing)
    Rails.logger.info "Broadcasting typing status: #{is_typing} for chat #{user_chat.id}"

    ChatChannel.broadcast_to(
      user_chat.user,
      {
        type: "typing_status",
        chat_id: user_chat.id,
        is_typing: is_typing,
        timestamp: Time.current
      }
    )
  end
end
