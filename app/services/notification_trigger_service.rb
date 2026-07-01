class NotificationTriggerService
  def self.process_all_triggers
    Rails.logger.info "Processing all notification triggers"
    NotificationTriggerJob.perform_later
  end

  def self.process_trigger_type(trigger_type)
    Rails.logger.info "Processing notification triggers for type: #{trigger_type}"
    NotificationTriggerJob.perform_later(trigger_type)
  end

  def self.process_team_triggers(team_id)
    Rails.logger.info "Processing notification triggers for team: #{team_id}"
    NotificationTriggerJob.perform_later(nil, team_id)
  end

  def self.process_past_due_task_notifications
    Rails.logger.info "Processing task notifications (past due and upcoming)"
    PastDueTaskNotificationJob.perform_later
  end

  def self.create_trigger(team:, notification_type:, trigger_type:, conditions: {}, description: nil, priority: 1)
    trigger = NotificationTrigger.new(
      team: team,
      team_notification_type: notification_type,
      trigger_type: trigger_type,
      trigger_condition: conditions,
      description: description,
      priority: priority,
      is_active: true
    )

    if trigger.save
      Rails.logger.info "Created notification trigger: #{trigger.id} for team #{team.id}"
      trigger
    else
      Rails.logger.error "Failed to create notification trigger: #{trigger.errors.full_messages}"
      nil
    end
  end

  def self.update_trigger(trigger, attributes)
    if trigger.update(attributes)
      Rails.logger.info "Updated notification trigger: #{trigger.id}"
      trigger
    else
      Rails.logger.error "Failed to update notification trigger: #{trigger.errors.full_messages}"
      nil
    end
  end

  def self.deactivate_trigger(trigger)
    trigger.update(is_active: false)
    Rails.logger.info "Deactivated notification trigger: #{trigger.id}"
  end

  def self.activate_trigger(trigger)
    trigger.update(is_active: true)
    Rails.logger.info "Activated notification trigger: #{trigger.id}"
  end

  def self.get_trigger_stats(team_id = nil)
    scope = NotificationTrigger.all
    scope = scope.where(team_id: team_id) if team_id.present?

    {
      total: scope.count,
      active: scope.where(is_active: true).count,
      inactive: scope.where(is_active: false).count,
      by_type: scope.group(:trigger_type).count,
      by_priority: scope.group(:priority).count
    }
  end

  def self.validate_trigger_conditions(trigger_type, conditions)
    case trigger_type
    when "transaction_due_date"
      validate_due_date_conditions(conditions)
    when "task_completion"
      validate_completion_conditions(conditions)
    when "document_upload"
      validate_upload_conditions(conditions)
    when "team_activity"
      validate_activity_conditions(conditions)
    else
      { valid: false, errors: [ "Unknown trigger type: #{trigger_type}" ] }
    end
  end

  private

  def self.validate_due_date_conditions(conditions)
    errors = []

    if conditions["days_ahead"].present?
      days = conditions["days_ahead"].to_i
      if days < 1 || days > 30
        errors << "Days ahead must be between 1 and 30"
      end
    end

    { valid: errors.empty?, errors: errors }
  end

  def self.validate_completion_conditions(conditions)
    errors = []

    if conditions["hours_since"].present?
      hours = conditions["hours_since"].to_i
      if hours < 1 || hours > 168 # 1 week
        errors << "Hours since must be between 1 and 168"
      end
    end

    { valid: errors.empty?, errors: errors }
  end

  def self.validate_upload_conditions(conditions)
    errors = []

    if conditions["hours_since"].present?
      hours = conditions["hours_since"].to_i
      if hours < 1 || hours > 168 # 1 week
        errors << "Hours since must be between 1 and 168"
      end
    end

    { valid: errors.empty?, errors: errors }
  end

  def self.validate_activity_conditions(conditions)
    errors = []

    if conditions["hours_since"].present?
      hours = conditions["hours_since"].to_i
      if hours < 1 || hours > 168 # 1 week
        errors << "Hours since must be between 1 and 168"
      end
    end

    { valid: errors.empty?, errors: errors }
  end
end
