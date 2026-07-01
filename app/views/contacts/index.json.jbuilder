json.contacts @contacts do |contact|
  json.partial! "contacts/contact", contact: contact
end

json.meta do
  json.total_count @contacts.count
  json.current_page 1
  json.total_pages 1
  json.per_page @contacts.count
end
