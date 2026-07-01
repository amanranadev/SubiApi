class ChecklistApplicationService
  attr_reader :transaction, :checklist, :base_date, :errors

  def initialize(transaction:, checklist:, base_date:)
    @transaction = transaction
    @checklist = checklist
    @base_date = base_date.is_a?(String) ? Date.parse(base_date) : base_date
    @errors = []
    @created_tasks = []
  end

  def apply
    return false unless valid?

    ActiveRecord::Base.transaction do
      checklist.checklist_tasks.each do |checklist_task|
        # Check if task already exists for this checklist_task in this transaction
        existing_task = transaction.transaction_tasks.find_by(checklist_task_id: checklist_task.id)

        if existing_task
          # Task already exists, skip creation
          @created_tasks << existing_task
          next
        end

        task = create_transaction_task(checklist_task)
        unless task.persisted?
          @errors << "Failed to create task '#{checklist_task.name}': #{task.errors.full_messages.join(', ')}"
          raise ActiveRecord::Rollback
        end
        @created_tasks << task
      end
    end

    @errors.empty?
  end

  def created_tasks
    @created_tasks
  end

  private

  def valid?
    if transaction.nil?
      @errors << "Transaction is required"
      return false
    end

    if checklist.nil?
      @errors << "Checklist is required"
      return false
    end

    if base_date.nil?
      @errors << "Base date is required for calculating due dates"
      return false
    end

    true
  end

  def create_transaction_task(checklist_task)
    due_date = calculate_due_date(checklist_task.days_offset)

    TransactionTask.create(
      parent_transaction: transaction,
      checklist_task: checklist_task,
      name: checklist_task.name,
      priority: checklist_task.priority,
      due_date: due_date,
      completed: false,
      transaction_task_type: :TASK
    )
  end

  def calculate_due_date(days_offset)
    base_date + days_offset.days
  end
end
