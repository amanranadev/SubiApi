json.array! @comments do |comment|
  json.id comment.id
  json.content comment.content
  json.createdAt comment.created_at
  json.updatedAt comment.updated_at
  json.userId comment.user_id
  json.userName comment.user&.name
end
