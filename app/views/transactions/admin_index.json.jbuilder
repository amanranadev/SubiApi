# Admin view: All active transactions sorted by due date
json.transactions @transactions do |transaction|
  json.partial! "transaction", transaction: transaction
end

# Summary statistics
json.summary do
  json.totalTransactions @pagy.count
  json.activeTransactions Transaction.where(deleted: false, is_active: true).count
  json.archivedTransactions Transaction.where(deleted: false, is_active: false).count
  json.psaTransactions Transaction.where(deleted: false, transaction_category: :PSA).count
  json.listingTransactions Transaction.where(deleted: false, transaction_category: :LISTING).count
end

# Pagination metadata
json.pagination do
  json.page @pagy.page
  json.perPage @pagy.vars[:items]
  json.total @pagy.count
  json.totalPages @pagy.pages
  json.hasMore @pagy.page < @pagy.pages
end
