json.array! @form_tasks do |tt|
  transaction = tt.parent_transaction
  task_type = transaction.psa_type.present? ? "PSA" : "DEFAULT"

  json.allDay true
  json.completed tt.completed
  json.data do
    json.type task_type
    json.id tt.id.to_s
  end
  json.description tt.description || ""
  json.dueDate tt.due_date.iso8601
  json.end tt.due_date.iso8601
  json.information tt.information || ""
  json.name tt.name
  json.start tt.due_date.iso8601
  json.status tt.status || "ON_TRACK"
  json.transactionData do
    json.address transaction.address
    json.id transaction.id
    json.amount transaction.amount
    json.description transaction.description
    json.date transaction.date
    json.category transaction.transaction_category
    json.psaType transaction.psa_type
    json.closeDate transaction.close_date
    json.pendDate transaction.pend_date
    json.earnestMoney transaction.earnest_money
    json.lender transaction.lender
    json.titleCo transaction.title_co
    json.titleOfficer transaction.title_officer
    json.buyersandsellers transaction.buyers_and_sellers
    json.representing transaction.representing
    json.isActive transaction.is_active
  end
end
