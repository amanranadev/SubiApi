json.data do
  json.array! @user_emails do |user_email|
    json.id user_email.id
    json.type "user_email"
    json.attributes do
      json.email user_email.email
      json.user_id user_email.user_id
      json.userId user_email.user_id
      json.created_at user_email.created_at
      json.createdAt user_email.created_at
      json.updated_at user_email.updated_at
      json.updatedAt user_email.updated_at
    end
  end
end
