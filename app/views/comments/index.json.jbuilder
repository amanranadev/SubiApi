json.array! @comments do |comment|
  json.id comment.id
  json.content comment.content
  json.user_id comment.user_id
  json.user do
    json.id comment.user.id
    json.name comment.user.name
    json.email comment.user.email
  end
  json.created_at comment.created_at
  json.updated_at comment.updated_at
end
