class TransactionsController < ApplicationController
  require_relative "../services/ai/ai_service"
  load_and_authorize_resource except: [ :create, :get_gemini_data, :get_form_transactions_due_dates_by_user, :get_user_transactions, :get_user_urgent_tasks, :get_transaction_tasks, :update_transaction_task, :get_all_inactive_listings, :filter, :admin_dashboard ]
  before_action :set_transaction_for_custom_actions, only: [ :get_transaction_tasks, :update_transaction_task ]

  # GET /transactions
  def index
    @transactions = @transactions.where(deleted: false)
    render :index, formats: :json
  end

  # GET /transactions/:id
  def show
    if @transaction.deleted?
      return render json: { error: "Transaction not found" }, status: :not_found
    end
    @transaction = Transaction.includes(
      { transaction_tasks: [ :checklist_task ] }
    ).find(@transaction.id)
    render :show, formats: :json
  end

  # POST /transactions
  def create
    # Process and normalize parameters first
    processed_params = transaction_params

    # Create a new transaction with the processed parameters
    @transaction = current_user.transactions.new(processed_params)
    authorize! :create, @transaction

    # Set the team based on the provided team_id or default to the user's first team
    if params[:team_id].present?
      @transaction.team = Team.find_by(id: params[:team_id])
    elsif current_user.teams.any?
      @transaction.team = current_user.teams.first
    end

    user_uploads = []
    if params[:user_upload_ids].present?
      user_uploads = current_user.user_uploads.where(id: params[:user_upload_ids])
      if user_uploads.empty?
        return render json: { errors: [ "User uploads not found or do not belong to the current user" ] }, status: :unprocessable_entity
      end

      if params[:transaction_category] == "LISTING" || params[:category] == "LISTING"
        @transaction.transaction_category = "LISTING"
      end
    elsif params[:user_upload_id].present?
      user_upload = current_user.user_uploads.find_by(id: params[:user_upload_id])
      if user_upload.nil?
        return render json: { errors: [ "User upload not found or does not belong to the current user" ] }, status: :unprocessable_entity
      end
      user_uploads = [ user_upload ]
    end

    # Set transaction category for LISTING if uploads are provided
    if user_uploads.present? && (params[:transaction_category] == "LISTING" || params[:category] == "LISTING")
      @transaction.transaction_category = "LISTING"
    end

    creation_errors = nil

    ActiveRecord::Base.transaction do
      unless @transaction.save
        creation_errors = @transaction.errors.full_messages
        raise ActiveRecord::Rollback
      end

      # Apply checklist if provided (for PSA transactions)
      if params[:checklist_id].present? && @transaction.transaction_category == "PSA"
        begin
          checklist = Checklist.accessible_by_user(current_user).find(params[:checklist_id])
          base_date = params[:base_date].present? ? Date.parse(params[:base_date]) : (@transaction.close_date || Date.current)

          service = ChecklistApplicationService.new(
            transaction: @transaction,
            checklist: checklist,
            base_date: base_date
          )

          unless service.apply
            Rails.logger.warn "Failed to apply checklist #{params[:checklist_id]} to transaction #{@transaction.id}: #{service.errors.join(', ')}"
          end
        rescue ActiveRecord::RecordNotFound
          Rails.logger.warn "Checklist #{params[:checklist_id]} not found or not accessible for user #{current_user.id}"
        rescue ArgumentError => e
          Rails.logger.warn "Invalid base_date format for checklist application: #{e.message}"
        end
      end

      # Create associated transaction tasks if tasks were selected
      if params[:selected_task_ids].present?
        params[:selected_task_ids].each do |task_id|
          task = Task.find(task_id)
          @transaction.transaction_tasks.create!(
            name: task.name,
            description: task.description,
            information: task.information,
            task: task,
            due_date: calculate_due_date(task.due_date),
            status: :ON_TRACK,
            transaction_task_type: task.transaction_task_type
          )
        end

        @transaction.selected_tasks = Task.where(id: params[:selected_task_ids])
      elsif params[:selected_tasks].present?
        tasks = []
        params[:selected_tasks].each do |task_data|
          due_date_value = task_data[:dueDate] || task_data[:due_date]
          due_date = begin
            due_date_value.present? ? Date.parse(due_date_value.to_s) : calculate_due_date(nil)
          rescue ArgumentError => e
            Rails.logger.warn "Invalid due_date '#{due_date_value}' for task '#{task_data[:name]}': #{e.message}. Using default."
            calculate_due_date(nil)
          end

          task = Task.create!(
            name: task_data[:name],
            description: task_data[:description],
            information: task_data[:information],
            transaction_task_type: task_data[:transaction_task_type]
          )
          tasks << task

          @transaction.transaction_tasks.create!(
            name: task_data[:name],
            description: task_data[:description],
            information: task_data[:information],
            task: task,
            due_date: due_date,
            status: :ON_TRACK,
            transaction_task_type: task.transaction_task_type
          )
        end

        @transaction.selected_tasks = tasks
      end

      # Associate user uploads with the transaction
      user_uploads.each do |user_upload|
        user_upload.update!(related_transaction: @transaction)
      end
    rescue ActiveRecord::RecordInvalid => e
      creation_errors = [ e.message ]
      raise ActiveRecord::Rollback
    rescue => e
      Rails.logger.error "Unexpected error during transaction creation: #{e.class} - #{e.message}\n#{e.backtrace.first(5).join("\n")}"
      creation_errors = [ "An unexpected error occurred" ]
      raise ActiveRecord::Rollback
    end

    if creation_errors
      render json: { errors: creation_errors }, status: :unprocessable_entity
    else
      render :create, formats: :json, status: :created
    end
  end

  # PUT /transactions/:id
  def update
    if @transaction.deleted?
      return render json: { error: "Transaction not found" }, status: :not_found
    end

    # If this is a listing type transaction, ensure transaction_category is set to LISTING (1)
    if params[:transaction_category] == "LISTING" || params[:category] == "LISTING"
      @transaction.transaction_category = "LISTING"
    end

    # Handle status and archived_at synchronization
    update_params = transaction_params.to_h.symbolize_keys

    # Remove camelCase parameters that don't exist in the model before processing
    update_params.delete(:archivedAt)
    update_params.delete("archivedAt")

    # Remove address from update_params if it wasn't explicitly provided in the request
    # This prevents overwriting existing addresses with "No address provided"
    unless params[:address].present? || (params[:transaction].present? && params[:transaction][:address].present?)
      update_params.delete(:address)
    end

    if update_params[:status].present?
      status_value = update_params[:status].to_s.upcase
      # Convert status string to enum value
      # Maintain backward compatibility: IN_PROGRESS maps to PENDING_INSPECTION
      status_enum = case status_value
      when "IN_PROGRESS", "PENDING_INSPECTION" then "PENDING_INSPECTION"
      when "PENDING_APPRAISAL" then "PENDING_APPRAISAL"
      when "CLEAR_TO_CLOSE" then "CLEAR_TO_CLOSE"
      when "CLOSED" then "CLOSED"
      when "COMPLETED" then "COMPLETED"
      when "CANCELLED" then "CANCELLED"
      when "ARCHIVE" then "ARCHIVE"
      else nil
      end

      if status_enum
        update_params[:status] = status_enum
        if status_enum == "ARCHIVE"
          update_params[:archived_at] = Time.current unless update_params[:archived_at].present?
          update_params[:is_active] = false
        else
          update_params[:archived_at] = nil
          update_params[:is_active] = true if status_enum == "PENDING_INSPECTION"
        end
      end
    elsif params[:archivedAt].present? && params[:archivedAt] != "null"
      update_params[:archived_at] = Time.parse(params[:archivedAt]) rescue Time.current
      update_params[:status] = "ARCHIVE"
      update_params[:is_active] = false
    elsif params[:archivedAt] == "null" || params[:archivedAt].nil?
      update_params[:archived_at] = nil
      update_params[:status] = "PENDING_INSPECTION" unless update_params[:status].present?
      update_params[:is_active] = true
    end

    if @transaction.update(update_params)
      render :update, formats: :json
    else
      render json: { errors: @transaction.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # DELETE /transactions/:id
  def destroy
    @transaction.soft_delete!
    head :no_content
  end

  # GET /transactions/psa-data (legacy endpoint - deprecated)
  def get_gemini_data
    render json: { error: "This endpoint has been deprecated" }, status: :gone
  end

  # GET /transactions/user/:userId/form-transactions-due-dates
  def get_form_transactions_due_dates_by_user
    # Use accessible_by to ensure proper authorization
    base_transactions = Transaction.accessible_by(current_ability)
    # Get transaction IDs first to avoid DISTINCT on JSON columns
    transaction_ids = base_transactions.joins(:transaction_tasks)
                          .where(transaction_tasks: { transaction_task_type: :FORM })
                          .pluck(:id).uniq
    form_transactions = Transaction.where(id: transaction_ids).where(deleted: false)

    # Collect all form tasks from all transactions
    @form_tasks = []
    form_transactions.each do |transaction|
      # Get all form tasks for this transaction
      transaction_form_tasks = transaction.transaction_tasks
                             .where(transaction_task_type: :FORM)
      @form_tasks.concat(transaction_form_tasks)
    end

    render :form_transactions_due_dates, formats: :json
  end

  # GET /transactions/user/:id
  def get_user_transactions
    requested_user_id = params[:id]

    base_transactions = Transaction.accessible_by(current_ability).where(user_id: requested_user_id)

    # Check if status parameter is provided
    if params[:status].present? && params[:status] == "archived"
      transactions = base_transactions.archived.includes(
        { transaction_tasks: [ :task ] }
      )
    else
      transactions = base_transactions.active.includes(
        { transaction_tasks: [ :task ] }
      )
    end

    # Format the response according to the required structure
    transaction_data = transactions.map do |transaction|
      # Create a hash with all the transaction attributes
      transaction_hash = {
        id: transaction.id,
        amount: transaction.amount,
        description: transaction.description,
        date: transaction.date,
        address: transaction.address,
        category: transaction.transaction_category,
        psaType: transaction.psa_type,
        listingType: transaction.listing_type,
        closeDate: transaction.close_date,
        pendDate: transaction.pend_date,
        earnestMoney: transaction.earnest_money,
        lender: transaction.lender,
        titleCo: transaction.title_co,
        titleOfficer: transaction.title_officer,
        buyersandsellers: transaction.buyers_and_sellers,
        representing: transaction.representing,
        isActive: transaction.is_active,
        status: transaction.status&.upcase,
        archivedAt: transaction.archived_at,
        createdAt: transaction.created_at,
        updatedAt: transaction.updated_at
      }

      # Get the transaction tasks
      transaction_tasks = transaction.transaction_tasks.map do |task|
        {
          id: task.id,
          name: task.name,
          description: task.description,
          information: task.information,
          dueDate: task.due_date,
          completed: task.completed,
          status: task.status,
          type: task.transaction_task_type,
          transactionId: task.transaction_id,
          taskId: task.task_id,
          address: transaction.address
        }
      end

      # Add the transaction tasks and counts to the transaction
      transaction_hash[:TransactionTasks] = transaction_tasks
      transaction_hash[:totalTasks] = transaction_tasks.count
      transaction_hash[:totalCompletedTasks] = transaction_tasks.count { |task| task[:completed] }

      transaction_hash
    end

    # Return the response with the data property
    render json: { data: transaction_data }
  end

  # GET /transactions/user/:id/tasks-urgent
  def get_user_urgent_tasks
    # Use accessible_by to ensure proper authorization for transaction tasks
    @urgent_tasks = TransactionTask.joins(:parent_transaction)
                      .merge(Transaction.accessible_by(current_ability))
                      .where(transactions: { is_active: true, deleted: false })
                      .incomplete
                      .where(status: [ :PAST_DUE, :COMING_UP ])
                      .includes(:parent_transaction)

    render :urgent_tasks, formats: :json
  end

  # GET /transactions/:id/tasks
  def get_transaction_tasks
    tasks = TransactionTask.where(transaction_id: @transaction.id)
                          .includes(:checklist_task)

    if params[:search].present?
      search_term = "%#{params[:search]}%"
      tasks = tasks.where(
        "name ILIKE ? OR description ILIKE ? OR information ILIKE ?",
        search_term, search_term, search_term
      )
    end

    if params[:status].present?
      statuses = Array(params[:status])
      tasks = tasks.where(status: statuses)
    end

    if params[:type].present?
      types = Array(params[:type])
      tasks = tasks.where(transaction_task_type: types)
    end

    if params.key?(:completed)
      completed = ActiveModel::Type::Boolean.new.cast(params[:completed])
      tasks = tasks.where(completed: completed)
    end

    # Filter by from_checklist (checklist tasks vs manual tasks)
    # Default behavior: exclude checklist tasks (only return manual tasks)
    # If from_checklist=true: return only checklist tasks
    if params.key?(:from_checklist)
      from_checklist = ActiveModel::Type::Boolean.new.cast(params[:from_checklist])
      if from_checklist
        tasks = tasks.from_checklist
      else
        tasks = tasks.where(checklist_task_id: nil)
      end
    else
      # Default: exclude checklist tasks (only manual tasks)
      tasks = tasks.where(checklist_task_id: nil)
    end

    if params[:sort_by].present?
      sort_column = params[:sort_by]
      sort_direction = params[:sort_direction] == "DESC" ? :desc : :asc

      case sort_column
      when "NAME"
        tasks = tasks.order(name: sort_direction)
      when "INFORMATION"
        tasks = tasks.order(information: sort_direction)
      when "STATUS"
        tasks = tasks.order(status: sort_direction)
      when "DUE_DATE"
        tasks = tasks.order(due_date: sort_direction)
      when "TYPE"
        tasks = tasks.order(transaction_task_type: sort_direction)
      when "COMPLETED"
        tasks = tasks.order(completed: sort_direction)
      end
    else
      tasks = tasks.order(created_at: :desc)
    end

    limit = [ params[:limit]&.to_i || 25, 100 ].min
    page = params[:page]&.to_i || 1

    @pagy, @tasks = pagy(tasks, limit: limit, page: page, overflow: :last_page)

    render :transaction_tasks, formats: :json
  end

  # PUT /transactions/:id/tasks/:task_id
  def update_transaction_task
    task = @transaction.transaction_tasks.find(params[:task_id])
    authorize! :update, task
    if task.update(completed: params[:completed])
      @task = task
      render :update_transaction_task, formats: :json
    else
      render json: { errors: task.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # GET /transactions/inactive-listings
  def get_all_inactive_listings
    # Use accessible_by to ensure proper authorization
    @inactive_listings = Transaction.accessible_by(current_ability).inactive
                                  .where(transaction_category: :LISTING)

    render :inactive_listings, formats: :json
  end

  # GET /transactions/filter
  def filter
    # Start with all authorized transactions
    transactions = Transaction.accessible_by(current_ability)

    # Filter by isActive parameter
    if params[:isActive].present?
      is_active = params[:isActive].downcase == "true"
      transactions = is_active ? transactions.active : transactions.archived
    end

    # Filter by category parameter
    if params[:category].present?
      # Convert the category name to a symbol for the enum
      category_symbol = params[:category].upcase.to_sym
      transactions = transactions.where(transaction_category: category_symbol) if Transaction.transaction_categories.key?(category_symbol)
    end

    @transactions = transactions
    render :filter, formats: :json
  end

  # GET /admin/transactions
  # Admin dashboard endpoint - returns all active transactions sorted by due date
  def admin_dashboard
    authorize! :index, Transaction

    # Build filtered transactions query with eager loading
    transactions_query = build_filtered_transactions_query.includes(:user, :transaction_tasks, :team)

    # Apply pagination
    limit = [ params[:limit]&.to_i || 50, 100 ].min
    page = params[:page]&.to_i || 1
    @pagy, @transactions = pagy(transactions_query, items: limit, page: page, overflow: :last_page)

    render "admin_index", formats: :json
  end

  private

  def set_transaction_for_custom_actions
    # Use CanCanCan's accessible_by to find transactions the user is authorized to access
    @transaction = Transaction.accessible_by(current_ability).includes(
      { transaction_tasks: [ :task ] }
    ).find(params[:id])
    authorize! :show, @transaction

    if @transaction.deleted?
      render json: { error: "Transaction not found" }, status: :not_found
    end
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Transaction not found" }, status: :not_found
  end

  def transaction_params
    # Map camelCase params to snake_case
    if params[:pendDate].present?
      params[:pend_date] = params[:pendDate]
    end

    if params[:closeDate].present?
      params[:close_date] = params[:closeDate]
    end

    if params[:earnestMoney].present?
      params[:earnest_money] = params[:earnestMoney]
    end

    if params[:cadetCommand].present?
      params[:cadet_command] = params[:cadetCommand]
    end

    if params[:buyersandsellers].present?
      # Store the entire buyers and sellers structure as JSON
      params[:buyers_and_sellers] = params[:buyersandsellers].to_json
    end

    # Handle transaction nested parameters
    if params[:transaction].present?
      # Copy values from transaction to top-level if they're not already set
      params[:amount] ||= params[:transaction][:amount] if params[:transaction][:amount].present?
      params[:date] ||= params[:transaction][:date] if params[:transaction][:date].present?
      params[:lender] ||= params[:transaction][:lender] if params[:transaction][:lender].present?
      params[:age] ||= params[:transaction][:age] if params[:transaction][:age].present?
      params[:description] ||= params[:transaction][:description] if params[:transaction][:description].present?
      params[:city_state] ||= params[:transaction][:city_state] if params[:transaction][:city_state].present?
      params[:close_date] ||= params[:transaction][:close_date] if params[:transaction][:close_date].present?
      params[:earnest_money] ||= params[:transaction][:earnest_money] if params[:transaction][:earnest_money].present?
      params[:listing_price] ||= params[:transaction][:listing_price] if params[:transaction][:listing_price].present?
      params[:nwmls_number] ||= params[:transaction][:nwmls_number] if params[:transaction][:nwmls_number].present?
      params[:pend_date] ||= params[:transaction][:pend_date] if params[:transaction][:pend_date].present?
      params[:buyers_and_sellers] ||= params[:transaction][:buyers_and_sellers] if params[:transaction][:buyers_and_sellers].present?
      params[:psa_type] ||= params[:transaction][:psa_type] if params[:transaction][:psa_type].present?
      params[:listing_type] ||= params[:transaction][:listing_type] if params[:transaction][:listing_type].present?
      params[:transaction_category] ||= params[:transaction][:transaction_category] if params[:transaction][:transaction_category].present?
      params[:escrow_agent_email] ||= params[:transaction][:escrow_agent_email] if params[:transaction][:escrow_agent_email].present?

      # Handle address if it's coming in as "[object Object]" or if it's in the transaction parameter
      # Only set default address on CREATE, not on UPDATE
      if params[:address] == "[object Object]" || (params[:address].blank? && action_name == "create")
        if params[:transaction][:address].present? && params[:transaction][:address] != "[object Object]"
          params[:address] = params[:transaction][:address]
        elsif action_name == "create"
          # Set a default address only on CREATE if none is provided or if it's "[object Object]"
          params[:address] = "No address provided"
        end
      end
    end

    if params[:itemsThatStay].present?
      params[:items_that_stay] = params[:itemsThatStay]
    end

    if params[:titleCo].present?
      params[:title_co] = params[:titleCo]
    end

    if params[:titleOfficer].present?
      params[:title_officer] = params[:titleOfficer]
    end

    if params[:titleNumber].present?
      params[:title_number] = params[:titleNumber]
    end

    if params[:parcelNumber].present?
      params[:parcel_number] = params[:parcelNumber]
    end

    if params[:escrowAgentEmail].present?
      params[:escrow_agent_email] = params[:escrowAgentEmail]
    end

    if params[:archivedAt].present?
      params[:archived_at] = params[:archivedAt]
    end

    if params[:category].present?
      params[:transaction_category] = params[:category].upcase
    end

    if params[:status].present?
      params[:status] = params[:status].upcase
    end

    if params[:psaType].present?
        params[:psa_type] = params[:psaType]
    end

    if params[:selectedTasks].present?
      params[:selected_tasks] = params[:selectedTasks]
    end

    # Add a default description if not provided
    params[:description] ||= params[:transaction] && params[:transaction][:amount] ?
      "Transaction for $#{params[:transaction][:amount]} on #{Time.current.strftime('%Y-%m-%d')}" :
      "Transaction created on #{Time.current.strftime('%Y-%m-%d')}"

    # Permit all the parameters
    permitted_params = params.permit(
      :amount, :description, :date, :address, :agent_email, :agent_name,
      :agent_paid, :agent_phone, :broker_mint_email, :buyer_comm,
      :city_state, :close_date, :closing_costs, :earnest_money,
      :escrow_address, :escrow_officer, :escrow_agent_email, :extension, :fb, :ig,
      :items_that_stay, :lender, :list_sale_percent, :listing_comm,
      :listing_price, :nwmls_number, :parcel_number, :pend_date,
      :referral, :status_changed_nwmls, :title_co, :title_number,
      :title_officer, :listing_type, :transaction_category,
      :psa_type, :age, :buyers_and_sellers, :selected_tasks, :user_upload_ids,
      :status, :archived_at, :checklist_id, :base_date, :cadet_command,
      :pendDate, :closeDate, :earnestMoney, :itemsThatStay, :titleCo, :titleOfficer, :titleNumber,
      :category, :psaType, :parcelNumber, :buyersandsellers, :selectedTasks, :team_id, :archivedAt,
      :cadetCommand,
      selected_task_ids: [],
      user_upload_ids: [],
      buyers: [ :firstName, :lastName, :email, :phone, :representing ],
      sellers: [ :firstName, :lastName, :email, :phone, :representing ],
      transaction: [
        :amount, :date, :address, :lender, :age, :representing,
        :description, :city_state, :close_date, :earnest_money,
        :listing_price, :nwmls_number, :pend_date, :buyers_and_sellers,
        :psa_type, :transaction_category, :listing_type, :status, :archived_at
      ],
      User: { connect: [ :id ] }
    )

    # Filter out camelCase parameters that were only used for mapping
    # Also filter out buyers and sellers as they are already in buyers_and_sellers
    # Keep selected_tasks and representing as they are needed for transaction creation
    filtered_params = permitted_params.except(
      :pendDate, :closeDate, :earnestMoney, :itemsThatStay, :titleCo, :titleOfficer, :titleNumber,
      :category, :psaType, :parcelNumber, :User,
      :transaction, :buyers, :sellers, :user_upload_id, :user_upload_ids, :representing, :archivedAt
    )

    # Return the filtered parameters
    filtered_params
  end

  # History snapshot functionality is not implemented yet
  def finalize_transaction_history(history_id)
    nil if history_id.blank?
    # History functionality disabled until Transactions::HistorySnapshot is implemented
    # history = @transaction.transaction_histories.find_by(id: history_id)
    # return unless history
    #
    # new_transaction_data = Transactions::HistorySnapshot.serialize_transaction(@transaction)
    # changeset = Transactions::HistorySnapshot.diff(
    #   history.previous_transaction_data || {},
    #   new_transaction_data || {}
    # )
    #
    # history.mark_completed!(
    #   new_transaction_data: new_transaction_data,
    #   changeset: changeset
    # )
  end

  # History snapshot functionality is not implemented yet
  def create_history_snapshot!(previous_snapshot)
    nil if previous_snapshot.blank?
    # History functionality disabled until Transactions::HistorySnapshot is implemented
    # new_snapshot = Transactions::HistorySnapshot.serialize_transaction(@transaction)
    # changeset = Transactions::HistorySnapshot.diff(
    #   previous_snapshot || {},
    #   new_snapshot || {}
    # )
    #
    # TransactionHistory.create!(
    #   transaction_record: @transaction,
    #   user: current_user,
    #   previous_transaction_data: previous_snapshot,
    #   new_transaction_data: new_snapshot,
    #   changeset: changeset,
    #   status: TransactionHistory::STATUSES[:completed]
    # )
  end

  def calculate_due_date(days_from_now)
    return Time.current + days_from_now.days if days_from_now.present?
    Time.current + 7.days # Default to one week if no due date specified
  end

  def build_filtered_transactions_query
    # Start with all active (non-deleted) transactions
    query = Transaction.where(deleted: false)

    # Apply search filter
    if params[:search].present?
      search_term = "%#{params[:search]}%"
      query = query.where(
        "transactions.address ILIKE ? OR transactions.description ILIKE ? OR transactions.amount::text ILIKE ?",
        search_term, search_term, search_term
      )
    end

    # Filter by category
    if params[:category].present?
      category_symbol = params[:category].upcase.to_sym
      query = query.where(transaction_category: category_symbol) if Transaction.transaction_categories.key?(category_symbol)
    end

    # Filter by status
    if params[:status].present?
      status_value = params[:status].upcase
      query = query.where(status: status_value) if Transaction.statuses.key?(status_value)
    end

    # Filter by is_active
    if params.key?(:is_active)
      is_active = ActiveModel::Type::Boolean.new.cast(params[:is_active])
      query = is_active ? query.active : query.archived
    end

    # Apply sorting
    if params[:sort_by].present?
      sort_column = params[:sort_by]
      sort_direction = params[:sort_direction]&.upcase == "ASC" ? :asc : :desc

      case sort_column
      when "close_date"
        query = query.order(Arel.sql("close_date #{sort_direction} NULLS LAST"))
      when "created_at"
        query = query.order(created_at: sort_direction)
      when "amount"
        query = query.order(amount: sort_direction)
      when "address"
        query = query.order(address: sort_direction)
      else
        # Default: sort by close_date (due date)
        query = query.order(Arel.sql("close_date ASC NULLS LAST, created_at DESC"))
      end
    else
      # Default: sort by close_date (due date) ascending, with NULLs last
      query = query.order(Arel.sql("close_date ASC NULLS LAST, created_at DESC"))
    end

    query
  end
end
