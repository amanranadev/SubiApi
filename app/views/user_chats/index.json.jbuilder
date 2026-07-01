json.user_chats @user_chats do |user_chat|
  json.partial! "user_chat", user_chat: user_chat
end
