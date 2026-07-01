json.data do
  json.array! @tasks do |task|
    json.id task.id
    json.name task.name
    json.description task.description
    json.information task.information
    json.dueDate task.due_date
    json.completed task.completed
    json.status task.status
    json.type task.transaction_task_type
    json.transactionId task.transaction_id
    json.taskId task.task_id
    json.checklistTaskId task.checklist_task_id
    json.checklistId task.checklist_task&.checklist_id
    json.fromChecklist task.checklist_task_id.present?
    json.address task.parent_transaction.address
  end
end

json.pagination do
  json.page @pagy.page
  json.limit @pagy.vars[:items]
  json.total @pagy.count
  json.totalPages @pagy.pages
end

json.success true
