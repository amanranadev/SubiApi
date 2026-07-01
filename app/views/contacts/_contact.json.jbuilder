json.extract! contact, :id, :vendor_type, :company_name, :individual_name, :phone_number, :email, :website, :license, :notes, :is_favorite, :external_id, :external_provider, :created_at, :updated_at

json.display_name contact.display_name
json.full_name contact.full_name
json.is_imported contact.is_imported?
json.provider_display_name contact.provider_display_name

json.user do
  json.extract! contact.user, :id, :email, :name
end
