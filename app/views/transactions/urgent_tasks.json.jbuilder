# Group tasks by transaction
tasks_by_transaction = @urgent_tasks.group_by(&:parent_transaction)

# Calculate total counts
total_past_due_count = @urgent_tasks.count { |task| task.status == "PAST_DUE" }
total_coming_up_count = @urgent_tasks.count { |task| task.status == "COMING_UP" }

json.items tasks_by_transaction.map do |transaction, tasks|
  past_due_count = tasks.count { |task| task.status == "PAST_DUE" }
  coming_up_count = tasks.count { |task| task.status == "COMING_UP" }

  json.transactionId transaction.id
  json.transactionAddress transaction.address
  json.pastDueCount past_due_count
  json.comingUpCount coming_up_count

  json.tasks tasks do |task|
    json.id task.id
    json.taskId task.task_id
    json.name task.name
    json.description task.description
    json.information task.information
    json.dueDate task.due_date
    json.completed task.completed
    json.transactionId task.transaction_id
    json.status task.status
    json.type task.transaction_task_type
    json.address transaction.address
  end
end

json.totalPastDueCount total_past_due_count
json.totalComingUpCount total_coming_up_count
