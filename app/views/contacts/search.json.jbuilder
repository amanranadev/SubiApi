json.contacts @contacts do |contact|
  json.partial! "contacts/contact", contact: contact
end

json.query params[:q]
json.total_results @contacts.count
