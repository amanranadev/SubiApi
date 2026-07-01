class ChatService
  require "openai"
  NO_ASSISTANT_RESPONSE_SENTINEL = "__NO_ASSISTANT_RESPONSE__".freeze
  DRAFT_TOOL_NAMES = %w[draft_message draft_escrow_email draft_congrats_next_steps_email].freeze

  def initialize(user)
    @user = user
    @ai_service = Ai::AiService.new
    api_key = Rails.application.credentials.dig(:openai, :api_key) || ENV["OPENAI_API_KEY"]
    @openai_client = OpenAI::Client.new(access_token: api_key) if api_key.present?
  end

  def process_message(user_chat, user_message)
    context = build_user_context(user_chat)

    ai_response = generate_response(user_chat, user_message, context)

    unless no_assistant_response?(ai_response)
      user_chat.add_message("assistant", ai_response)
    end

    update_chat_title_if_needed(user_chat, user_message)

    no_assistant_response?(ai_response) ? nil : ai_response
  rescue => e
    Rails.logger.error("ChatService error: #{e.message}")
    error_message = "I apologize, but I'm having trouble processing your request right now. Please try again later."
    user_chat.add_message("assistant", error_message)
    error_message
  end

  def process_message_with_streaming(user_chat, user_message, job_id)
    cadet_response = try_cadet_fill_fast_path(user_chat, user_message)
    if cadet_response.present?
      user_chat.add_message("assistant", cadet_response)
      update_chat_title_if_needed(user_chat, user_message)
      return cadet_response
    end

    context = build_user_context(user_chat)
    context[:user_chat] = user_chat

    # Broadcast that we're starting to generate response
    JobNotificationService.broadcast_streaming_update(
      "OpenAiChatJob",
      job_id,
      @user.id,
      {
        stage: "generating_response",
        message: "Generating AI response...",
        progress: 20
      }
    )

    ai_response = generate_response_with_streaming(user_chat, user_message, context, job_id)

    unless no_assistant_response?(ai_response)
      user_chat.add_message("assistant", ai_response)
    end

    update_chat_title_if_needed(user_chat, user_message)

    no_assistant_response?(ai_response) ? nil : ai_response
  rescue => e
    Rails.logger.error("ChatService streaming error: #{e.message}")
    error_message = "I apologize, but I'm having trouble processing your request right now. Please try again later."
    user_chat.add_message("assistant", error_message)
    error_message
  end

  private

  def no_assistant_response?(response)
    response == NO_ASSISTANT_RESPONSE_SENTINEL
  end

  def draft_tool_succeeded?(function_name, function_result)
    return false unless DRAFT_TOOL_NAMES.include?(function_name)

    parsed_result = JSON.parse(function_result.to_s)
    parsed_result.is_a?(Hash) && parsed_result["error"].blank? && parsed_result["draft_id"].present?
  rescue JSON::ParserError
    false
  end

  def build_user_context(user_chat)
    ctx = {
      user_info: {
        name: @user.full_name,
        email: @user.email,
        user_type: @user.user_type
      },
      transactions: get_recent_transactions,
      urgent_tasks: get_urgent_tasks_for_context,
      teams: get_user_teams,
      contacts: get_recent_contacts,
      uploads: get_recent_uploads
    }
    ctx[:context_transaction_id] = user_chat.context_transaction_id if user_chat&.context_transaction_id.present?
    ctx[:cadet_commands] = CadetFillService.new(@user).cadet_commands_for_context
    ctx
  end

  def get_recent_transactions
    # CRITICAL: Only returns active, non-deleted transactions that belong to the user
    @user.transactions
         .where(is_active: true, deleted: false)
         .where("deleted_at IS NULL")
         .includes(:user_uploads, :team, :transaction_tasks, :selected_tasks)
         .order(created_at: :desc)
         .limit(10)
         .map do |transaction|
      {
        id: transaction.id,
        address: transaction.address || "No address",
        status: transaction.is_active ? "Active" : "Inactive",
        amount: transaction.amount || 0,
        close_date: transaction.close_date,
        pend_date: transaction.pend_date,
        created_at: transaction.created_at,
        team_name: transaction.team&.name || "No team",
        uploads_count: transaction.user_uploads.count,
        transaction_category: transaction.transaction_category,
        psa_type: transaction.psa_type,
        listing_type: transaction.listing_type,
        agent_name: transaction.agent_name,
        agent_email: transaction.agent_email,
        broker_mint_email: transaction.broker_mint_email,
        title_co: transaction.title_co,
        title_officer: transaction.title_officer,
        escrow_officer: transaction.escrow_officer,
        escrow_email: transaction.escrow_agent_email,
        lender: transaction.lender,
        listing_price: transaction.listing_price,
        earnest_money: transaction.earnest_money,
        cadet_command: transaction.cadet_command,
        tasks: get_transaction_tasks_data(transaction),
        people: get_transaction_people_data(transaction),
        buyers_and_sellers: transaction.buyers_and_sellers
      }
    end
  end

  def get_user_teams
    @user.teams.map do |team|
      {
        id: team.id,
        name: team.name,
        role: team.team_users.find_by(user: @user)&.role,
        members_count: team.users.count
      }
    end
  end

  def get_recent_contacts
    @user.contacts
         .order(created_at: :desc)
         .limit(10)
         .map do |contact|
      {
        id: contact.id,
        name: contact.display_name,
        email: contact.email || "No email",
        phone: contact.phone_number || "No phone",
        company: contact.company_name || "No company",
        created_at: contact.created_at
      }
    end
  end

  def get_recent_uploads
    @user.user_uploads
         .includes(:related_transaction)
         .order(created_at: :desc)
         .limit(5)
         .map do |upload|
      {
        id: upload.id,
        filename: upload.file.attached? ? upload.file.filename.to_s : "Unknown file",
        extraction_status: upload.extraction_status || "Unknown",
        ai_processing_status: upload.ai_processing_status || "Unknown",
        related_transaction_address: upload.related_transaction&.address || "No transaction",
        created_at: upload.created_at
      }
    end
  end

  def get_urgent_tasks_for_context
    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

    team_member_user_ids = []
    if team_ids.any?
      @user.team_users.where(role: [ :manager, :owner ]).each do |team_user|
        team_member_user_ids.concat(team_user.team.users.pluck(:id))
      end
      team_member_user_ids.uniq!
    end

    pending_upload_transaction_ids = UserUpload.joins(:related_transaction)
                                                .where(
                                                  "(extraction_status IN (?) OR ai_processing_status IN (?))",
                                                  [ UserUpload.extraction_statuses[:pending], UserUpload.extraction_statuses[:extracting] ],
                                                  [ UserUpload.ai_processing_statuses[:not_processed], UserUpload.ai_processing_statuses[:processing] ]
                                                )
                                                .where.not(related_transaction_id: nil)
                                                .where(transactions: { is_active: true, deleted: false })
                                                .where("transactions.deleted_at IS NULL")
                                                .where("transactions.user_id = ? OR transactions.team_id IN (?)", @user.id, team_ids.any? ? team_ids : [ "00000000-0000-0000-0000-000000000000" ])
                                                .pluck(:related_transaction_id)
                                                .uniq

    base_query = TransactionTask.joins(:parent_transaction)
                                 .where(status: [ "PAST_DUE", "COMING_UP" ])
                                 .where(completed: false)
                                 .where(transactions: {
                                   is_active: true,
                                   deleted: false
                                 })
                                 .where("transactions.deleted_at IS NULL")

    base_query = base_query.where.not(transactions: { id: pending_upload_transaction_ids }) if pending_upload_transaction_ids.any?

    if team_ids.any? || team_member_user_ids.any?
      conditions = []
      params = []

      conditions << "transactions.user_id = ?"
      params << @user.id

      if team_ids.any?
        conditions << "transactions.team_id IN (?)"
        params << team_ids
      end

      if team_member_user_ids.any?
        conditions << "transactions.user_id IN (?)"
        params << team_member_user_ids
      end

      sql_condition = conditions.join(" OR ")
      urgent_tasks = base_query.where(sql_condition, *params).order(due_date: :asc).limit(10)
    else
      urgent_tasks = base_query.where(
        transactions: {
          user_id: @user.id
        }
      ).order(due_date: :asc).limit(10)
    end

    urgent_tasks.filter_map do |task|
      transaction = task.parent_transaction

      next nil unless transaction.present?
      next nil unless transaction.is_active?
      next nil if transaction.deleted?
      next nil if transaction.deleted_at.present?

      due_date_text = task.due_date.present? ? task.due_date.strftime("%B %d, %Y") : "no due date"
      days = task.due_date.present? ? (Date.current - task.due_date.to_date).to_i.abs : 0
      days_text = if days == 0
        "today"
      else
        "#{days} day#{'s' if days != 1} #{task.status == 'PAST_DUE' ? 'ago' : 'from now'}"
      end

      {
        task_id: task.id.to_s,
        task_name: task.name || "Unnamed task",
        task_description: task.description,
        due_date: task.due_date&.iso8601,
        due_date_formatted: due_date_text,
        days_text: days_text,
        status: task.status,
        completed: task.completed,
        transaction: {
          transaction_id: transaction.id.to_s,
          address: transaction.address || "No address",
          amount: transaction.amount,
          date: transaction.date&.iso8601,
          category: transaction.transaction_category,
          description: transaction.description
        }
      }
    end
  rescue => e
    Rails.logger.error "Error fetching urgent tasks for context: #{e.message}"
    []
  end

  def generate_response(user_chat, user_message, context)
    conversation_history = build_conversation_history(user_chat)
    system_prompt = build_system_prompt(context)

    messages = [
      { role: "system", content: system_prompt }
    ]

    conversation_history.each do |msg|
      messages << { role: msg[:role], content: msg[:content] }
    end

    messages << { role: "user", content: user_message }

    max_iterations = 10
    iteration = 0
    draft_tool_executed_successfully = false

    while iteration < max_iterations
      iteration += 1

      response = @openai_client.chat(
        parameters: {
          model: "gpt-4o-mini",
          messages: messages,
          tools: available_functions,
          tool_choice: "auto"
        }
      )

      message = response.dig("choices", 0, "message")
      messages << message

      if message["tool_calls"]
        message["tool_calls"].each do |tool_call|
          function_name = tool_call.dig("function", "name")
          function_args = JSON.parse(tool_call.dig("function", "arguments") || "{}")

          Rails.logger.info "Chat AI function call: #{function_name} with args: #{function_args}"

          function_result = execute_function_call(function_name, function_args, context)
          draft_tool_executed_successfully ||= draft_tool_succeeded?(function_name, function_result)

          messages << {
            role: "tool",
            tool_call_id: tool_call["id"],
            content: function_result.to_s
          }
        end
      else
        assistant_content = message["content"].to_s
        return assistant_content if assistant_content.present?

        return NO_ASSISTANT_RESPONSE_SENTINEL if draft_tool_executed_successfully
      end
    end

    "I apologize, but I encountered an issue processing your request. Please try again."
  end

  def generate_response_with_streaming(user_chat, user_message, context, job_id)
    conversation_history = build_conversation_history(user_chat)
    system_prompt = build_system_prompt(context)

    messages = [
      { role: "system", content: system_prompt }
    ]

    conversation_history.each do |msg|
      messages << { role: msg[:role], content: msg[:content] }
    end

    messages << { role: "user", content: user_message }

    max_iterations = 10
    iteration = 0
    draft_tool_executed_successfully = false

    while iteration < max_iterations
      iteration += 1

      # Use non-streaming API and manually chunk the response for better compatibility
      # The ruby-openai gem streaming API has compatibility issues, so we'll get the full response
      # and stream it manually with fast chunking
      response = @openai_client.chat(
        parameters: {
          model: "gpt-4o-mini",
          messages: messages,
          tools: available_functions,
          tool_choice: "auto"
        }
      )

      message = response.dig("choices", 0, "message")
      messages << message

      if message["tool_calls"]
        message["tool_calls"].each do |tool_call|
          function_name = tool_call.dig("function", "name")
          function_args = JSON.parse(tool_call.dig("function", "arguments") || "{}")

          Rails.logger.info "Chat AI function call: #{function_name} with args: #{function_args}"

          function_result = execute_function_call(function_name, function_args, context)
          draft_tool_executed_successfully ||= draft_tool_succeeded?(function_name, function_result)

          messages << {
            role: "tool",
            tool_call_id: tool_call["id"],
            content: function_result.to_s
          }
        end
      else
        # Stream the response manually as chunks for real-time display
        full_response = message["content"]
        if full_response.present?
          stream_response_in_chunks(full_response, job_id, user_chat.id)
          return full_response
        end

        return NO_ASSISTANT_RESPONSE_SENTINEL if draft_tool_executed_successfully
      end
    end

    error_message = "I apologize, but I encountered an issue processing your request. Please try again."
    stream_response_in_chunks(error_message, job_id, user_chat.id)
    error_message
  end


  def stream_response_in_chunks(response_text, job_id, user_chat_id)
    return if response_text.blank?

    # Split response into smaller chunks for faster streaming effect
    # Use characters instead of words for smoother streaming
    chunk_size = 10 # Send 10 characters at a time for faster appearance
    current_chunk = ""
    total_chunks = (response_text.length.to_f / chunk_size).ceil

    response_text.chars.each_slice(chunk_size).with_index do |char_batch, index|
      chunk = char_batch.join("")
      current_chunk += chunk

      # Broadcast chunk immediately
      JobNotificationService.broadcast_ai_response_chunk(
        "OpenAiChatJob",
        job_id,
        @user.id,
        {
          chat_id: user_chat_id,
          chunk: chunk,
          full_response_so_far: current_chunk,
          chunk_index: index,
          is_final: index == total_chunks - 1
        }
      )

      # Very small delay for smoother streaming effect (reduced from 0.1 to 0.02)
      sleep(0.02)
    end
  end

  def build_conversation_history(user_chat)
    user_chat.messages.map do |message|
      {
        role: message["role"],
        content: message["content"]
      }
    end
  end

  def build_system_prompt(context)
    <<~PROMPT
      You are a helpful real estate assistant for #{context[:user_info][:name]}. You have access to their transaction data, contacts, and document uploads.

      User Information:
      - Name: #{context[:user_info][:name]}
      - Email: #{context[:user_info][:email]}
      - User Type: #{context[:user_info][:user_type]}
      #{context[:context_transaction_id].present? ? "\n      This conversation is about transaction ID #{context[:context_transaction_id]}. When the user refers to \"this transaction\" or the current conversation topic, use this transaction_id for get_transaction_details, draft_escrow_email, draft_congrats_next_steps_email, and draft_message (when applicable)." : ""}

      ╔══════════════════════════════════════════════════════════════════════════════╗
      ║  ⚠️⚠️⚠️  URGENT TASKS - MOST CRITICAL ITEMS  ⚠️⚠️⚠️                          ║
      ╚══════════════════════════════════════════════════════════════════════════════╝

      #{format_urgent_tasks(context[:urgent_tasks])}

      Recent Transactions (#{context[:transactions].count}):
      #{format_transactions(context[:transactions])}

      CADET Dotloop Commands (#{context[:cadet_commands].count}):
      #{CadetFillService.new(@user).format_cadet_commands(context[:cadet_commands])}

      Transaction Tasks (Detailed):
      #{format_all_tasks(context[:transactions])}

      Teams (#{context[:teams].count}):
      #{format_teams(context[:teams])}

      Recent Contacts (#{context[:contacts].count}):
      #{format_contacts(context[:contacts])}

      Recent Document Uploads (#{context[:uploads].count}):
      #{format_uploads(context[:uploads])}

      Instructions:
      1. Help the user with questions about their real estate transactions, contacts, and documents
      2. Provide specific information when asked about particular transactions or contacts
      3. Be conversational and helpful
      4. If you don't have specific information, say so and suggest how they might find it
      5. Keep responses concise but informative
      6. Use the user's name naturally in conversation
      7. IMPORTANT: The user's most critical tasks are shown in the "URGENT TASKS" section above. These are tasks that are past due or coming up soon, associated with their transactions. You should proactively mention these when relevant and be ready to discuss them in detail.
      8. When users ask about urgent tasks, critical tasks, or what they should focus on, refer to the "URGENT TASKS" section above. Each urgent task includes the task name, description, due date, status (PAST_DUE or COMING_UP), and the associated transaction address.
      9. If asked about document analysis, explain what information is available from their uploaded documents
      10. When asked about tasks for a transaction, provide the FULL DETAILED list of tasks from the "Transaction Tasks (Detailed)" section above, including task names, descriptions, due dates, completion status, and status (PAST_DUE, ON_TRACK, COMING_UP, COMPLETED)
      11. You can provide detailed information about transaction tasks, their completion status, and due dates
      12. You can identify and discuss the people involved in transactions (clients, buyers, sellers, agents, title officers, etc.)
      13. Help users track task progress and identify overdue or upcoming tasks
      14. Provide insights about transaction timelines and key stakeholders
      15. IMPORTANT: When users ask about tasks for a specific transaction (by address or transaction details), list ALL tasks for that transaction with their complete details (name, description, due date, status, completion status)
      16. You have access to function tools that allow you to query detailed transaction and task information. Use these tools when users ask about:
         - Urgent, past due, or upcoming tasks (use get_urgent_tasks) - though you already have urgent tasks in context above
         - All active transactions (use get_my_transactions)
         - Details about a specific transaction (use get_transaction_details with transaction_id)
         - Details about a specific task (use get_task_details with task_id)
         - Marking a task as complete (use complete_task with task_id)
      17. When users ask about transactions or tasks, use the appropriate function tools to get the most up-to-date and detailed information
      18. You can help users send emails and SMS messages to contacts or people associated with transactions:
         - Use get_transaction_people to find people (buyers, sellers, agents, lenders, etc.) in a transaction
         - Use get_contact_by_id to get contact information by ID
         - Use search_contacts to find contacts by name or email
         - Use draft_message to create a draft email or SMS that the user must confirm before sending
         - When a user asks to send an email or SMS, ALWAYS use draft_message first - never send directly. The user must review and confirm the draft before it's sent.
      19. IMPORTANT: When drafting messages, always confirm the recipient's contact information (email for emails, phone for SMS) before creating the draft. If the required contact information is missing, inform the user.
      19b. When you create a message draft (draft_message, draft_escrow_email, or draft_congrats_next_steps_email), do NOT send a separate chat message with the draft details (recipient, subject, body, "what would you like me to do next", etc.) - the draft card displays automatically in the UI. Do NOT list the draft email body, recipient, or options. Only send a chat message if you need to ask a question or explain something specific. The draft card shows all the details, so no explanation is needed.
      20. You can help users send escrow draft emails for transactions:
         - When the user says they just created a transaction and want to send an email to open escrow (e.g. "I just created a new transaction (ID: <uuid>). Please help me send an email to open escrow..."), extract the UUID from "(ID: <uuid>)" in their message and use it with get_transaction_details, then the rest of the escrow workflow (suggest closing contacts if needed, draft_escrow_email). Use the toolchain; the transaction is already specified in the message.
         - When the user wants to send an escrow email (e.g. after creating a transaction or saying "yes" to the escrow prompt), do the full workflow in one go. Do NOT ask "would you like me to search for escrow contacts?" - instead automatically look up the transaction and, if no escrow email is in the transaction, automatically suggest closing vendor_type contacts.
         - ALWAYS use get_transaction_details first (with transaction_id or address from the user's message) to get complete transaction information including escrow officer/closing agent name, buyers, sellers, and all contact information
         - The transaction details will include escrow_officer (name), escrow_email (email), buyers_and_sellers (with emails), and people array with all contact information
         - Workflow for finding escrow/closing agent email (do steps 2-5 in the same turn when no escrow email is in the transaction - do not wait for the user to ask):
           1) Use get_transaction_details (with transaction_id or address) to get transaction info
           2) FIRST check if escrow_email field is present in the transaction details - if it is, use it directly and go to step 7. Then check if escrow email is in buyers_and_sellers or people data from the transaction; if found, use it and go to step 7
           3) If escrow_officer name exists but no email, use search_contacts with the escrow officer name to find their contact
           4) If escrow email is still not found, in the SAME turn AUTOMATICALLY call get_closing_contacts (returns contacts with vendor_type "Closing" or "Escrow closer") and also call search_contacts with vendor_type filter (e.g. "Closing", "Escrow closer", "closer", "escrow") to get suggested closing contacts - the user should not have to say anything to trigger this
           5) Present the suggested closing contacts: list names, emails, and vendor types. If there is exactly ONE contact with an email, draft the escrow email immediately using that contact and say you used them from their contacts. If multiple contacts, list them and ask which to use (or offer to use the first one)
           6) If the user provides a name or selects a contact, use that contact's email
           7) Once you have the escrow_email, use draft_escrow_email to create a draft for user approval
         - When the user asks to use a DIFFERENT contact, change the recipient, or update the escrow draft with another person: you MUST call draft_escrow_email again with the new contact's email (and the same transaction_id). Do NOT only reply with text - creating a new draft replaces the previous one in the UI. If they give a name, use search_contacts or get_closing_contacts to get that contact's email, then call draft_escrow_email with it.
         - Use get_transaction_people if you need additional people information from the transaction
         - ALWAYS use draft_escrow_email (NOT send_escrow_draft_email) to create a draft that the user must review and approve before sending
         - The draft will include all transaction details, important dates, and contact information; the email will automatically CC relevant parties (transaction owner, buyers, sellers, agents) when sent
      21. After the user sends the escrow draft email: When the user says they just sent the escrow draft email (e.g. "I just sent the escrow draft email"), respond with: "Message has been sent! Would you like me to draft a Congrats & Next Steps email to your client?" Do NOT use a tool for this reply - just reply with that exact offer. If the user declines (e.g. "No thank you", "That's it for now", "No", "I'm good"), respond with: "Great, just let me know when you need something else!" If the user accepts (e.g. "Yes", "Sure", "Please"), use the draft_congrats_next_steps_email tool to create a draft email to their client (specify buyer or seller if they have both).
      22. SMS reminders to clients: When the user asks to send a text/SMS to their client for a transaction (e.g. "send a text to my client for Garfield Street to remind them to wire earnest money by the deadline"), use get_transaction_details (with the address or transaction name) to find the transaction, identify the client (buyer or seller), then use draft_message with recipient_type: "transaction_person", message_type: "sms", transaction_id, person_role: "buyer" or "seller", and a friendly body that introduces Subi as their assistant and includes the reminder. When the user says "send it" or "great, send it", the draft is already in the UI - tell them to review and click Send; the message will go to the client AND to the transaction owner. Do not use send_escrow_draft_email or send directly - always use draft_message for SMS.
      23. CADET Dotloop form filling: Every transaction uses the phrase format "Dotloop <property name>" (for example, address "345 Diagon Alley" → say "Dotloop Diagon Alley"). When the user says that phrase or asks to fill Dotloop for a property, always use trigger_cadet_dotloop_fill — even if you already filled that transaction earlier in the conversation. Users may repeat Dotloop fills as many times as they want. The CADET Chrome extension fills the active Dotloop tab. Remind users they must have a Dotloop form tab open and the CADET extension installed. Available commands are listed in the CADET Dotloop Commands section above.

      Remember: You can see their transaction addresses, amounts, dates, team members, document processing status, task progress, and all people involved in each transaction. Most importantly, you can see their URGENT TASKS - the most critical items they need to focus on. Use this comprehensive information to provide helpful, personalized responses about their real estate business.
    PROMPT
  end

  def get_transaction_tasks_data(transaction)
    transaction.transaction_tasks.map do |task|
      {
        id: task.id,
        name: task.name || "Unnamed Task",
        description: task.description,
        due_date: task.due_date,
        completed: task.completed,
        status: task.status,
        transaction_task_type: task.transaction_task_type,
        information: task.information
      }
    end
  end

  def get_transaction_people_data(transaction)
    people_data = []

    # Add clients associated with this user (not directly with transaction)
    # We'll get clients that might be related through the buyers_and_sellers data
    user_clients = @user.clients.limit(5) # Limit to avoid too much data
    user_clients.each do |client|
      people_data << {
        type: "client",
        name: client.name,
        email: client.email,
        phone: client.phone,
        address: client.address,
        city: client.city,
        state: client.state,
        zip_code: client.zip_code
      }
    end

    # Add people from buyers_and_sellers JSON
    if transaction.buyers_and_sellers.present?
      buyers_sellers_data = parse_buyers_and_sellers(transaction.buyers_and_sellers)

      if buyers_sellers_data
        # Add buyers
        if buyers_sellers_data["buyers"].present?
          buyers_sellers_data["buyers"].each do |buyer|
            people_data << {
              type: "buyer",
              name: [ buyer["firstName"], buyer["lastName"] ].compact.join(" "),
              email: buyer["email"],
              phone: buyer["phone"],
              representing: buyer["representing"]
            }
          end
        end

        # Add sellers
        if buyers_sellers_data["sellers"].present?
          buyers_sellers_data["sellers"].each do |seller|
            people_data << {
              type: "seller",
              name: [ seller["firstName"], seller["lastName"] ].compact.join(" "),
              email: seller["email"],
              phone: seller["phone"],
              representing: seller["representing"]
            }
          end
        end
      end
    end

    if transaction.agent_name.present? || transaction.agent_email.present?
      people_data << {
        type: "agent",
        name: transaction.agent_name,
        email: transaction.agent_email,
        phone: transaction.agent_phone
      }
    end

    if transaction.lender.present?
      lender_data = if transaction.lender.is_a?(String)
        begin
          JSON.parse(transaction.lender)
        rescue
          { name: transaction.lender }
        end
      else
        transaction.lender
      end

      people_data << {
        type: "lender",
        name: lender_data.is_a?(Hash) ? (lender_data["name"] || lender_data["firstName"]) : lender_data,
        email: lender_data.is_a?(Hash) ? lender_data["email"] : nil,
        phone: lender_data.is_a?(Hash) ? (lender_data["phone"] || lender_data["phoneNumber"]) : nil
      }
    end

    if transaction.title_officer.present?
      people_data << {
        type: "title_officer",
        name: transaction.title_officer,
        email: nil,
        phone: nil
      }
    end

    if transaction.escrow_officer.present? || transaction.escrow_agent_email.present?
      people_data << {
        type: "escrow_officer",
        name: transaction.escrow_officer,
        email: transaction.escrow_agent_email,
        phone: nil
      }
    end

    people_data
  end

  def parse_buyers_and_sellers(data)
    return data if data.is_a?(Hash)

    if data.is_a?(String)
      begin
        parsed = JSON.parse(data)
        parsed = JSON.parse(parsed) if parsed.is_a?(String)
        return parsed
      rescue JSON::ParserError
        return nil
      end
    end

    nil
  end

  def format_transactions(transactions)
    return "No recent transactions" if transactions.empty?

    transactions.map do |txn|
      task_summary = format_task_summary(txn[:tasks])
      people_summary = format_people_summary(txn[:people])

      base_info = "- Address: #{txn[:address]} | ID: #{txn[:id]} | Status: #{txn[:status]} | Amount: #{txn[:amount]&.to_s || 'N/A'} | Close: #{txn[:close_date] || 'TBD'}"
      base_info += " | CADET command: \"#{txn[:cadet_command]}\"" if txn[:cadet_command].present?

      if task_summary.present? || people_summary.present?
        additional_info = []
        additional_info << "Tasks: #{task_summary}" if task_summary.present?
        additional_info << "People: #{people_summary}" if people_summary.present?
        base_info += " | #{additional_info.join(' | ')}"
      end

      base_info
    end.join("\n")
  end

  def format_task_summary(tasks)
    return nil if tasks.empty?

    completed = tasks.count { |t| t[:completed] }
    total = tasks.count
    past_due = tasks.count { |t| t[:status] == "PAST_DUE" }

    summary = "#{completed}/#{total} completed"
    summary += " (#{past_due} past due)" if past_due > 0
    summary
  end

  def format_all_tasks(transactions)
    all_tasks = []

    transactions.each do |txn|
      next if txn[:tasks].empty?

      all_tasks << "\n=== Transaction: #{txn[:address]} (ID: #{txn[:id]}) ==="

      txn[:tasks].each do |task|
        due_date_str = if task[:due_date]
          begin
            Date.parse(task[:due_date].to_s).strftime("%B %d, %Y")
          rescue
            task[:due_date].to_s
          end
        else
          "No due date"
        end

        status_str = task[:status] || "Unknown"
        completed_str = task[:completed] ? "✓ Completed" : "○ Not completed"
        task_type = task[:transaction_task_type] || "TASK"

        task_line = "  - Task: #{task[:name]}"
        task_line += " | Type: #{task_type}"
        task_line += " | Description: #{task[:description]}" if task[:description].present?
        task_line += " | Due Date: #{due_date_str}"
        task_line += " | Status: #{status_str}"
        task_line += " | #{completed_str}"
        task_line += " | ID: #{task[:id]}" if task[:id]

        all_tasks << task_line
      end
    end

    return "No tasks found" if all_tasks.empty?
    all_tasks.join("\n")
  end

  def format_people_summary(people)
    return nil if people.empty?

    clients = people.count { |p| p[:type] == "client" }
    buyers = people.count { |p| p[:type] == "buyer" }
    sellers = people.count { |p| p[:type] == "seller" }

    parts = []
    parts << "#{clients} clients" if clients > 0
    parts << "#{buyers} buyers" if buyers > 0
    parts << "#{sellers} sellers" if sellers > 0

    parts.join(", ")
  end

  def format_teams(teams)
    return "No teams" if teams.empty?

    teams.map do |team|
      "- #{team[:name]} | Role: #{team[:role] || 'Member'} | Members: #{team[:members_count]}"
    end.join("\n")
  end

  def format_contacts(contacts)
    return "No recent contacts" if contacts.empty?

    contacts.map do |contact|
      "- #{contact[:name]} | #{contact[:email]} | #{contact[:phone] || 'No phone'}"
    end.join("\n")
  end

  def format_uploads(uploads)
    return "No recent uploads" if uploads.empty?

    uploads.map do |upload|
      status = upload[:ai_processing_status] == "completed" ? "Analyzed" : "Processing"
      "- #{upload[:filename] || 'Unknown file'} | Status: #{status} | Transaction: #{upload[:related_transaction_address] || 'None'}"
    end.join("\n")
  end

  def format_urgent_tasks(urgent_tasks)
    return "No urgent tasks at the moment. Great job staying on top of things!" if urgent_tasks.empty?

    past_due = urgent_tasks.select { |t| t[:status] == "PAST_DUE" }
    coming_up = urgent_tasks.select { |t| t[:status] == "COMING_UP" }

    output = []

    if past_due.any?
      output << "PAST DUE TASKS (#{past_due.count}):"
      past_due.each do |task|
        output << "  - #{task[:task_name]}"
        output << "    Transaction: #{task[:transaction][:address]}"
        output << "    Due Date: #{task[:due_date_formatted]} (#{task[:days_text]})"
        output << "    Description: #{task[:task_description]}" if task[:task_description].present?
        output << "    Task ID: #{task[:task_id]}"
        output << ""
      end
    end

    if coming_up.any?
      output << "COMING UP TASKS (#{coming_up.count}):"
      coming_up.each do |task|
        output << "  - #{task[:task_name]}"
        output << "    Transaction: #{task[:transaction][:address]}"
        output << "    Due Date: #{task[:due_date_formatted]} (#{task[:days_text]})"
        output << "    Description: #{task[:task_description]}" if task[:task_description].present?
        output << "    Task ID: #{task[:task_id]}"
        output << ""
      end
    end

    if urgent_tasks.any?
      most_urgent = urgent_tasks.first
      output << "MOST URGENT TASK:"
      output << "  - #{most_urgent[:task_name]} for transaction at #{most_urgent[:transaction][:address]}"
      output << "  - Due: #{most_urgent[:due_date_formatted]} (#{most_urgent[:days_text]})"
      output << "  - Status: #{most_urgent[:status]}"
    end

    output.join("\n")
  end

  def update_chat_title_if_needed(user_chat, user_message)
    return unless user_chat.messages.count == 1

    title = generate_chat_title(user_message)
    user_chat.update!(title: title)
  end

  def generate_chat_title(user_message)
    words = user_message.split
    if words.length <= 4
      user_message
    else
      "#{words.first(4).join(' ')}..."
    end
  end

  def available_functions
    [
      {
        type: "function",
        function: {
          name: "get_urgent_tasks",
          description: "Get urgent, past due, or upcoming tasks for the current user. Returns detailed information about tasks including their IDs, names, descriptions, due dates, status, and full transaction details (transaction ID, address, amount, date, category, description).",
          parameters: {
            type: "object",
            properties: {},
            required: []
          }
        }
      },
      {
        type: "function",
        function: {
          name: "get_my_transactions",
          description: "Get all active transactions for the current user. Returns a list of all transactions that are active and not deleted, including their addresses, amounts, dates, categories, and descriptions.",
          parameters: {
            type: "object",
            properties: {},
            required: []
          }
        }
      },
      {
        type: "function",
        function: {
          name: "get_transaction_details",
          description: "Get detailed information about a specific transaction by its ID or address. Returns the transaction address, amount, date, category, description, escrow information, buyers/sellers, people, and all associated tasks. When the user provides a transaction ID (e.g. UUID from the app like '360bbda5-1076-4539-92e2-1776e90848cf', or text like 'ID: <uuid>'), ALWAYS pass it as transaction_id. Do NOT call get_my_transactions to list all transactions when the user already gave a specific transaction ID. Search by transaction_id (UUID) or by address; if both are provided, transaction_id takes precedence.",
          parameters: {
            type: "object",
            properties: {
              transaction_id: {
                type: "string",
                description: "The UUID of the transaction (e.g. 360bbda5-1076-4539-92e2-1776e90848cf). Use this when the user provides or references a transaction ID. Either transaction_id or address is required."
              },
              address: {
                type: "string",
                description: "The street address of the transaction (e.g. '123 Main St'). Only use for address search when the user did NOT provide a transaction UUID. Either transaction_id or address is required."
              }
            },
            required: []
          }
        }
      },
      {
        type: "function",
        function: {
          name: "get_task_details",
          description: "Get detailed information about a specific task by its ID. Returns the task name, description, due date, status, completion status, and full transaction details.",
          parameters: {
            type: "object",
            properties: {
              task_id: {
                type: "string",
                description: "The UUID of the task to get details for (required)."
              }
            },
            required: [ "task_id" ]
          }
        }
      },
      {
        type: "function",
        function: {
          name: "complete_task",
          description: "Mark a transaction task as complete. Use this when the user wants to mark a specific task as done.",
          parameters: {
            type: "object",
            properties: {
              task_id: {
                type: "string",
                description: "The UUID of the task to mark as complete (required)."
              }
            },
            required: [ "task_id" ]
          }
        }
      },
      {
        type: "function",
        function: {
          name: "get_transaction_people",
          description: "Get all people associated with a transaction (buyers, sellers, agents, lenders, title officers, etc.). Returns their names, emails, phone numbers, and roles.",
          parameters: {
            type: "object",
            properties: {
              transaction_id: {
                type: "string",
                description: "The UUID of the transaction to get people from (required)."
              }
            },
            required: [ "transaction_id" ]
          }
        }
      },
      {
        type: "function",
        function: {
          name: "get_contact_by_id",
          description: "Get contact information by contact ID. Returns the contact's name, email, phone number, and other details.",
          parameters: {
            type: "object",
            properties: {
              contact_id: {
                type: "string",
                description: "The UUID of the contact to get information for (required)."
              }
            },
            required: [ "contact_id" ]
          }
        }
      },
      {
        type: "function",
        function: {
          name: "search_contacts",
          description: "Search for contacts by name, email, phone number, or vendor type. Returns matching contacts with their IDs, names, emails, phone numbers, and vendor types. You can search for closer/escrow contacts by using vendor_type filter or by searching for names like 'closer', 'escrow', 'closing agent', etc.",
          parameters: {
            type: "object",
            properties: {
              query: {
                type: "string",
                description: "The search query to find contacts by name, email, or phone (optional if vendor_type is provided)."
              },
              vendor_type: {
                type: "string",
                description: "Filter contacts by vendor type (optional). Common values include 'closer', 'escrow', 'title', 'lender', etc. Use this to find all contacts of a specific type."
              }
            },
            required: []
          }
        }
      },
      {
        type: "function",
        function: {
          name: "get_closing_contacts",
          description: "Get all contacts with vendor_type 'Closing' or 'Escrow closer' as suggested contacts for escrow/closing agent selection. Use this automatically when the user wants to send an escrow email and no escrow email is found in the transaction data. Returns a list of closing contacts that can be presented as suggestions to the user.",
          parameters: {
            type: "object",
            properties: {},
            required: []
          }
        }
      },
      {
        type: "function",
        function: {
          name: "draft_message",
          description: "Draft an email or SMS message to a contact or a person from a transaction. This creates a draft that the user must confirm before sending. Use this when the user asks to send an email or SMS.",
          parameters: {
            type: "object",
            properties: {
              recipient_type: {
                type: "string",
                description: "The type of recipient: 'contact' for a contact, 'transaction_person' for someone from a transaction (required).",
                enum: [ "contact", "transaction_person" ]
              },
              contact_id: {
                type: "string",
                description: "The UUID of the contact (required if recipient_type is 'contact')."
              },
              transaction_id: {
                type: "string",
                description: "The UUID of the transaction (required if recipient_type is 'transaction_person')."
              },
              person_role: {
                type: "string",
                description: "The role of the person in the transaction: 'buyer', 'seller', 'agent', 'lender', 'title_officer', 'escrow_officer' (required if recipient_type is 'transaction_person').",
                enum: [ "buyer", "seller", "agent", "lender", "title_officer", "escrow_officer" ]
              },
              message_type: {
                type: "string",
                description: "The type of message: 'email' or 'sms' (required).",
                enum: [ "email", "sms" ]
              },
              subject: {
                type: "string",
                description: "The subject line for the email (required if message_type is 'email')."
              },
              body: {
                type: "string",
                description: "The message body/content (required)."
              }
            },
            required: [ "recipient_type", "message_type", "body" ]
          }
        }
      },
      {
        type: "function",
        function: {
          name: "draft_escrow_email",
          description: "Create a draft escrow email for a transaction that the user must review and approve before sending. This email includes all key transaction details, important dates, and contact information for all parties. Use this when the user wants to send an escrow draft email. IMPORTANT: Before using this tool, you must identify the closing agent/escrow agent and their email. Workflow: 1) Use get_transaction_details (with transaction_id or address) to get transaction info, 2) Check if escrow email is in buyers_and_sellers or people data, 3) If escrow_officer name exists but no email, use search_contacts with the escrow officer name, 4) If escrow email is still not found, AUTOMATICALLY call get_closing_contacts to get suggested closing contacts, 5) Also search for closer/escrow contacts using search_contacts with vendor_type filter, 6) Present all suggested contacts to the user, 7) Once the user selects a contact or provides an escrow_email, use this tool to create a draft for user approval.",
            parameters: {
              type: "object",
              properties: {
                transaction_id: {
                  type: "string",
                  description: "The UUID of the transaction to draft the escrow email for (required). Get this from get_urgent_tasks, get_my_transactions, or get_transaction_details (which can also be called with an address to find the transaction)."
                },
                escrow_email: {
                  type: "string",
                  description: "The email address of the escrow officer/closer/closing agent to send the email to (required). Find this by: 1) Checking the escrow_email field in transaction details first, 2) Checking buyers_and_sellers and people array, 3) Searching contacts by escrow officer name, 4) Searching contacts with vendor_type 'closer' or 'escrow', 5) Asking user if they want to search for an escrow agent contact. Only ask the user directly for the email if all search methods fail."
                }
              },
              required: [ "transaction_id", "escrow_email" ]
            }
          }
        },
      {
        type: "function",
        function: {
          name: "draft_congrats_next_steps_email",
          description: "Create a draft 'Congrats & Next Steps' email to the client (buyer or seller) for a transaction. Use this when the user accepts your offer to draft a congrats email after they sent the escrow draft. The draft will be sent to the client's email and the user must review and approve before sending.",
          parameters: {
            type: "object",
            properties: {
              transaction_id: {
                type: "string",
                description: "The UUID of the transaction (required)."
              },
              recipient_role: {
                type: "string",
                description: "Who to send the congrats email to: 'buyer' or 'seller' (required). Use the primary client; if the user has both, ask which one or use the first buyer.",
                enum: [ "buyer", "seller" ]
              }
            },
            required: [ "transaction_id", "recipient_role" ]
          }
        }
      },
      {
        type: "function",
        function: {
          name: "trigger_cadet_dotloop_fill",
          description: "Trigger the CADET Chrome extension to fill the active Dotloop tab with transaction data. Use whenever the user says their Dotloop command phrase or asks to fill Dotloop — including repeat requests for the same property. Requires the CADET extension and an open Dotloop form tab.",
          parameters: {
            type: "object",
            properties: {
              command: {
                type: "string",
                description: "The user's CADET command phrase (e.g. 'Dotloop oak street'). Use when the user provides the phrase."
              },
              transaction_id: {
                type: "string",
                description: "Transaction UUID. Use when the user refers to a transaction by ID or when context_transaction_id is set."
              }
            },
            required: []
          }
        }
      }
    ]
  end

  TRANSACTION_SCOPED_TOOLS = %w[
    get_transaction_details
    draft_escrow_email
    draft_congrats_next_steps_email
    draft_message
    trigger_cadet_dotloop_fill
  ].freeze

  def execute_function_call(function_name, arguments, context = nil)
    if context && context[:context_transaction_id].present? && TRANSACTION_SCOPED_TOOLS.include?(function_name)
      arguments = arguments.dup
      arguments["transaction_id"] ||= context[:context_transaction_id].to_s
    end
    case function_name
    when "get_urgent_tasks"
      get_urgent_tasks_result
    when "get_my_transactions"
      get_my_transactions_result
    when "get_transaction_details"
      get_transaction_details_result(arguments)
    when "get_task_details"
      get_task_details_result(arguments)
    when "complete_task"
      complete_task_result(arguments)
    when "get_transaction_people"
      get_transaction_people_result(arguments)
    when "get_contact_by_id"
      get_contact_by_id_result(arguments)
    when "search_contacts"
      search_contacts_result(arguments)
    when "get_closing_contacts"
      get_closing_contacts_result(arguments)
    when "draft_message"
      draft_message_result(arguments)
    when "draft_escrow_email"
      draft_escrow_email_result(arguments)
    when "draft_congrats_next_steps_email"
      draft_congrats_next_steps_email_result(arguments)
    when "trigger_cadet_dotloop_fill"
      trigger_cadet_dotloop_fill_result(arguments, context)
    else
      Rails.logger.warn "Unknown function: #{function_name}"
      "I completed the #{function_name} action."
    end
  rescue => e
    Rails.logger.error "Error executing function #{function_name}: #{e.message}"
    Rails.logger.error e.backtrace.join("\n") if e.backtrace
    "Sorry, I encountered an error while executing #{function_name}. #{e.message}"
  end

  def get_urgent_tasks_result
    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

    team_member_user_ids = []
    if team_ids.any?
      @user.team_users.where(role: [ :manager, :owner ]).each do |team_user|
        team_member_user_ids.concat(team_user.team.users.pluck(:id))
      end
      team_member_user_ids.uniq!
    end

    pending_upload_transaction_ids = UserUpload.joins(:related_transaction)
                                                .where(
                                                  "(extraction_status IN (?) OR ai_processing_status IN (?))",
                                                  [ UserUpload.extraction_statuses[:pending], UserUpload.extraction_statuses[:extracting] ],
                                                  [ UserUpload.ai_processing_statuses[:not_processed], UserUpload.ai_processing_statuses[:processing] ]
                                                )
                                                .where.not(related_transaction_id: nil)
                                                .where(transactions: { is_active: true, deleted: false })
                                                .where("transactions.deleted_at IS NULL")
                                                .where("transactions.user_id = ? OR transactions.team_id IN (?)", @user.id, team_ids.any? ? team_ids : [ "00000000-0000-0000-0000-000000000000" ])
                                                .pluck(:related_transaction_id)
                                                .uniq

    base_query = TransactionTask.joins(:parent_transaction)
                                 .where(status: [ "PAST_DUE", "COMING_UP" ])
                                 .where(completed: false)
                                 .where(parent_transactions: {
                                   is_active: true,
                                   deleted: false
                                 })
                                 .where("parent_transactions.deleted_at IS NULL")

    base_query = base_query.where.not(parent_transactions: { id: pending_upload_transaction_ids }) if pending_upload_transaction_ids.any?

    if team_ids.any? || team_member_user_ids.any?
      conditions = []
      params = []

      conditions << "parent_transactions.user_id = ?"
      params << @user.id

      if team_ids.any?
        conditions << "parent_transactions.team_id IN (?)"
        params << team_ids
      end

      if team_member_user_ids.any?
        conditions << "parent_transactions.user_id IN (?)"
        params << team_member_user_ids
      end

      sql_condition = conditions.join(" OR ")
      urgent_tasks = base_query.where(sql_condition, *params).order(due_date: :asc).limit(10)
    else
      urgent_tasks = base_query.where(
        parent_transactions: {
          user_id: @user.id
        }
      ).order(due_date: :asc).limit(10)
    end

    if urgent_tasks.any?
      task_details = urgent_tasks.filter_map do |task|
        transaction = task.parent_transaction

        next nil unless transaction.present?
        next nil unless transaction.is_active?
        next nil if transaction.deleted?
        next nil if transaction.deleted_at.present?

        {
          task_id: task.id.to_s,
          task_name: task.name || "Unnamed task",
          task_description: task.description,
          due_date: task.due_date&.iso8601,
          due_date_formatted: task.due_date&.strftime("%B %d, %Y"),
          status: task.status,
          completed: task.completed,
          transaction: {
            transaction_id: transaction.id.to_s,
            address: transaction.address || "No address",
            amount: transaction.amount,
            date: transaction.date&.iso8601,
            category: transaction.transaction_category,
            description: transaction.description
          }
        }
      end

      {
        task_count: task_details.count,
        tasks: task_details
      }.to_json
    else
      { task_count: 0, tasks: [] }.to_json
    end
  rescue => e
    Rails.logger.error "Error fetching urgent tasks: #{e.message}"
    { error: "Sorry, I couldn't fetch your urgent tasks. Please try again." }.to_json
  end

  def get_my_transactions_result
    pending_upload_transaction_ids = UserUpload.joins(:related_transaction)
                                                .where(
                                                  "(extraction_status IN (?) OR ai_processing_status IN (?))",
                                                  [ UserUpload.extraction_statuses[:pending], UserUpload.extraction_statuses[:extracting] ],
                                                  [ UserUpload.ai_processing_statuses[:not_processed], UserUpload.ai_processing_statuses[:processing] ]
                                                )
                                                .where.not(related_transaction_id: nil)
                                                .where(transactions: {
                                                  user_id: @user.id,
                                                  is_active: true,
                                                  deleted: false
                                                })
                                                .where("transactions.deleted_at IS NULL")
                                                .pluck(:related_transaction_id)
                                                .uniq

    query = Transaction.where(
      user_id: @user.id,
      is_active: true,
      deleted: false
    )
    .where("deleted_at IS NULL")
    query = query.where.not(id: pending_upload_transaction_ids) if pending_upload_transaction_ids.any?
    transactions = query.order(date: :desc, created_at: :desc)

    valid_transactions = transactions.select do |transaction|
      transaction.user_id == @user.id &&
      transaction.is_active? &&
      !transaction.deleted? &&
      transaction.deleted_at.nil?
    end

    transaction_details = valid_transactions.map do |transaction|
      {
        transaction_id: transaction.id.to_s,
        address: transaction.address || "No address",
        amount: transaction.amount,
        date: transaction.date&.iso8601,
        date_formatted: transaction.date&.strftime("%B %d, %Y"),
        category: transaction.transaction_category,
        description: transaction.description || "No description"
      }
    end

    {
      transaction_count: transaction_details.count,
      transactions: transaction_details
    }.to_json
  rescue => e
    Rails.logger.error "Error fetching transactions: #{e.message}"
    { error: "Sorry, I couldn't fetch your transactions. Please try again." }.to_json
  end

  UUID_REGEX = /\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z/.freeze
  UUID_EXTRACT_REGEX = /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/.freeze

  def get_transaction_details_result(arguments)
    raw_transaction_id = arguments["transaction_id"] || arguments[:transaction_id]
    raw_address = arguments["address"] || arguments[:address]

    transaction_id = normalize_transaction_id(raw_transaction_id)
    address = raw_address.presence && raw_address.is_a?(String) ? raw_address.strip : raw_address

    if transaction_id.blank? && address.present? && (extracted = extract_uuid(address))
      transaction_id = extracted
      address = nil
    end

    if transaction_id.blank? && address.blank?
      return { error: "I need either a transaction ID or an address to get transaction details." }.to_json
    end

    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

    team_member_user_ids = []
    if team_ids.any?
      @user.team_users.where(role: [ :manager, :owner ]).each do |team_user|
        team_member_user_ids.concat(team_user.team.users.pluck(:id))
      end
      team_member_user_ids.uniq!
    end

    pending_upload_transaction_ids = UserUpload.joins(:related_transaction)
                                                .where(
                                                  "(extraction_status IN (?) OR ai_processing_status IN (?))",
                                                  [ UserUpload.extraction_statuses[:pending], UserUpload.extraction_statuses[:extracting] ],
                                                  [ UserUpload.ai_processing_statuses[:not_processed], UserUpload.ai_processing_statuses[:processing] ]
                                                )
                                                .where.not(related_transaction_id: nil)
                                                .where(transactions: { is_active: true, deleted: false })
                                                .where("transactions.deleted_at IS NULL")
                                                .where("transactions.user_id = ? OR transactions.team_id IN (?)", @user.id, team_ids.any? ? team_ids : [ "00000000-0000-0000-0000-000000000000" ])
                                                .pluck(:related_transaction_id)
                                                .uniq

    transaction = if transaction_id.present?
      if team_ids.any? || team_member_user_ids.any?
        conditions = []
        params = []

        conditions << "id = ? AND user_id = ? AND is_active = ? AND deleted = ? AND deleted_at IS NULL"
        params << transaction_id
        params << @user.id
        params << true
        params << false

        if team_ids.any?
          conditions << "id = ? AND team_id IN (?) AND is_active = ? AND deleted = ? AND deleted_at IS NULL"
          params << transaction_id
          params << team_ids
          params << true
          params << false
        end

        if team_member_user_ids.any?
          conditions << "id = ? AND user_id IN (?) AND is_active = ? AND deleted = ? AND deleted_at IS NULL"
          params << transaction_id
          params << team_member_user_ids
          params << true
          params << false
        end

        sql_condition = conditions.join(" OR ")
        query = Transaction.where(sql_condition, *params)
        # NOTE: Removed pending_upload_transaction_ids filter here to allow
        # immediate access to newly created transactions (e.g., "Open Escrow" flow)
        query.first
      else
        Transaction.where(
          id: transaction_id,
          user_id: @user.id,
          is_active: true,
          deleted: false
        )
        .where("deleted_at IS NULL")
        .first
      end
    elsif address.present?
      base_query = Transaction.where(is_active: true, deleted: false)
                              .where("deleted_at IS NULL")
                              .where("LOWER(address) LIKE ?", "%#{address.downcase}%")

      if team_ids.any? || team_member_user_ids.any?
        conditions = []
        params = []

        conditions << "user_id = ?"
        params << @user.id

        if team_ids.any?
          conditions << "team_id IN (?)"
          params << team_ids
        end

        if team_member_user_ids.any?
          conditions << "user_id IN (?)"
          params << team_member_user_ids
        end

        sql_condition = conditions.join(" OR ")
        base_query = base_query.where(sql_condition, *params)
      else
        base_query = base_query.where(user_id: @user.id)
      end

      base_query = base_query.where.not(id: pending_upload_transaction_ids) if pending_upload_transaction_ids.any?

      matching_count = base_query.count
      if matching_count > 1
        return { error: "I found multiple transactions matching the address '#{address}'. Please provide the transaction ID to get specific details. You can use get_my_transactions to see all your transactions." }.to_json
      end

      transaction = base_query.first
    end

    unless transaction
      if transaction_id.present?
        return { error: "I couldn't find a transaction with ID #{transaction_id} or you don't have access to it. Please check the ID is correct (it should be a UUID like 360bbda5-1076-4539-92e2-1776e90848cf)." }.to_json
      end
      return { error: "I couldn't find a transaction matching the address '#{address}'. Please provide the transaction ID (UUID) to get details for a specific transaction." }.to_json
    end

    Rails.logger.info "get_transaction_details: Transaction FOUND - id=#{transaction.id}, address=#{transaction.address}"

    tasks = transaction.transaction_tasks.order(due_date: :asc).map do |task|
      {
        task_id: task.id.to_s,
        task_name: task.name || "Unnamed task",
        task_description: task.description,
        due_date: task.due_date&.iso8601,
        due_date_formatted: task.due_date&.strftime("%B %d, %Y"),
        status: task.status,
        completed: task.completed
      }
    end

    people = get_transaction_people_data(transaction)

    {
      transaction_id: transaction.id.to_s,
      address: transaction.address || "No address",
      amount: transaction.amount,
      date: transaction.date&.iso8601,
      date_formatted: transaction.date&.strftime("%B %d, %Y"),
      category: transaction.transaction_category,
      description: transaction.description || "No description",
      tasks: tasks,
      task_count: tasks.length,
      escrow_officer: transaction.escrow_officer,
      escrow_email: transaction.escrow_agent_email,
      escrow_address: transaction.escrow_address,
      lender: transaction.lender,
      agent_name: transaction.agent_name,
      agent_email: transaction.agent_email,
      title_officer: transaction.title_officer,
      buyers_and_sellers: transaction.buyers_and_sellers,
      people: people,
      people_count: people.length
    }.to_json
  rescue => e
    Rails.logger.error "Error fetching transaction details: #{e.message}"
    { error: "Sorry, I couldn't fetch the transaction details. #{e.message}" }.to_json
  end

  def normalize_transaction_id(value)
    return nil if value.blank?
    str = value.to_s.strip
    return str.downcase if str.match?(UUID_REGEX)
    extract_uuid(str)
  end

  def extract_uuid(str)
    return nil if str.blank?
    match = str.to_s.strip.match(UUID_EXTRACT_REGEX)
    match ? match[0].downcase : nil
  end

  def get_task_details_result(arguments)
    task_id = arguments["task_id"] || arguments[:task_id]

    if task_id.blank?
      return { error: "I need a task ID to get task details." }.to_json
    end

    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

    team_member_user_ids = []
    if team_ids.any?
      @user.team_users.where(role: [ :manager, :owner ]).each do |team_user|
        team_member_user_ids.concat(team_user.team.users.pluck(:id))
      end
      team_member_user_ids.uniq!
    end

    pending_upload_transaction_ids = UserUpload.joins(:related_transaction)
                                                .where(
                                                  "(extraction_status IN (?) OR ai_processing_status IN (?))",
                                                  [ UserUpload.extraction_statuses[:pending], UserUpload.extraction_statuses[:extracting] ],
                                                  [ UserUpload.ai_processing_statuses[:not_processed], UserUpload.ai_processing_statuses[:processing] ]
                                                )
                                                .where.not(related_transaction_id: nil)
                                                .where(transactions: { is_active: true, deleted: false })
                                                .where("transactions.deleted_at IS NULL")
                                                .where("transactions.user_id = ? OR transactions.team_id IN (?)", @user.id, team_ids.any? ? team_ids : [ "00000000-0000-0000-0000-000000000000" ])
                                                .pluck(:related_transaction_id)
                                                .uniq

    base_query = TransactionTask.joins(:parent_transaction)
                                 .where(id: task_id)
                                 .where(parent_transactions: {
                                   is_active: true,
                                   deleted: false
                                 })
                                 .where("parent_transactions.deleted_at IS NULL")

    base_query = base_query.where.not(parent_transactions: { id: pending_upload_transaction_ids }) if pending_upload_transaction_ids.any?

    task = if team_ids.any? || team_member_user_ids.any?
      conditions = []
      params = []

      conditions << "parent_transactions.user_id = ?"
      params << @user.id

      if team_ids.any?
        conditions << "parent_transactions.team_id IN (?)"
        params << team_ids
      end

      if team_member_user_ids.any?
        conditions << "parent_transactions.user_id IN (?)"
        params << team_member_user_ids
      end

      sql_condition = conditions.join(" OR ")
      base_query.where(sql_condition, *params).first
    else
      base_query.where(parent_transactions: { user_id: @user.id }).first
    end

    unless task
      return { error: "I couldn't find a task with ID #{task_id} or you don't have access to it." }.to_json
    end

    transaction = task.parent_transaction

    {
      task_id: task.id.to_s,
      task_name: task.name || "Unnamed task",
      task_description: task.description,
      due_date: task.due_date&.iso8601,
      due_date_formatted: task.due_date&.strftime("%B %d, %Y"),
      status: task.status,
      completed: task.completed,
      transaction: {
        transaction_id: transaction&.id.to_s,
        address: transaction&.address || "No address",
        amount: transaction&.amount,
        date: transaction&.date&.iso8601,
        category: transaction&.transaction_category,
        description: transaction&.description
      }
    }.to_json
  rescue => e
    Rails.logger.error "Error fetching task details: #{e.message}"
    { error: "Sorry, I couldn't fetch the task details. #{e.message}" }.to_json
  end

  def complete_task_result(arguments)
    task_id = arguments["task_id"] || arguments[:task_id]

    if task_id.blank?
      return { error: "I need a task ID to mark it as complete." }.to_json
    end

    task_id_str = task_id.to_s.strip

    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

    team_member_user_ids = []
    if team_ids.any?
      @user.team_users.where(role: [ :manager, :owner ]).each do |team_user|
        team_member_user_ids.concat(team_user.team.users.pluck(:id))
      end
      team_member_user_ids.uniq!
    end

    pending_upload_transaction_ids = UserUpload.joins(:related_transaction)
                                                .where(
                                                  "(extraction_status IN (?) OR ai_processing_status IN (?))",
                                                  [ UserUpload.extraction_statuses[:pending], UserUpload.extraction_statuses[:extracting] ],
                                                  [ UserUpload.ai_processing_statuses[:not_processed], UserUpload.ai_processing_statuses[:processing] ]
                                                )
                                                .where.not(related_transaction_id: nil)
                                                .where(transactions: { is_active: true, deleted: false })
                                                .where("transactions.deleted_at IS NULL")
                                                .where("transactions.user_id = ? OR transactions.team_id IN (?)", @user.id, team_ids.any? ? team_ids : [ "00000000-0000-0000-0000-000000000000" ])
                                                .pluck(:related_transaction_id)
                                                .uniq

    base_query = TransactionTask.joins(:parent_transaction)
                                 .where(id: task_id_str)
                                 .where(parent_transactions: {
                                   is_active: true,
                                   deleted: false
                                 })
                                 .where("parent_transactions.deleted_at IS NULL")

    base_query = base_query.where.not(parent_transactions: { id: pending_upload_transaction_ids }) if pending_upload_transaction_ids.any?

    task = if team_ids.any? || team_member_user_ids.any?
      conditions = []
      params = []

      conditions << "parent_transactions.user_id = ?"
      params << @user.id

      if team_ids.any?
        conditions << "parent_transactions.team_id IN (?)"
        params << team_ids
      end

      if team_member_user_ids.any?
        conditions << "parent_transactions.user_id IN (?)"
        params << team_member_user_ids
      end

      sql_condition = conditions.join(" OR ")
      base_query.where(sql_condition, *params).first
    else
      base_query.where(parent_transactions: { user_id: @user.id }).first
    end

    unless task
      return { error: "I couldn't find task #{task_id_str} or you don't have access to it." }.to_json
    end

    if task.completed?
      return { message: "Task #{task_id_str}, #{task.name}, is already marked as complete." }.to_json
    end

    task.update!(completed: true)

    transaction = task.parent_transaction
    transaction_address = transaction&.address.presence || "unknown address"
    task_name = task.name.presence || "Unnamed task"

    { message: "Marked task #{task_id_str}, #{task_name}, as complete for the transaction at #{transaction_address}." }.to_json
  rescue => e
    Rails.logger.error "Error completing task: #{e.message}"
    { error: "Sorry, I couldn't complete the task. Please try again." }.to_json
  end

  def get_transaction_people_result(arguments)
    transaction_id = arguments["transaction_id"] || arguments[:transaction_id]

    if transaction_id.blank?
      return { error: "I need a transaction ID to get people from the transaction." }.to_json
    end

    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

    transaction_query = Transaction.where(
      id: transaction_id,
      is_active: true,
      deleted: false
    ).where("deleted_at IS NULL")

    if team_ids.any?
      transaction_query = transaction_query.where("user_id = ? OR team_id IN (?)", @user.id, team_ids)
    else
      transaction_query = transaction_query.where(user_id: @user.id)
    end

    transaction = transaction_query.first

    unless transaction
      return { error: "I couldn't find a transaction with ID #{transaction_id} or you don't have access to it." }.to_json
    end

    people = []

    if transaction.buyers_and_sellers.present?
      buyers_sellers_data = parse_buyers_and_sellers(transaction.buyers_and_sellers)

      if buyers_sellers_data
        if buyers_sellers_data["buyers"].present?
          buyers_sellers_data["buyers"].each do |buyer|
            people << {
              role: "buyer",
              name: [ buyer["firstName"], buyer["lastName"] ].compact.join(" "),
              email: buyer["email"],
              phone: buyer["phone"] || buyer["phoneNumber"],
              representing: buyer["representing"]
            }
          end
        end

        if buyers_sellers_data["sellers"].present?
          buyers_sellers_data["sellers"].each do |seller|
            people << {
              role: "seller",
              name: [ seller["firstName"], seller["lastName"] ].compact.join(" "),
              email: seller["email"],
              phone: seller["phone"] || seller["phoneNumber"],
              representing: seller["representing"]
            }
          end
        end
      end
    end

    if transaction.agent_name.present? || transaction.agent_email.present?
      people << {
        role: "agent",
        name: transaction.agent_name,
        email: transaction.agent_email,
        phone: transaction.agent_phone
      }
    end

    if transaction.lender.present?
      lender_data = if transaction.lender.is_a?(String)
        begin
          JSON.parse(transaction.lender)
        rescue
          { name: transaction.lender }
        end
      else
        transaction.lender
      end

      people << {
        role: "lender",
        name: lender_data.is_a?(Hash) ? (lender_data["name"] || lender_data["firstName"]) : lender_data,
        email: lender_data.is_a?(Hash) ? lender_data["email"] : nil,
        phone: lender_data.is_a?(Hash) ? (lender_data["phone"] || lender_data["phoneNumber"]) : nil
      }
    end

    if transaction.title_officer.present?
      people << {
        role: "title_officer",
        name: transaction.title_officer,
        email: nil,
        phone: nil
      }
    end

    if transaction.escrow_officer.present? || transaction.escrow_agent_email.present?
      people << {
        role: "escrow_officer",
        name: transaction.escrow_officer,
        email: transaction.escrow_agent_email,
        phone: nil
      }
    end

    {
      transaction_id: transaction.id.to_s,
      transaction_address: transaction.address || "No address",
      people: people,
      people_count: people.length
    }.to_json
  rescue => e
    Rails.logger.error "Error fetching transaction people: #{e.message}"
    { error: "Sorry, I couldn't fetch the transaction people. #{e.message}" }.to_json
  end

  def get_contact_by_id_result(arguments)
    contact_id = arguments["contact_id"] || arguments[:contact_id]

    if contact_id.blank?
      return { error: "I need a contact ID to get contact information." }.to_json
    end

    contact = @user.contacts.find_by(id: contact_id)

    unless contact
      return { error: "I couldn't find a contact with ID #{contact_id} or you don't have access to it." }.to_json
    end

    {
      contact_id: contact.id.to_s,
      name: contact.display_name,
      individual_name: contact.individual_name,
      company_name: contact.company_name,
      email: contact.email,
      phone: contact.phone_number,
      vendor_type: contact.vendor_type
    }.to_json
  rescue => e
    Rails.logger.error "Error fetching contact: #{e.message}"
    { error: "Sorry, I couldn't fetch the contact. #{e.message}" }.to_json
  end

  def search_contacts_result(arguments)
    query = arguments["query"] || arguments[:query]
    vendor_type = arguments["vendor_type"] || arguments[:vendor_type]

    if query.blank? && vendor_type.blank?
      return { error: "I need either a search query or vendor_type to find contacts." }.to_json
    end

    contacts = @user.contacts
    contacts = contacts.search(query) if query.present?
    contacts = contacts.by_vendor_type(vendor_type) if vendor_type.present?
    contacts = contacts.limit(10)

    contact_results = contacts.map do |contact|
      {
        contact_id: contact.id.to_s,
        name: contact.display_name,
        individual_name: contact.individual_name,
        company_name: contact.company_name,
        email: contact.email,
        phone: contact.phone_number,
        vendor_type: contact.vendor_type
      }
    end

    {
      query: query,
      vendor_type: vendor_type,
      contacts: contact_results,
      contact_count: contact_results.length
    }.to_json
  rescue => e
    Rails.logger.error "Error searching contacts: #{e.message}"
    { error: "Sorry, I couldn't search for contacts. #{e.message}" }.to_json
  end

  def get_closing_contacts_result(arguments)
    closing_contacts = @user.contacts.where(vendor_type: [ "Closing", "Escrow closer" ]).limit(20)

    contact_results = closing_contacts.map do |contact|
      {
        contact_id: contact.id.to_s,
        name: contact.display_name,
        individual_name: contact.individual_name,
        company_name: contact.company_name,
        email: contact.email,
        phone: contact.phone_number,
        vendor_type: contact.vendor_type
      }
    end

    {
      contacts: contact_results,
      contact_count: contact_results.length,
      message: contact_results.any? ? "Found #{contact_results.length} closing contact(s) that can be used as escrow/closing agents." : "No closing contacts found in your contacts."
    }.to_json
  rescue => e
    Rails.logger.error "Error fetching closing contacts: #{e.message}"
    { error: "Sorry, I couldn't fetch closing contacts. #{e.message}" }.to_json
  end

  def draft_message_result(arguments)
    recipient_type = arguments["recipient_type"] || arguments[:recipient_type]
    message_type = arguments["message_type"] || arguments[:message_type]
    body = arguments["body"] || arguments[:body]
    subject = arguments["subject"] || arguments[:subject]

    if recipient_type.blank? || message_type.blank? || body.blank?
      return { error: "I need recipient_type, message_type, and body to draft a message." }.to_json
    end

    if message_type == "email" && subject.blank?
      return { error: "I need a subject line for email messages." }.to_json
    end

    recipient_name = nil
    recipient_email = nil
    recipient_phone = nil
    contact_id = nil
    transaction_id = nil
    recipient_role = nil

    if recipient_type == "contact"
      contact_id = arguments["contact_id"] || arguments[:contact_id]
      if contact_id.blank?
        return { error: "I need a contact_id when recipient_type is 'contact'." }.to_json
      end

      contact = @user.contacts.find_by(id: contact_id)
      unless contact
        return { error: "I couldn't find a contact with ID #{contact_id}." }.to_json
      end

      recipient_name = contact.display_name
      recipient_email = contact.email
      recipient_phone = contact.phone_number

      if message_type == "email" && recipient_email.blank?
        return { error: "The contact #{recipient_name} doesn't have an email address. I can't send an email to them." }.to_json
      end

      if message_type == "sms" && recipient_phone.blank?
        return { error: "The contact #{recipient_name} doesn't have a phone number. I can't send an SMS to them." }.to_json
      end
    elsif recipient_type == "transaction_person"
      transaction_id = arguments["transaction_id"] || arguments[:transaction_id]
      person_role = arguments["person_role"] || arguments[:person_role]

      if transaction_id.blank? || person_role.blank?
        return { error: "I need transaction_id and person_role when recipient_type is 'transaction_person'." }.to_json
      end

      team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

      transaction = Transaction.where(
        id: transaction_id,
        is_active: true,
        deleted: false
      ).where("deleted_at IS NULL")
       .where("user_id = ? OR team_id IN (?)", @user.id, team_ids.any? ? team_ids : [ "00000000-0000-0000-0000-000000000000" ])
       .first

      unless transaction
        return { error: "I couldn't find a transaction with ID #{transaction_id} or you don't have access to it." }.to_json
      end

      person_found = false

      case person_role
      when "buyer", "seller"
        if transaction.buyers_and_sellers.present?
          buyers_sellers_data = parse_buyers_and_sellers(transaction.buyers_and_sellers)
          if buyers_sellers_data
            people_array = person_role == "buyer" ? buyers_sellers_data["buyers"] : buyers_sellers_data["sellers"]
            if people_array.present? && people_array.length > 0
              person = people_array.first
              recipient_name = [ person["firstName"], person["lastName"] ].compact.join(" ")
              recipient_email = person["email"]
              recipient_phone = person["phone"] || person["phoneNumber"]
              recipient_role = person_role
              person_found = true
            end
          end
        end
      when "agent"
        if transaction.agent_name.present?
          recipient_name = transaction.agent_name
          recipient_email = transaction.agent_email
          recipient_phone = transaction.agent_phone
          recipient_role = "agent"
          person_found = true
        end
      when "lender"
        if transaction.lender.present?
          lender_data = if transaction.lender.is_a?(String)
            begin
              JSON.parse(transaction.lender)
            rescue
              { name: transaction.lender }
            end
          else
            transaction.lender
          end

          recipient_name = lender_data.is_a?(Hash) ? (lender_data["name"] || lender_data["firstName"]) : lender_data
          recipient_email = lender_data.is_a?(Hash) ? lender_data["email"] : nil
          recipient_phone = lender_data.is_a?(Hash) ? (lender_data["phone"] || lender_data["phoneNumber"]) : nil
          recipient_role = "lender"
          person_found = true
        end
      when "title_officer"
        if transaction.title_officer.present?
          recipient_name = transaction.title_officer
          recipient_email = nil
          recipient_phone = nil
          recipient_role = "title_officer"
          person_found = true
        end
      when "escrow_officer"
        if transaction.escrow_officer.present? || transaction.escrow_agent_email.present?
          recipient_name = transaction.escrow_officer
          recipient_email = transaction.escrow_agent_email
          recipient_phone = nil
          recipient_role = "escrow_officer"
          person_found = true
        end
      end

      unless person_found
        return { error: "I couldn't find a #{person_role} for transaction #{transaction_id}." }.to_json
      end

      if message_type == "email" && recipient_email.blank?
        return { error: "The #{person_role} #{recipient_name} doesn't have an email address. I can't send an email to them." }.to_json
      end

      if message_type == "sms" && recipient_phone.blank?
        return { error: "The #{person_role} #{recipient_name} doesn't have a phone number. I can't send an SMS to them." }.to_json
      end
    else
      return { error: "Invalid recipient_type. Must be 'contact' or 'transaction_person'." }.to_json
    end

    draft = MessageDraft.create!(
      user: @user,
      contact_id: contact_id,
      transaction_id: transaction_id,
      recipient_name: recipient_name,
      recipient_email: recipient_email,
      recipient_phone: recipient_phone,
      message_type: message_type,
      subject: subject,
      body: body,
      status: :pending,
      recipient_type: recipient_role || recipient_type
    )

    broadcast_message_draft(draft)

    {
      draft_id: draft.id.to_s,
      message: "I've drafted a #{message_type.upcase} to #{recipient_name}. Please review and confirm to send it.",
      recipient: {
        name: recipient_name,
        email: recipient_email,
        phone: recipient_phone
      },
      message_type: message_type,
      subject: subject,
      body: body,
      requires_confirmation: true
    }.to_json
  rescue => e
    Rails.logger.error "Error drafting message: #{e.message}"
    Rails.logger.error e.backtrace.join("\n") if e.backtrace
    { error: "Sorry, I couldn't draft the message. #{e.message}" }.to_json
  end

  def try_cadet_fill_fast_path(user_chat, user_message)
    cadet_service = CadetFillService.new(@user)
    normalized = user_message.to_s.strip.downcase.squeeze(" ")
    return nil unless normalized.match?(/\A(?:dotloop|pinpoint|fill\s+dotloop|run\s+cadet|cadet)\b/)

    transaction = cadet_service.resolve_command(
      user_message,
      context_transaction_id: user_chat.context_transaction_id
    )

    unless transaction
      commands = cadet_service.format_cadet_commands(cadet_service.cadet_commands_for_context)
      return "I couldn't find a transaction with that CADET command. Available commands:\n#{commands}"
    end

    result = JSON.parse(trigger_cadet_fill_for_transaction(user_chat, transaction, cadet_service))
    result["message"] || result["error"]
  rescue JSON::ParserError
    nil
  end

  def trigger_cadet_dotloop_fill_result(arguments, context = nil)
    cadet_service = CadetFillService.new(@user)
    command = arguments["command"] || arguments[:command]
    transaction_id = arguments["transaction_id"] || arguments[:transaction_id]
    transaction_id ||= context[:context_transaction_id] if context.present?

    transaction =
      if command.present?
        cadet_service.resolve_command(command, context_transaction_id: transaction_id)
      else
        cadet_service.resolve_by_transaction_id(transaction_id)
      end

    if transaction.blank?
      return {
        error: "I couldn't find a transaction with that CADET command. Set a command on the transaction first."
      }.to_json
    end

    user_chat = context[:user_chat] if context.is_a?(Hash)
    if user_chat.blank?
      return {
        success: true,
        transaction_id: transaction.id,
        address: transaction.address,
        cadet_command: transaction.cadet_command,
        message: "Found transaction for CADET command \"#{transaction.cadet_command}\". Ask the user to trigger fill from chat."
      }.to_json
    end

    trigger_cadet_fill_for_transaction(user_chat, transaction, cadet_service)
  end

  def trigger_cadet_fill_for_transaction(user_chat, transaction, cadet_service = nil)
    cadet_service ||= CadetFillService.new(@user)

    fill_result = cadet_service.request_fill(user_chat: user_chat, transaction: transaction, platform: "dotloop")
    unless fill_result[:success]
      error_message =
        case fill_result[:error]
        when :missing_command
          "This transaction does not have a CADET command configured yet."
        when :broadcast_failed
          "CADET fill signal failed to deliver. Check your connection and try again."
        else
          "I couldn't start the CADET fill. Please try again."
        end

      return { error: error_message }.to_json
    end

    address = transaction.address.presence || "this transaction"
    command = transaction.effective_cadet_command
    {
      success: true,
      transaction_id: transaction.id,
      address: address,
      cadet_command: command,
      message: "Starting another CADET fill for #{address}. Open or focus the correct Dotloop form tab — you can run this as many times as you need."
    }.to_json
  end

  def broadcast_message_draft(draft, cc_emails: nil)
    payload = {
      type: "message_draft_created",
      draft_id: draft.id.to_s,
      recipient: {
        name: draft.recipient_name,
        email: draft.recipient_email,
        phone: draft.recipient_phone
      },
      message_type: draft.message_type,
      subject: draft.subject,
      body: draft.body,
      requires_confirmation: true,
      timestamp: Time.current.iso8601
    }
    payload[:cc_emails] = cc_emails if cc_emails.present?
    ChatChannel.broadcast_to(@user, payload)
  rescue => e
    Rails.logger.error "Error broadcasting message draft: #{e.message}"
  end

  def draft_escrow_email_result(arguments)
    transaction_id = arguments["transaction_id"] || arguments[:transaction_id]
    escrow_email = arguments["escrow_email"] || arguments[:escrow_email]

    if transaction_id.blank?
      return { error: "I need a transaction ID to draft the escrow email. Please specify which transaction." }.to_json
    end

    if escrow_email.blank?
      return { error: "I need an escrow email address to draft the escrow email. Please provide the escrow officer's email address." }.to_json
    end

    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

    transaction = Transaction.where(
      id: transaction_id,
      is_active: true,
      deleted: false
    ).where("deleted_at IS NULL")
     .where("user_id = ? OR team_id IN (?)", @user.id, team_ids.any? ? team_ids : [ "00000000-0000-0000-0000-000000000000" ])
     .first

    unless transaction
      return { error: "I couldn't find a transaction with ID #{transaction_id} or you don't have access to it." }.to_json
    end

    cc_emails = collect_escrow_cc_emails(transaction, exclude_email: escrow_email)

    begin
      mail = EscrowDraftMailer.send_escrow_draft(
        transaction: transaction,
        to_email: escrow_email,
        cc_emails: cc_emails
      )

      email_body = mail.text_part ? mail.text_part.body.to_s : mail.body.to_s
      email_subject = mail.subject

      recipient_name = transaction.escrow_officer.presence || "Escrow Officer"

      draft = MessageDraft.create!(
        user: @user,
        transaction_id: transaction.id,
        recipient_name: recipient_name,
        recipient_email: escrow_email,
        recipient_phone: nil,
        message_type: "email",
        subject: email_subject,
        body: email_body,
        status: :pending,
        recipient_type: "escrow_officer"
      )

      broadcast_message_draft(draft, cc_emails: cc_emails)

      {
        draft_id: draft.id.to_s,
        message: "Draft created. Please review the draft card above and confirm to send or cancel.",
        recipient: {
          name: recipient_name,
          email: escrow_email
        },
        cc_emails: cc_emails,
        message_type: "email",
        subject: email_subject,
        body: email_body,
        requires_confirmation: true
      }.to_json
    rescue => e
      Rails.logger.error "Error drafting escrow email: #{e.message}"
      Rails.logger.error e.backtrace.join("\n") if e.backtrace
      { error: "Sorry, I couldn't draft the escrow email. #{e.message}" }.to_json
    end
  end

  def send_escrow_draft_email_result(arguments)
    transaction_id = arguments["transaction_id"] || arguments[:transaction_id]
    escrow_email = arguments["escrow_email"] || arguments[:escrow_email]

    if transaction_id.blank?
      return { error: "I need a transaction ID to send the escrow draft email. Please specify which transaction." }.to_json
    end

    if escrow_email.blank?
      return { error: "I need an escrow email address to send the escrow draft email. Please provide the escrow officer's email address." }.to_json
    end

    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

    transaction = Transaction.where(
      id: transaction_id,
      is_active: true,
      deleted: false
    ).where("deleted_at IS NULL")
     .where("user_id = ? OR team_id IN (?)", @user.id, team_ids.any? ? team_ids : [ "00000000-0000-0000-0000-000000000000" ])
     .first

    unless transaction
      return { error: "I couldn't find a transaction with ID #{transaction_id} or you don't have access to it." }.to_json
    end

    cc_emails = collect_escrow_cc_emails(transaction, exclude_email: escrow_email)

    begin
      mail = EscrowDraftMailer.send_escrow_draft(
        transaction: transaction,
        to_email: escrow_email,
        cc_emails: cc_emails
      )

      result = mail.deliver_now

      if result
        result_message = "Escrow draft email sent successfully to #{escrow_email} for transaction at #{transaction.address}."
        if cc_emails.any?
          result_message += " CC'd to: #{cc_emails.join(', ')}."
        end

        {
          success: true,
          message: result_message,
          transaction_id: transaction.id.to_s,
          address: transaction.address,
          escrow_email: escrow_email,
          cc_emails: cc_emails
        }.to_json
      else
        { error: "Failed to send escrow draft email. Please check your email configuration." }.to_json
      end
    rescue => e
      Rails.logger.error "Error sending escrow draft email: #{e.message}"
      Rails.logger.error e.backtrace.join("\n") if e.backtrace
      { error: "Sorry, I couldn't send the escrow draft email. #{e.message}" }.to_json
    end
  end

  def draft_congrats_next_steps_email_result(arguments)
    transaction_id = arguments["transaction_id"] || arguments[:transaction_id]
    recipient_role = arguments["recipient_role"] || arguments[:recipient_role]

    if transaction_id.blank? || recipient_role.blank?
      return { error: "I need transaction_id and recipient_role (buyer or seller) to draft the congrats email." }.to_json
    end

    unless %w[buyer seller].include?(recipient_role)
      return { error: "recipient_role must be 'buyer' or 'seller'." }.to_json
    end

    team_ids = @user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)

    transaction = Transaction.where(
      id: transaction_id,
      is_active: true,
      deleted: false
    ).where("deleted_at IS NULL")
     .where("user_id = ? OR team_id IN (?)", @user.id, team_ids.any? ? team_ids : [ "00000000-0000-0000-0000-000000000000" ])
     .first

    unless transaction
      return { error: "I couldn't find that transaction or you don't have access to it." }.to_json
    end

    buyers_sellers = parse_buyers_and_sellers(transaction.buyers_and_sellers)
    people_array = recipient_role == "buyer" ? (buyers_sellers["buyers"] || []) : (buyers_sellers["sellers"] || [])

    if people_array.blank?
      return { error: "I couldn't find a #{recipient_role} for this transaction." }.to_json
    end

    people_with_email = people_array.filter_map do |p|
      email = p["email"] || p[:email]
      next if email.blank?

      name = [ p["firstName"], p["lastName"] ].compact.join(" ").presence || "Client"
      { name: name, email: email }
    end

    if people_with_email.blank?
      return { error: "No #{recipient_role}(s) have an email address on file. I can't send the congrats email." }.to_json
    end

    primary = people_with_email.first
    recipient_name = people_with_email.map { |p| p[:name] }.join(", ")
    recipient_email = primary[:email]
    cc_emails = people_with_email[1..].map { |p| p[:email] }.compact.uniq

    subject = "Congrats & Next Steps - #{transaction.address.presence || 'your property'}"

    begin
      mail = CongratsNextStepsMailer.send_congrats(
        transaction: transaction,
        to_email: recipient_email,
        cc_emails: cc_emails,
        recipient_role: recipient_role
      )
      body = mail.text_part ? mail.text_part.body.to_s : mail.body.to_s

      draft = MessageDraft.create!(
        user: @user,
        transaction_id: transaction.id,
        recipient_name: recipient_name,
        recipient_email: recipient_email,
        recipient_phone: nil,
        message_type: "email",
        subject: subject,
        body: body.strip,
        status: :pending,
        recipient_type: recipient_role
      )

      broadcast_message_draft(draft, cc_emails: cc_emails)

      {
        draft_id: draft.id.to_s,
        message: "Draft created. Please review the draft card above and confirm to send or cancel.",
        recipient: { name: recipient_name, email: recipient_email },
        cc_emails: cc_emails,
        subject: subject,
        body: body.strip,
        requires_confirmation: true
      }.to_json
    rescue => e
      Rails.logger.error "Error drafting congrats email: #{e.message}"
      Rails.logger.error e.backtrace.join("\n") if e.backtrace
      { error: "Sorry, I couldn't draft the congrats email. #{e.message}" }.to_json
    end
  end

  def collect_escrow_cc_emails(transaction, exclude_email: nil)
    cc_emails = []

    cc_emails << transaction.user.email if transaction.user&.email.present?

    buyers_and_sellers = parse_buyers_and_sellers(transaction.buyers_and_sellers)

    if buyers_and_sellers["buyers"].present?
      buyers_and_sellers["buyers"].each do |buyer|
        email = buyer["email"] || buyer[:email]
        cc_emails << email if email.present?
      end
    end

    if buyers_and_sellers["sellers"].present?
      buyers_and_sellers["sellers"].each do |seller|
        email = seller["email"] || seller[:email]
        cc_emails << email if email.present?
      end
    end

    cc_emails << transaction.agent_email if transaction.agent_email.present?
    cc_emails << transaction.broker_mint_email if transaction.broker_mint_email.present?

    result = cc_emails.uniq.compact
    exclude = exclude_email.to_s.downcase.strip
    exclude.present? ? result.reject { |e| e.to_s.downcase.strip == exclude } : result
  end
end
