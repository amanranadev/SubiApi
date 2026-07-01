json.array! @connected_accounts do |connected_account|
  json.id connected_account.id
  json.provider connected_account.provider
  json.uid connected_account.uid
  json.picture connected_account.picture
  json.auth_data connected_account.auth_data
  json.created_at connected_account.created_at
  json.updated_at connected_account.updated_at
end
