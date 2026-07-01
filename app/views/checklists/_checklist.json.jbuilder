json.id checklist.id
json.name checklist.name
json.description checklist.description
json.taskCount checklist.checklist_tasks.size
json.isGlobal checklist.is_global
json.userId checklist.user_id
json.teamId checklist.team_id
json.createdAt checklist.created_at
json.updatedAt checklist.updated_at

# Include tasks array
json.tasks checklist.checklist_tasks do |task|
  json.id task.id
  json.name task.name
  json.daysOffset task.days_offset
  json.priority task.priority
  json.position task.position
end
