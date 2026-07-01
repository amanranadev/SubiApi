# frozen_string_literal: true

namespace :openapi do
  desc "Generate complete OpenAPI spec from Rails routes with detailed schemas from jbuilder views and controller params"
  task generate: :environment do
    require "yaml"
    require "fileutils"

    puts "Generating OpenAPI spec from Rails routes..."

    # ──────────────────────────────────────────────────────────────────────
    # Helpers: parse jbuilder views and controller strong params
    # ──────────────────────────────────────────────────────────────────────

    # Infer OpenAPI type from a field name
    infer_type = ->(field_name) do
      name = field_name.to_s
      case name
      when "id", /.*_id$/
        { "type" => "string" }
      when /.*_at$/, /.*_date$/, "date"
        { "type" => "string", "format" => "date-time" }
      when /.*_count$/, "count", "total", "page", "pages", "total_pages", "per_page",
           "current_page", "total_count", "limit", "position", "priority",
           "score", "interval_count", "days_offset"
        { "type" => "integer" }
      when "amount", "price", "price_amount"
        { "type" => "number" }
      when /^is_/, /^has_/, /^needs_/, /.*_enabled$/, "completed", "cached",
           "valid", "sync_initiated", "cancel_at_period_end", "skipped",
           "onboarding_completed", "started_onboarding", "success",
           "ai_categorized", "high_confidence_ai"
        { "type" => "boolean" }
      when "messages", "features", "errors", "contacts", "accounts", "calendars",
           "user_chats", "teams", "user_uploads", "user_phone_numbers",
           "notification_triggers", "preferences", "subscription_plans",
           "imported_contacts", "categories_found", "cc_emails",
           "enabled_methods", "feedback"
        { "type" => "array", "items" => { "type" => "object" } }
      when "trigger_condition", "auth_data", "file", "user", "team",
           "current_plan", "stripe_subscription", "meta",
           "team_notification_type", "by_vendor_type", "by_provider",
           "grouped_by_type", "pagination"
        { "type" => "object" }
      else
        { "type" => "string" }
      end
    end

    # Parse a jbuilder file and extract a proper nested response schema.
    # Returns a Hash that represents the OpenAPI schema directly.
    parse_jbuilder = nil # forward declaration for recursion
    parse_jbuilder_lines = nil # forward declaration for recursion

    # Core line-by-line block-aware parser
    parse_jbuilder_lines = ->(lines, file_path, depth) do
      properties = {}
      is_root_array = false
      root_array_items = nil
      i = 0

      while i < lines.length
        line = lines[i].strip
        i += 1
        next if line.empty? || line.start_with?("#")

        # ── json.array! (root-level array response) ──
        if line.match?(/\bjson\.array!/)
          is_root_array = true

          # json.array! @items, partial: "path", as: :item
          if (pm = line.match(/partial:\s*["']([^"']+)["']/))
            partial_path = resolve_partial(pm[1], file_path)
            if partial_path
              parsed = parse_jbuilder.call(partial_path, depth + 1)
              root_array_items = parsed if parsed
            end
            next
          end

          # json.array! @items do |item| ... end  → collect block contents
          if line.include?("do")
            block_lines, i = collect_block(lines, i)
            inner = parse_jbuilder_lines.call(block_lines, file_path, depth)
            if inner && inner["properties"] && inner["properties"].any?
              root_array_items = inner
            end
            next
          end
          next
        end

        # ── json.partial! (include partial at current level) ──
        if (m = line.match(/json\.partial!\s*["']([^"']+)["']/))
          partial_path = resolve_partial(m[1], file_path)
          if partial_path
            parsed = parse_jbuilder.call(partial_path, depth + 1)
            if parsed && parsed["properties"]
              properties.merge!(parsed["properties"])
            end
          end
          next
        end

        # ── json.extract! obj, :field1, :field2 ──
        if (m = line.match(/json\.extract!\s*\w+,\s*(.+)/))
          fields = m[1].scan(/:(\w+)/).flatten
          fields.each { |f| properties[f] = infer_type.call(f) }
          next
        end

        # Skip special json methods
        next if line.match?(/json\.(nil|merge|set|cache|key)\b/)

        # ── json.field_name @items do |item| → array field with block ──
        if (m = line.match(/\Ajson\.(\w+)\s+@?\w+\s+do\s*\|/))
          field_name = m[1]
          block_lines, i = collect_block(lines, i)

          # Check if block uses a partial
          partial_line = block_lines.find { |l| l.strip.match?(/json\.partial!/) }
          if partial_line && (pm = partial_line.strip.match(/json\.partial!\s*["']([^"']+)["']/))
            partial_path = resolve_partial(pm[1], file_path)
            if partial_path
              parsed = parse_jbuilder.call(partial_path, depth + 1)
              if parsed && parsed["properties"]
                properties[field_name] = {
                  "type" => "array",
                  "items" => { "type" => "object", "properties" => parsed["properties"] }
                }
              else
                properties[field_name] = { "type" => "array", "items" => { "type" => "object" } }
              end
            else
              properties[field_name] = { "type" => "array", "items" => { "type" => "object" } }
            end
          else
            inner = parse_jbuilder_lines.call(block_lines, file_path, depth)
            if inner && inner["properties"] && inner["properties"].any?
              properties[field_name] = {
                "type" => "array",
                "items" => { "type" => "object", "properties" => inner["properties"] }
              }
            else
              properties[field_name] = { "type" => "array", "items" => { "type" => "object" } }
            end
          end
          next
        end

        # ── json.field_name do → nested object field ──
        if (m = line.match(/\Ajson\.(\w+)\s+do\b/))
          field_name = m[1]
          block_lines, i = collect_block(lines, i)
          inner = parse_jbuilder_lines.call(block_lines, file_path, depth)
          if inner && inner["properties"] && inner["properties"].any?
            properties[field_name] = { "type" => "object", "properties" => inner["properties"] }
          else
            properties[field_name] = { "type" => "object" }
          end
          next
        end

        # ── json.field_name value (simple assignment) ──
        if (m = line.match(/\Ajson\.(\w+)\s+/)) && !line.include?(" do")
          field_name = m[1]
          next if %w[array partial extract merge nil set cache key].include?(field_name)
          properties[field_name] = infer_type.call(field_name)
          next
        end
      end

      if is_root_array
        if root_array_items && root_array_items["properties"]
          { "type" => "array", "items" => { "type" => "object", "properties" => root_array_items["properties"] } }
        else
          { "type" => "array", "items" => { "type" => "object" } }
        end
      elsif properties.any?
        { "type" => "object", "properties" => properties }
      else
        nil
      end
    end

    # Collect lines inside a do...end block (handles nesting)
    define_method(:collect_block) do |lines, start_idx|
      block_lines = []
      nesting = 1
      i = start_idx
      while i < lines.length && nesting > 0
        line = lines[i].strip
        nesting += 1 if line.match?(/\bdo\b(\s*\|[^|]*\|)?\s*$/) || line.match?(/\bdo\s*$/)
        nesting -= 1 if line.match?(/\Aend\b/) || (line == "end")
        block_lines << lines[i] if nesting > 0
        i += 1
      end
      [ block_lines, i ]
    end

    # File-level parser (calls the line-level parser)
    parse_jbuilder = ->(file_path, depth = 0) do
      return nil if depth > 4
      return nil unless File.exist?(file_path)

      lines = File.readlines(file_path).map(&:rstrip)
      parse_jbuilder_lines.call(lines, file_path, depth)
    end

    # Resolve a jbuilder partial path to a file path
    resolve_partial_fn = ->(partial_ref, from_file) do
      # "user_chats/user_chat" → "app/views/user_chats/_user_chat.json.jbuilder"
      # "user_chat" → relative to current directory
      parts = partial_ref.split("/")
      if parts.length == 1
        # Relative partial - same directory as the calling file
        dir = File.dirname(from_file)
        File.join(dir, "_#{parts[0]}.json.jbuilder")
      else
        # Absolute partial path
        dir = parts[0..-2].join("/")
        filename = "_#{parts[-1]}.json.jbuilder"
        Rails.root.join("app/views", dir, filename).to_s
      end
    end

    # Make it available to the lambda
    define_method(:resolve_partial) { |partial_ref, from_file| resolve_partial_fn.call(partial_ref, from_file) }

    # Parse controller file for strong params
    parse_strong_params = ->(controller_path, action_name) do
      return {} unless File.exist?(controller_path)

      content = File.read(controller_path)
      properties = {}
      required_fields = []
      wrapper_key = nil

      # Find params.require(:model).permit(:field1, :field2, ...)
      content.scan(/params\.require\(:(\w+)\)\.permit\(([^)]+)\)/) do |model, fields|
        wrapper_key = model
        field_names = fields.scan(/:(\w+)/).flatten
        field_names.each { |f| properties[f] = infer_type.call(f) }
      end

      # Find params.permit(:field1, :field2, ...) - direct params (not chained from require)
      content.each_line do |line|
        next if line.include?(".require(")
        if (pm = line.match(/params\.permit\(([^)]+)\)/))
          field_names = pm[1].scan(/:(\w+)/).flatten
          field_names.each { |f| properties[f] = infer_type.call(f) unless %w[id format].include?(f) }
        end
      end

      # Check for specific action inline params (render json: { ... } patterns in the action)
      action_block = extract_action_block(content, action_name)
      if action_block
        # Look for inline render json patterns with explicit hashes
        action_block.scan(/render\s+json:\s*\{([^}]+)\}/) do |hash_content|
          hash_content[0].scan(/(\w+):/) do |key|
            field = key[0]
            # Avoid leaking response-only keys (e.g. errors) into request schemas.
            next if field == "errors"
            properties[field] = infer_type.call(field) unless properties[field]
          end
        end
      end

      { properties: properties, required: required_fields, wrapper_key: wrapper_key }
    end

    # Extract the method body for a given action from controller source
    define_method(:extract_action_block) do |content, action_name|
      # Match "def action_name" and capture until next "def " or "private" or "end" at same indent
      pattern = /def\s+#{Regexp.escape(action_name)}\b(.*?)(?=\n\s*def\s|\n\s*private\b|\nend\b)/m
      m = content.match(pattern)
      m ? m[1] : nil
    end

    # Parse serializer file for response fields
    parse_serializer = ->(serializer_path) do
      return {} unless File.exist?(serializer_path)

      content = File.read(serializer_path)
      properties = {}

      # Match field: @obj.field patterns in as_json hash
      content.scan(/(\w+):\s*@\w+\.(\w+)/) do |key, _|
        properties[key] = infer_type.call(key)
      end

      # Match field: @obj.field? patterns (boolean methods)
      content.scan(/(\w+):\s*@\w+\.\w+\?/) do |key|
        properties[key[0]] = { "type" => "boolean" }
      end

      # Match nested hashes like user: { id: ..., email: ... }
      content.scan(/(\w+):\s*\{([^}]+)\}/) do |key, inner|
        nested_props = {}
        inner.scan(/(\w+):/) do |k|
          nested_props[k[0]] = infer_type.call(k[0])
        end
        properties[key] = {
          "type" => "object",
          "properties" => nested_props
        } if nested_props.any?
      end

      properties
    end

    # Build a proper OpenAPI schema from parsed properties.
    # The jbuilder parser now returns complete schemas; serializer/inline parsers return flat hashes.
    build_schema = ->(props) do
      return nil if props.nil? || props.empty?

      # If it already has "type" key, it's a complete schema from the jbuilder parser
      if props.is_a?(Hash) && props["type"]
        props
      else
        # Flat hash from serializer/inline parser
        {
          "type" => "object",
          "properties" => props.transform_values { |v| v.is_a?(Hash) ? v : infer_type.call(v) }
        }
      end
    end

    # Build request body schema from controller params
    build_request_body = ->(param_info) do
      return nil if param_info[:properties].empty?

      schema = if param_info[:wrapper_key]
        {
          "type" => "object",
          "properties" => {
            param_info[:wrapper_key] => {
              "type" => "object",
              "properties" => param_info[:properties]
            }
          }
        }
      else
        { "type" => "object", "properties" => param_info[:properties] }
      end

      {
        "content" => {
          "application/json" => { "schema" => schema }
        }
      }
    end

    # ──────────────────────────────────────────────────────────────────────
    # Controller → serializer mapping (controllers that use serializers instead of jbuilder)
    # ──────────────────────────────────────────────────────────────────────
    serializer_map = {
      "agents" => "agent_serializer.rb",
      "transaction_coordinators" => "transaction_coordinator_serializer.rb"
    }

    # Controllers that render JSON directly (not jbuilder) — action → response field mapping
    # We extract these from the controller source inline

    # ──────────────────────────────────────────────────────────────────────
    # Load existing rswag spec (has detailed schemas for ~42 paths)
    # ──────────────────────────────────────────────────────────────────────
    existing_spec_path = Rails.root.join("swagger/v1/swagger.yaml")
    existing_spec = if File.exist?(existing_spec_path)
      YAML.load_file(existing_spec_path) || {}
    else
      {}
    end
    existing_paths = existing_spec.dig("paths") || {}
    existing_components = existing_spec.dig("components") || {}

    # ──────────────────────────────────────────────────────────────────────
    # Base OpenAPI spec structure
    # ──────────────────────────────────────────────────────────────────────
    spec = {
      "openapi" => "3.0.1",
      "info" => {
        "title" => "SUBI API",
        "version" => "v1",
        "description" => "API for real estate transaction management with task tracking and AI-powered document analysis"
      },
      "paths" => {},
      "servers" => [
        { "url" => "http://localhost:4000", "description" => "Development server" }
      ],
      "components" => {
        "securitySchemes" => {
          "bearerAuth" => {
            "type" => "http",
            "scheme" => "bearer",
            "bearerFormat" => "JWT"
          }
        }
      }
    }

    # Preserve rswag component definitions (schemas/responses/etc.) while keeping
    # our required security scheme in place.
    spec["components"] = existing_components.deep_merge(spec["components"])

    # Controller to tag mapping
    controller_tags = {
      "auth" => "Authentication",
      "passwords" => "Authentication",
      "password_changes" => "Authentication",
      "users" => "Users",
      "transactions" => "Transactions",
      "transactions/user_uploads" => "Transaction Uploads",
      "transactions/reprocesses" => "Transaction Uploads",
      "transaction_tasks" => "Transaction Tasks",
      "comments" => "Task Comments",
      "clients" => "Clients",
      "contacts" => "Contacts",
      "agents" => "Agents",
      "transaction_coordinators" => "Transaction Coordinators",
      "onboarding_profiles" => "Onboarding",
      "teams" => "Teams",
      "team_invitations" => "Team Invitations",
      "checklists" => "Checklists",
      "user_chats" => "AI Chat",
      "message_drafts" => "Message Drafts",
      "escrow_draft_emails" => "Escrow Emails",
      "user_emails" => "User Emails",
      "user_phone_numbers" => "User Phone Numbers",
      "user_uploads" => "User Uploads",
      "user_uploads/transaction_analyses" => "AI Document Analysis",
      "connected_accounts" => "Connected Accounts",
      "google_calendars" => "Google Calendars",
      "microsoft_calendars" => "Microsoft Calendars",
      "apple_calendars" => "Apple Calendars",
      "file" => "File Management",
      "subscriptions" => "Subscriptions",
      "webhooks" => "Webhooks",
      "waitlist_customers" => "Waitlist",
      "notification_triggers" => "Notification Triggers",
      "user_notification_preferences" => "Notification Preferences",
      "reports" => "Reports",
      "rollout" => "Rollout Integration",
      "voice" => "Voice",
      "timeline" => "Timeline",
      "timeline_tasks" => "Timeline",
      "sms_responses" => "SMS Responses",
      "twilio_webhooks" => "Twilio Webhooks",
      "api/v1/ical_feeds" => "iCal Feed"
    }

    public_controllers = %w[waitlist_customers webhooks twilio_webhooks]
    public_actions = {
      "auth" => %w[login signup google oauth_providers],
      "passwords" => %w[create reset validate_token],
      "team_invitations" => %w[show],
      "api/v1/ical_feeds" => %w[show]
    }

    method_response_codes = {
      "get" => "200",
      "post" => "201",
      "put" => "200",
      "patch" => "200",
      "delete" => "204"
    }

    action_summaries = {
      "index" => "List",
      "show" => "Get",
      "create" => "Create",
      "update" => "Update",
      "destroy" => "Delete"
    }

    # ──────────────────────────────────────────────────────────────────────
    # Iterate routes and build operations with schemas
    # ──────────────────────────────────────────────────────────────────────
    route_entries = {}
    enriched_count = 0

    Rails.application.routes.routes.each do |route|
      controller = route.defaults[:controller]
      action = route.defaults[:action]
      next unless controller.present? && action.present?
      next if controller.start_with?("rails/", "action_")
      next if controller == "devise/passwords"
      next if controller == "omniauth_callbacks"
      next if controller.start_with?("rswag")

      path = route.path.spec.to_s.gsub("(.:format)", "").gsub(/:(\w+)/, '{\1}')
      next if path.blank? || path == "/"
      next if path.include?("/cable")
      next if path == "/user_chats/{id}/send_message"

      verb = route.verb.downcase
      next if verb.blank?

      tag = controller_tags[controller] || controller.split("/").last.humanize.titleize

      summary_prefix = action_summaries[action] || action.humanize.titleize
      summary = case action
                when "index", "show", "create", "update", "destroy"
                  "#{summary_prefix} #{tag}"
                else
                  action.humanize.titleize
                end

      operation = {
        "summary" => summary,
        "tags" => [ tag ]
      }

      is_public = public_controllers.include?(controller) ||
                  (public_actions[controller] && public_actions[controller].include?(action))
      operation["security"] = [ { "bearerAuth" => [] } ] unless is_public

      # Path parameters
      path_params = path.scan(/\{(\w+)\}/).flatten
      if path_params.any?
        operation["parameters"] = path_params.map do |param|
          { "name" => param, "in" => "path", "required" => true, "description" => param.humanize, "schema" => { "type" => "string" } }
        end
      end

      # ── Response schema from jbuilder views or serializers ──
      response_schema = nil
      response_code = method_response_codes[verb] || "200"

      # Map controller to view directory (handle namespaced controllers)
      view_dir = controller.gsub("::", "/")
      view_dir_path = Rails.root.join("app/views", view_dir)

      # Check jbuilder view
      jbuilder_file = view_dir_path.join("#{action}.json.jbuilder").to_s
      if File.exist?(jbuilder_file)
        parsed = parse_jbuilder.call(jbuilder_file)
        if parsed && parsed.is_a?(Hash) && parsed.any?
          response_schema = parsed
          enriched_count += 1
        end
      end

      # Check serializer if no jbuilder view was found
      if response_schema.nil? && serializer_map[controller]
        serializer_file = Rails.root.join("app/serializers", serializer_map[controller]).to_s
        if File.exist?(serializer_file)
          props = parse_serializer.call(serializer_file)
          if props.any?
            response_schema = build_schema.call(props)
            enriched_count += 1
          end
        end
      end

      # Check for inline render json: in controller for actions without views
      if response_schema.nil?
        ctrl_file = Rails.root.join("app/controllers", "#{controller}_controller.rb").to_s
        if File.exist?(ctrl_file)
          action_block = extract_action_block(File.read(ctrl_file), action)
          if action_block
            inline_props = {}
            # Parse render json: { key: value, ... } patterns
            action_block.scan(/render\s+json:\s*\{([^}]+)\}/m) do |hash_content|
              hash_content[0].scan(/(\w+):/) do |key|
                field = key[0]
                inline_props[field] = infer_type.call(field) unless %w[status format].include?(field)
              end
            end
            if inline_props.any?
              response_schema = build_schema.call(inline_props)
              enriched_count += 1
            end
          end
        end
      end

      # Build response
      if verb == "delete"
        operation["responses"] = { "204" => { "description" => "no content" } }
      elsif response_schema
        desc = case verb
               when "post" then "created"
               when "get" then "successful"
               else "successful"
               end
        operation["responses"] = {
          response_code => {
            "description" => desc,
            "content" => {
              "application/json" => { "schema" => response_schema }
            }
          }
        }
      else
        operation["responses"] = { response_code => { "description" => "successful" } }
      end

      # Common error responses
      unless is_public
        operation["responses"]["401"] = { "description" => "unauthorized" }
      end
      if %w[post put patch].include?(verb)
        operation["responses"]["422"] = { "description" => "unprocessable entity" }
      end
      if %w[get put patch delete].include?(verb) && path_params.any?
        operation["responses"]["404"] = { "description" => "not found" }
      end

      # ── Request body schema from controller strong params ──
      if %w[post put patch].include?(verb)
        ctrl_file = Rails.root.join("app/controllers", "#{controller}_controller.rb").to_s
        if File.exist?(ctrl_file)
          param_info = parse_strong_params.call(ctrl_file, action)
          request_body = build_request_body.call(param_info)
          operation["requestBody"] = request_body if request_body
        end
      end

      route_entries[path] ||= {}
      route_entries[path][verb] = operation
    end

    # ──────────────────────────────────────────────────────────────────────
    # Merge: prefer existing rswag specs (detailed), fallback to generated
    # ──────────────────────────────────────────────────────────────────────
    all_paths = (existing_paths.keys + route_entries.keys).uniq.sort

    all_paths.each do |path|
      existing_methods = existing_paths[path] || {}
      generated_methods = route_entries[path] || {}

      merged_methods = {}
      if existing_methods["parameters"]
        merged_methods["parameters"] = existing_methods["parameters"]
      end

      (existing_methods.keys + generated_methods.keys).uniq.each do |method|
        next if method == "parameters"
        if existing_methods[method]
          merged_methods[method] = existing_methods[method]
        elsif generated_methods[method]
          merged_methods[method] = generated_methods[method]
        end
      end

      spec["paths"][path] = merged_methods
    end

    # ──────────────────────────────────────────────────────────────────────
    # Manual overrides for file/document upload endpoints
    # (The auto-generator parses the whole controller, mixing up per-action
    #  params and response fields. These hand-crafted specs are correct.)
    # ──────────────────────────────────────────────────────────────────────
    file_analyze_spec = {
      "post" => {
        "summary" => "Analyze",
        "tags" => [ "File Management" ],
        "description" => "Start AI analysis of an uploaded document. Routes to 3rd party or built-in processor based on transaction_category and processor_version.",
        "security" => [ { "bearerAuth" => [] } ],
        "parameters" => [
          { "name" => "id", "in" => "path", "required" => true, "description" => "User Upload ID", "schema" => { "type" => "string" } }
        ],
        "responses" => {
          "200" => {
            "description" => "successful (cached or processing started)",
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "success" => { "type" => "boolean" },
                    "message" => { "type" => "string" },
                    "transaction_data" => { "type" => "object", "description" => "Parsed transaction data (present when cached)", "nullable" => true },
                    "cached" => { "type" => "boolean", "description" => "Whether result was from cache" },
                    "job_id" => { "type" => "string", "description" => "Background job ID (present when processing)" },
                    "processing" => { "type" => "boolean", "description" => "Whether analysis is still processing" }
                  }
                }
              }
            }
          },
          "401" => { "description" => "unauthorized" },
          "404" => {
            "description" => "file not found",
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "error" => { "type" => "string", "example" => "File not found" }
                  }
                }
              }
            }
          },
          "422" => {
            "description" => "extraction required first",
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "error" => { "type" => "string", "example" => "Document text must be extracted before AI analysis" },
                    "extraction_status" => { "type" => "string" }
                  }
                }
              }
            }
          }
        },
        "requestBody" => {
          "required" => false,
          "description" => "Optional analysis parameters",
          "content" => {
            "application/json" => {
              "schema" => {
                "type" => "object",
                "properties" => {
                  "transaction_category" => { "type" => "string", "enum" => [ "PSA", "LISTING" ], "description" => "Transaction category (defaults to PSA)" },
                  "listing_type" => { "type" => "string", "description" => "Listing type" },
                  "psa_type" => { "type" => "string", "description" => "PSA type" },
                  "processor_version" => { "type" => "string", "enum" => [ "2.0", "2.5" ], "description" => "Processor version (2.0=built-in, 2.5=3rd party)" },
                  "use_gemini_vision" => { "type" => "boolean", "description" => "Use Gemini vision processing" },
                  "skip_cache" => { "type" => "boolean", "description" => "Skip cached results" },
                  "use_evidence_based_processing" => { "type" => "boolean", "description" => "Enable evidence-based processing (default: true)" }
                }
              }
            }
          }
        }
      }
    }

    file_extract_spec = {
      "post" => {
        "summary" => "Extract",
        "tags" => [ "File Management" ],
        "description" => "Extract text from an uploaded document. Returns cached text if already extracted, otherwise starts extraction job.",
        "security" => [ { "bearerAuth" => [] } ],
        "parameters" => [
          { "name" => "id", "in" => "path", "required" => true, "description" => "User Upload ID", "schema" => { "type" => "string" } }
        ],
        "responses" => {
          "200" => {
            "description" => "successful",
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "success" => { "type" => "boolean" },
                    "message" => { "type" => "string", "example" => "Text already extracted" },
                    "extracted_text" => { "type" => "string", "description" => "Extracted text content (present when cached)" },
                    "scanned" => { "type" => "boolean", "description" => "Whether the document was scanned/OCR'd" }
                  }
                }
              }
            }
          },
          "401" => { "description" => "unauthorized" },
          "404" => {
            "description" => "file not found",
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "error" => { "type" => "string", "example" => "File not found" }
                  }
                }
              }
            }
          }
        }
      }
    }

    file_status_spec = {
      "get" => {
        "summary" => "Status",
        "tags" => [ "File Management" ],
        "description" => "Get the processing status and details of an uploaded file.",
        "security" => [ { "bearerAuth" => [] } ],
        "parameters" => [
          { "name" => "id", "in" => "path", "required" => true, "description" => "User Upload ID", "schema" => { "type" => "string" } }
        ],
        "responses" => {
          "200" => {
            "description" => "successful",
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "success" => { "type" => "boolean" },
                    "file" => {
                      "type" => "object",
                      "properties" => {
                        "id" => { "type" => "string" },
                        "filename" => { "type" => "string" },
                        "extraction_status" => { "type" => "string" },
                        "ai_processing_status" => { "type" => "string" },
                        "ai_processing_error_message" => { "type" => "string", "nullable" => true },
                        "extracted_text" => { "type" => "string", "nullable" => true },
                        "extracted_text_length" => { "type" => "integer" },
                        "scanned" => { "type" => "boolean", "nullable" => true },
                        "extraction_cached_at" => { "type" => "string", "format" => "date-time", "nullable" => true },
                        "ai_processing_cached_at" => { "type" => "string", "format" => "date-time", "nullable" => true },
                        "analysis_status" => { "type" => "string" },
                        "transaction_data" => { "type" => "object", "description" => "AI analysis result (present when processing is complete)", "nullable" => true }
                      }
                    }
                  }
                }
              }
            }
          },
          "401" => { "description" => "unauthorized" },
          "404" => {
            "description" => "file not found",
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "error" => { "type" => "string", "example" => "File not found" }
                  }
                }
              }
            }
          }
        }
      }
    }

    file_processor_health_spec = {
      "get" => {
        "summary" => "Processor Health",
        "tags" => [ "File Management" ],
        "description" => "Check the health status of the document processor service.",
        "security" => [ { "bearerAuth" => [] } ],
        "responses" => {
          "200" => {
            "description" => "successful",
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "enabled" => { "type" => "boolean", "description" => "Whether 3rd party processor is enabled" },
                    "message" => { "type" => "string", "description" => "Status message (present when disabled)" },
                    "api_url" => { "type" => "string", "description" => "Document processor API URL" },
                    "routing" => {
                      "type" => "object",
                      "properties" => {
                        "psa" => { "type" => "string", "example" => "3rd party document processor" },
                        "listing" => { "type" => "string", "example" => "Built-in AI processor" }
                      },
                      "description" => "How document types are routed to processors"
                    },
                    "health" => { "type" => "object", "description" => "Health check response from the processor service" },
                    "error" => { "type" => "string", "description" => "Error message if health check fails" }
                  }
                }
              }
            }
          },
          "401" => { "description" => "unauthorized" },
          "503" => {
            "description" => "service unavailable",
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "enabled" => { "type" => "boolean" },
                    "error" => { "type" => "string" }
                  }
                }
              }
            }
          }
        }
      }
    }

    # Apply the file endpoint overrides (replaces auto-generated specs entirely)
    spec["paths"]["/file/{id}/analyze"] = file_analyze_spec
    spec["paths"]["/file/{id}/extract"] = file_extract_spec
    spec["paths"]["/file/{id}/status"] = file_status_spec
    spec["paths"]["/file/processor/health"] = file_processor_health_spec

    # ──────────────────────────────────────────────────────────────────────
    # Write output
    # ──────────────────────────────────────────────────────────────────────
    output_path = Rails.root.join("swagger/v1/swagger.yaml")
    FileUtils.mkdir_p(File.dirname(output_path))
    File.write(output_path, spec.to_yaml)

    total_paths = spec["paths"].keys.count
    total_operations = spec["paths"].values.sum { |methods| methods.count { |k, _| k != "parameters" } }
    rswag_paths = existing_paths.keys.count

    puts ""
    puts "✅ OpenAPI spec generated at #{output_path}"
    puts "   Total paths:              #{total_paths}"
    puts "   Total operations:         #{total_operations}"
    puts "   From rswag (detailed):    #{rswag_paths} paths"
    puts "   Auto-generated:           #{total_paths - rswag_paths} paths"
    puts "   Enriched with schemas:    #{enriched_count} operations (from jbuilder/serializers/controllers)"
    puts ""
    puts "View at: http://localhost:4000/api-docs"
  end
end
