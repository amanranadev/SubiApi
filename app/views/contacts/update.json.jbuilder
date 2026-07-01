json.contact do
  json.partial! "contacts/contact", contact: @contact
end

json.message "Contact updated successfully"
