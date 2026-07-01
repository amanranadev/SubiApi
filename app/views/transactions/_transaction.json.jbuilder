# Extract transaction attributes
json.extract! transaction, :id, :amount, :description, :date, :age, :is_active, :created_at, :updated_at,
  :agent_email, :agent_name, :agent_paid, :agent_phone, :broker_mint_email, :buyer_comm, :city_state,
  :close_date, :closing_costs, :earnest_money, :escrow_address, :escrow_officer, :escrow_agent_email, :extension, :fb, :ig,
  :items_that_stay, :lender, :list_sale_percent, :listing_comm, :listing_price, :nwmls_number,
  :parcel_number, :pend_date, :referral, :status_changed_nwmls, :title_co, :title_number, :title_officer,
  :user_id, :buyers_and_sellers, :representing, :archived_at, :deleted_at, :cadet_command

# Handle address - return null if it's "No address provided" or blank
json.address (transaction.address.present? && transaction.address != "No address provided") ? transaction.address : nil

# Add camelCase versions of snake_case attributes
json.isActive transaction.is_active
json.createdAt transaction.created_at
json.updatedAt transaction.updated_at
json.agentEmail transaction.agent_email
json.agentName transaction.agent_name
json.agentPaid transaction.agent_paid
json.agentPhone transaction.agent_phone
json.brokerMintEmail transaction.broker_mint_email
json.buyerComm transaction.buyer_comm
json.cityState transaction.city_state
json.closeDate transaction.close_date
json.closingCosts transaction.closing_costs
json.earnestMoney transaction.earnest_money
json.escrowAddress transaction.escrow_address
json.escrowOfficer transaction.escrow_officer
json.escrowAgentEmail transaction.escrow_agent_email
json.itemsThatStay transaction.items_that_stay
json.listSalePercent transaction.list_sale_percent
json.listingComm transaction.listing_comm
json.listingPrice transaction.listing_price
json.nwmlsNumber transaction.nwmls_number
json.parcelNumber transaction.parcel_number
json.pendDate transaction.pend_date
json.statusChangedNwmls transaction.status_changed_nwmls
json.titleCo transaction.title_co
json.titleNumber transaction.title_number
json.titleOfficer transaction.title_officer
json.userId transaction.user_id
json.buyersAndSellers transaction.buyers_and_sellers
json.archivedAt transaction.archived_at
json.deletedAt transaction.deleted_at
json.cadetCommand transaction.cadet_command

# Add transaction category
json.transaction_category transaction.transaction_category
json.transactionCategory transaction.transaction_category

# Add listing type
json.listing_type transaction.listing_type
json.listingType transaction.listing_type

# Add psa_type
json.psaType transaction.psa_type&.upcase

# Add status
json.status transaction.status&.upcase

# Format transaction tasks
json.TransactionTasks transaction.transaction_tasks do |task|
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
  json.address transaction.address
end

# Add task counts
json.totalTasks transaction.transaction_tasks.count
json.totalCompletedTasks transaction.transaction_tasks.count { |task| task.completed }

# Add user uploads for this transaction if they exist
if transaction.respond_to?(:user_uploads) && transaction.user_uploads.present?
  json.userUploads transaction.user_uploads do |upload|
    json.id upload.id
    json.userId upload.user_id
    json.uploaded_by upload.user.full_name
    json.relatedTransactionId upload.related_transaction_id
    json.aiProcessingStatus upload.ai_processing_status
    json.aiProcessingResult upload.ai_processing_result
    json.aiProcessingCachedAt upload.ai_processing_cached_at
    json.createdAt upload.created_at
    json.updatedAt upload.updated_at

    # Add file information if attached using the same method as user_uploads endpoint
    json.file upload.file.attached? ? upload.file_info_with_urls : nil
  end

  # Add upload counts
  json.totalUploads transaction.user_uploads.count
else
  json.userUploads []
  json.totalUploads 0
end
