json.array! @transactions do |transaction|
  json.partial! "transaction", transaction: transaction
end
