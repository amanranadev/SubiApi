json.array! @inactive_listings do |transaction|
  json.partial! "transaction", transaction: transaction
end
