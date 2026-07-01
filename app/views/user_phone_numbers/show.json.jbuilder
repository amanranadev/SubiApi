json.user_phone_number do
  json.id @user_phone_number.id
  json.phone_number @user_phone_number.phone_number
  json.user_id @user_phone_number.user_id
  json.created_at @user_phone_number.created_at
  json.updated_at @user_phone_number.updated_at
end
