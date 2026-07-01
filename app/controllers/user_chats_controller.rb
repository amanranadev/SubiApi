class UserChatsController < ApplicationController
  before_action :set_user_chat, only: [ :show, :update, :destroy, :send_message ]

  # GET /user_chats
  def index
    @user_chats = current_user.user_chats.active.recent
    render :index, formats: :json
  end

  # GET /user_chats/:id
  def show
    render :show, formats: :json
  end

  # POST /user_chats
  def create
    chat_params = params[:user_chat].present? ? user_chat_params : params.permit(:title, :status).to_h.symbolize_keys
    chat_params[:status] = (chat_params[:status] || "active").to_s
    @user_chat = current_user.user_chats.new(chat_params)
    @user_chat.context_transaction_id = params[:transaction_id] if params[:transaction_id].present?

    if @user_chat.save
      # If there's an initial message, add it to the chat
      if params[:initial_message].present?
        @user_chat.add_message("user", params[:initial_message])

        OpenAiChatJob.perform_later(@user_chat.id, params[:initial_message])
      end

      render :create, formats: :json, status: :created
    else
      render json: { errors: @user_chat.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # PUT /user_chats/:id
  def update
    if @user_chat.update(user_chat_params)
      # If there's a new message, add it to the chat
      if params[:new_message].present?
        @user_chat.add_message("user", params[:new_message])

        OpenAiChatJob.perform_later(@user_chat.id, params[:new_message])
      end

      render :update, formats: :json
    else
      render json: { errors: @user_chat.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # POST /user_chats/:id/messages
  def send_message
    message = params[:message]

    if message.blank?
      return render json: { error: "Message cannot be blank" }, status: :bad_request
    end

    @user_chat.add_message("user", message)

    OpenAiChatJob.perform_later(@user_chat.id, message)

    render json: {
      message: "Message sent successfully",
      chat: {
        id: @user_chat.id,
        last_message: @user_chat.last_message,
        message_count: @user_chat.message_count
      }
    }, status: :ok
  end

  # DELETE /user_chats/:id
  def destroy
    @user_chat.soft_delete!
    render json: { message: "Chat deleted successfully" }, status: :ok
  end

  private

  def set_user_chat
    @user_chat = current_user.user_chats.find(params[:id])
  end

  def user_chat_params
    params.require(:user_chat).permit(:title, :status)
  end
end
