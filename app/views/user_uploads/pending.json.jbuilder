json.data do
  json.array! @user_uploads, partial: "user_uploads/user_upload", as: :user_upload
end

json.pagination do
  json.page @pagy.page
  json.per_page @pagy.vars[:items]
  json.total @pagy.count
  json.total_pages @pagy.pages
  json.has_more @pagy.page < @pagy.pages
end

json.success true
