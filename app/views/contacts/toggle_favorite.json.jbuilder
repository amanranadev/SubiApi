json.contact do
  json.partial! "contacts/contact", contact: @contact
end

json.message "Favorite status updated successfully"
