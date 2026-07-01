# frozen_string_literal: true

require 'rails_helper'

RSpec.configure do |config|
  # Specify a root folder where Swagger JSON files are generated
  # NOTE: If you're using the rswag-api to serve API descriptions, you'll need
  # to ensure that it's configured to serve Swagger from the same folder
  config.openapi_root = Rails.root.join('swagger').to_s

  # Define one or more Swagger documents and provide global metadata for each one
  # When you run the 'rswag:specs:swaggerize' rake task, the complete Swagger will
  # be generated at the provided relative path under openapi_root
  # By default, the operations defined in spec files are added to the first
  # document below. You can override this behavior by adding a openapi_spec tag to the
  # the root example_group in your specs, e.g. describe '...', openapi_spec: 'v2/swagger.json'
  config.openapi_specs = {
    'v1/swagger.yaml' => {
      openapi: '3.0.1',
      info: {
        title: 'SUBI API',
        version: 'v1',
        description: 'API for real estate transaction management with task tracking and AI-powered document analysis'
      },
      paths: {},
      servers: [
        {
          url: 'http://localhost:4000',
          description: 'Development server'
        }
      ],
      components: {
        securitySchemes: {
          bearerAuth: {
            type: 'http',
            scheme: 'bearer',
            bearerFormat: 'JWT'
          }
        },
        schemas: {
          TaskComment: {
            type: 'object',
            required: [ 'id', 'content', 'user_id', 'created_at', 'updated_at' ],
            properties: {
              id: { type: 'string' },
              content: { type: 'string' },
              user_id: { type: 'string' },
              transaction_task_id: { type: 'string', nullable: true },
              user: { '$ref' => '#/components/schemas/TaskCommentUser' },
              created_at: { type: 'string', format: 'date-time' },
              updated_at: { type: 'string', format: 'date-time' }
            }
          },
          TaskCommentRequest: {
            type: 'object',
            required: [ 'content' ],
            additionalProperties: false,
            properties: {
              content: { type: 'string' }
            }
          },
          MessageDraft: {
            type: 'object',
            required: [ 'id', 'recipient_name', 'message_type', 'body', 'status', 'created_at' ],
            properties: {
              id: { type: 'string' },
              recipient_name: { type: 'string' },
              recipient_email: { type: 'string', nullable: true },
              recipient_phone: { type: 'string', nullable: true },
              message_type: { type: 'string', enum: [ 'email', 'sms' ] },
              subject: { type: 'string', nullable: true },
              body: { type: 'string' },
              status: { type: 'string', enum: [ 'pending', 'sent', 'cancelled' ] },
              recipient_type: { type: 'string', nullable: true },
              contact_id: { type: 'string', nullable: true },
              transaction_id: { type: 'string', nullable: true },
              created_at: { type: 'string', format: 'date-time' },
              expires_at: { type: 'string', format: 'date-time', nullable: true }
            }
          },
          MessageDraftActionResponse: {
            type: 'object',
            required: [ 'message', 'draft' ],
            additionalProperties: false,
            properties: {
              message: { type: 'string' },
              draft: { '$ref' => '#/components/schemas/MessageDraft' }
            }
          },
          ChatStatus: {
            type: 'string',
            enum: [ 'active', 'archived', 'deleted' ]
          },
          GoogleCalendar: {
            type: 'object',
            required: [ 'id', 'name', 'primary' ],
            additionalProperties: false,
            properties: {
              id: { type: 'string' },
              name: { type: 'string' },
              description: { type: 'string', nullable: true },
              primary: { type: 'boolean' }
            }
          },
          GoogleCalendarAccount: {
            type: 'object',
            required: [ 'id', 'email', 'name', 'calendars', 'needs_consent' ],
            additionalProperties: false,
            properties: {
              id: { type: 'string' },
              email: { type: 'string' },
              name: { type: 'string' },
              calendars: { type: 'array', items: { '$ref' => '#/components/schemas/GoogleCalendar' } },
              selected_calendar_id: { type: 'string', nullable: true },
              selected_calendar_name: { type: 'string', nullable: true },
              needs_consent: { type: 'boolean' }
            }
          },
          GoogleCalendarsIndexResponse: {
            type: 'object',
            required: [ 'accounts' ],
            additionalProperties: false,
            properties: {
              accounts: { type: 'array', items: { '$ref' => '#/components/schemas/GoogleCalendarAccount' } },
              calendars: { type: 'array', items: { '$ref' => '#/components/schemas/GoogleCalendar' } },
              selected_calendar_id: { type: 'string', nullable: true },
              selected_calendar_name: { type: 'string', nullable: true }
            }
          },
          GoogleCalendarCreateRequest: {
            type: 'object',
            required: [ 'name' ],
            additionalProperties: false,
            properties: {
              name: { type: 'string' },
              description: { type: 'string', nullable: true },
              account_id: { type: 'string', nullable: true }
            }
          },
          GoogleCalendarSelectRequest: {
            type: 'object',
            required: [ 'account_id', 'calendar_id', 'calendar_name' ],
            additionalProperties: false,
            properties: {
              account_id: { type: 'string' },
              calendar_id: { type: 'string' },
              calendar_name: { type: 'string' }
            }
          },
          GoogleCalendarSelectResponse: {
            type: 'object',
            required: [ 'account_id', 'selected_calendar_id', 'selected_calendar_name', 'sync_initiated' ],
            additionalProperties: false,
            properties: {
              account_id: { type: 'string' },
              selected_calendar_id: { type: 'string' },
              selected_calendar_name: { type: 'string' },
              sync_initiated: { type: 'boolean' }
            }
          },
          GoogleCalendarCheckAccessAccount: {
            type: 'object',
            required: [ 'id', 'email', 'name', 'needs_consent' ],
            additionalProperties: false,
            properties: {
              id: { type: 'string' },
              email: { type: 'string' },
              name: { type: 'string' },
              needs_consent: { type: 'boolean' },
              consent_url: { type: 'string', nullable: true }
            }
          },
          GoogleCalendarCheckAccessResponse: {
            type: 'object',
            required: [ 'accounts' ],
            additionalProperties: false,
            properties: {
              accounts: { type: 'array', items: { '$ref' => '#/components/schemas/GoogleCalendarCheckAccessAccount' } }
            }
          },
          GoogleCalendarEvent: {
            type: 'object',
            required: [ 'id' ],
            additionalProperties: false,
            properties: {
              id: { type: 'string' },
              summary: { type: 'string', nullable: true },
              description: { type: 'string', nullable: true },
              start: { type: 'string', format: 'date-time', nullable: true },
              end: { type: 'string', format: 'date-time', nullable: true },
              location: { type: 'string', nullable: true },
              status: { type: 'string', nullable: true }
            }
          },
          GoogleCalendarEventsResponse: {
            type: 'object',
            required: [ 'events' ],
            additionalProperties: false,
            properties: {
              events: { type: 'array', items: { '$ref' => '#/components/schemas/GoogleCalendarEvent' } }
            }
          },
          GoogleCalendarEventCreateRequest: {
            type: 'object',
            required: [ 'summary', 'start', 'end' ],
            additionalProperties: false,
            properties: {
              account_id: { type: 'string', nullable: true, description: 'Optional connected account ID; defaults to first account with a selected calendar.' },
              summary: { type: 'string' },
              description: { type: 'string', nullable: true },
              location: { type: 'string', nullable: true },
              start: { type: 'string', description: 'ISO 8601 datetime (e.g. 2026-03-11T10:00:00Z) or date-only (e.g. 2026-03-11 for all-day).' },
              end: { type: 'string', description: 'ISO 8601 datetime (e.g. 2026-03-11T11:00:00Z) or date-only (e.g. 2026-03-11 for all-day).' }
            }
          },
          GoogleCalendarEventCreateResponse: {
            type: 'object',
            required: [ 'event' ],
            additionalProperties: false,
            properties: {
              event: { '$ref' => '#/components/schemas/GoogleCalendarEvent' }
            }
          },
          GoogleCalendarEventUpdateRequest: {
            type: 'object',
            additionalProperties: false,
            minProperties: 1,
            properties: {
              summary: { type: 'string', nullable: true },
              description: { type: 'string', nullable: true },
              location: { type: 'string', nullable: true },
              start: { type: 'string', nullable: true, description: 'ISO 8601 datetime or date-only (YYYY-MM-DD) for all-day.' },
              end: { type: 'string', nullable: true, description: 'ISO 8601 datetime or date-only (YYYY-MM-DD) for all-day.' }
            }
          },
          GoogleCalendarEventUpdateResponse: {
            type: 'object',
            required: [ 'event' ],
            additionalProperties: false,
            properties: {
              event: { '$ref' => '#/components/schemas/GoogleCalendarEvent' }
            }
          },
          GoogleCalendarEventDeleteResponse: {
            type: 'object',
            required: [ 'success' ],
            additionalProperties: false,
            properties: {
              success: { type: 'boolean' }
            }
          },
          UserChat: {
            type: 'object',
            required: [ 'id', 'title', 'status', 'messages', 'message_count', 'created_at', 'updated_at', 'user_id' ],
            properties: {
              id: { type: 'string' },
              title: { type: 'string' },
              status: { '$ref' => '#/components/schemas/ChatStatus' },
              messages: {
                type: 'array',
                items: { '$ref' => '#/components/schemas/ChatMessage' }
              },
              message_count: { type: 'integer' },
              created_at: { type: 'string', format: 'date-time' },
              updated_at: { type: 'string', format: 'date-time' },
              user_id: { type: 'string' },
              context_transaction_id: { type: 'string', nullable: true }
            }
          },
          ChatMessage: {
            type: 'object',
            required: [ 'id', 'role', 'content', 'timestamp' ],
            properties: {
              id: { type: 'string' },
              role: { type: 'string', enum: [ 'user', 'assistant' ] },
              content: { type: 'string' },
              timestamp: { type: 'string', format: 'date-time' }
            },
            additionalProperties: true
          },
          SendChatMessageRequest: {
            type: 'object',
            required: [ 'message' ],
            additionalProperties: false,
            properties: {
              message: { type: 'string' }
            }
          },
          SendChatMessageResponse: {
            type: 'object',
            required: [ 'message', 'chat' ],
            properties: {
              message: { type: 'string' },
              chat: {
                type: 'object',
                required: [ 'id', 'message_count' ],
                properties: {
                  id: { type: 'string' },
                  last_message: { '$ref' => '#/components/schemas/ChatMessage', nullable: true },
                  message_count: { type: 'integer' }
                }
              }
            }
          },
          CreateChatRequest: {
            type: 'object',
            additionalProperties: false,
            properties: {
              title: { type: 'string', nullable: true },
              status: { '$ref' => '#/components/schemas/ChatStatus', default: 'active' },
              initial_message: { type: 'string', nullable: true },
              transaction_id: { type: 'string', nullable: true }
            },
            anyOf: [
              { required: [ 'title' ] },
              { required: [ 'initial_message' ] }
            ]
          },
          UpdateChatRequest: {
            type: 'object',
            additionalProperties: false,
            minProperties: 1,
            properties: {
              title: { type: 'string', nullable: true },
              status: { '$ref' => '#/components/schemas/ChatStatus' },
              new_message: { type: 'string', nullable: true }
            }
          },
          ErrorResponse: {
            type: 'object',
            required: [ 'error' ],
            properties: {
              error: { type: 'string' }
            }
          },
          AuthTeamSummary: {
            type: 'object',
            required: [ 'id', 'name' ],
            additionalProperties: false,
            properties: {
              id: { type: 'string' },
              name: { type: 'string', nullable: true },
              logo: { type: 'string', nullable: true }
            }
          },
          AuthUser: {
            type: 'object',
            required: [ 'id', 'email', 'name', 'lastName', 'nickname', 'picture', 'subscription', 'onboardingCompleted', 'startedOnboarding', 'isSuperadmin', 'teams' ],
            additionalProperties: false,
            properties: {
              id: { type: 'string' },
              email: { type: 'string' },
              name: { type: 'string' },
              lastName: { type: 'string', nullable: true },
              nickname: { type: 'string', nullable: true },
              picture: { type: 'string', nullable: true },
              subscription: { type: 'string', nullable: true },
              onboardingCompleted: { type: 'boolean' },
              startedOnboarding: { type: 'boolean' },
              isSuperadmin: { type: 'boolean' },
              teams: { type: 'array', items: { '$ref' => '#/components/schemas/AuthTeamSummary' } }
            }
          },
          AuthLoginRequest: {
            type: 'object',
            required: [ 'email', 'password' ],
            additionalProperties: false,
            properties: {
              email: { type: 'string', format: 'email' },
              password: { type: 'string', format: 'password' }
            }
          },
          AuthLoginResponse: {
            type: 'object',
            required: [ 'token', 'user', 'message' ],
            additionalProperties: false,
            properties: {
              token: { type: 'string', description: 'JWT authentication token' },
              user: { '$ref' => '#/components/schemas/AuthUser' },
              message: { type: 'string' }
            }
          },
          AuthSignupRequest: {
            type: 'object',
            required: [ 'email', 'password' ],
            additionalProperties: false,
            properties: {
              email: { type: 'string', format: 'email' },
              password: { type: 'string', format: 'password' },
              name: { type: 'string', nullable: true },
              lastName: { type: 'string', nullable: true },
              nickname: { type: 'string', nullable: true },
              picture: { type: 'string', nullable: true },
              invitation_id: { type: 'string', nullable: true, description: 'Optional invitation ID to join a team (if present, no default team is created).' }
            }
          },
          AuthSignupResponse: {
            type: 'object',
            required: [ 'token', 'user' ],
            additionalProperties: false,
            properties: {
              token: { type: 'string', description: 'JWT authentication token' },
              user: { '$ref' => '#/components/schemas/AuthUser' }
            }
          },
          AuthLogoutRequest: {
            type: 'object',
            additionalProperties: false,
            properties: {
              token: { type: 'string', nullable: true, description: 'Optional JWT to logout (backend also accepts Authorization header).' }
            }
          },
          AuthLogoutResponse: {
            type: 'object',
            required: [ 'message' ],
            additionalProperties: false,
            properties: {
              message: { type: 'string' }
            }
          },
          ForgotPasswordRequest: {
            type: 'object',
            required: [ 'email' ],
            additionalProperties: false,
            properties: {
              email: { type: 'string', format: 'email' }
            }
          },
          ForgotPasswordResponse: {
            type: 'object',
            required: [ 'message' ],
            additionalProperties: false,
            properties: {
              message: { type: 'string' }
            }
          },
          ChangePasswordRequest: {
            type: 'object',
            required: [ 'current_password', 'new_password', 'new_password_confirmation' ],
            additionalProperties: false,
            properties: {
              current_password: { type: 'string', format: 'password' },
              new_password: { type: 'string', format: 'password' },
              new_password_confirmation: { type: 'string', format: 'password' }
            }
          },
          ChangePasswordResponse: {
            type: 'object',
            required: [ 'message' ],
            additionalProperties: false,
            properties: {
              message: { type: 'string' }
            }
          },
          ChangePasswordErrorResponse: {
            type: 'object',
            required: [ 'error' ],
            additionalProperties: false,
            properties: {
              error: { type: 'string' },
              feedback: { type: 'array', items: { type: 'string' }, nullable: true },
              details: { type: 'array', items: { type: 'string' }, nullable: true }
            }
          },
          ValidationErrorResponse: {
            type: 'object',
            required: [ 'errors' ],
            properties: {
              errors: {
                type: 'array',
                items: { type: 'string' }
              }
            }
          },
          TeamSummary: {
            type: 'object',
            required: [ 'id', 'name', 'description', 'contactEmail', 'createdAt', 'updatedAt', 'logo', 'role' ],
            properties: {
              id: { type: 'string' },
              name: { type: 'string' },
              description: { type: 'string', nullable: true },
              contactEmail: { type: 'string', nullable: true },
              createdAt: { type: 'string', format: 'date-time' },
              updatedAt: { type: 'string', format: 'date-time' },
              logo: { type: 'string', nullable: true },
              role: { type: 'string', enum: [ 'owner', 'manager', 'contributor' ], nullable: true }
            }
          },
          TeamMember: {
            type: 'object',
            required: [ 'id', 'email', 'name', 'lastName', 'role', 'createdAt', 'avatar' ],
            properties: {
              id: { type: 'string' },
              email: { type: 'string' },
              name: { type: 'string', nullable: true },
              lastName: { type: 'string', nullable: true },
              role: { type: 'string', enum: [ 'owner', 'manager', 'contributor' ] },
              createdAt: { type: 'string', format: 'date-time' },
              avatar: { type: 'string', nullable: true }
            }
          },
          TeamDetail: {
            type: 'object',
            required: [ 'id', 'name', 'description', 'contactEmail', 'createdAt', 'updatedAt', 'logo', 'role', 'members' ],
            properties: {
              id: { type: 'string' },
              name: { type: 'string' },
              description: { type: 'string', nullable: true },
              contactEmail: { type: 'string', nullable: true },
              createdAt: { type: 'string', format: 'date-time' },
              updatedAt: { type: 'string', format: 'date-time' },
              logo: { type: 'string', nullable: true },
              role: { type: 'string', enum: [ 'owner', 'manager', 'contributor' ], nullable: true },
              members: {
                type: 'array',
                items: { '$ref' => '#/components/schemas/TeamMember' }
              }
            }
          },
          SelectedTaskRequestItem: {
            type: 'object',
            description: 'Task item for transaction creation/update. Use transaction_task_type (not type). Due date must be a string, not an object.',
            required: [ 'name', 'transaction_task_type' ],
            properties: {
              name: { type: 'string' },
              description: { type: 'string', nullable: true },
              information: { type: 'string', nullable: true },
              transaction_task_type: {
                type: 'string',
                enum: [ 'TASK', 'FORM' ],
                description: 'Required. Backend expects this key; do not use `type`.'
              },
              due_date: { type: 'string', format: 'date-time', nullable: true, description: 'Snake_case date string.' },
              dueDate: { type: 'string', format: 'date-time', nullable: true, description: 'CamelCase date string. Object values like { normalized: ... } are not supported.' }
            }
          },
          TransactionsPostRequest: {
            type: 'object',
            description: 'Flat JSON request body in snake_case.',
            properties: {
              amount: { type: 'number', example: 500000.00 },
              description: { type: 'string', example: 'Test Transaction' },
              date: { type: 'string', format: 'date', example: '2024-01-01' },
              address: { type: 'string', example: '123 Test St, Test City, TS 12345' },
              agent_name: { type: 'string', nullable: true },
              agent_email: { type: 'string', nullable: true },
              agent_phone: { type: 'string', nullable: true },
              agent_paid: { type: 'boolean', nullable: true },
              broker_mint_email: { type: 'string', nullable: true },
              buyer_comm: { type: 'string', nullable: true },
              listing_comm: { type: 'string', nullable: true },
              list_sale_percent: { type: 'number', nullable: true },
              closing_costs: { type: 'number', nullable: true },
              transaction_category: { type: 'string', enum: [ 'PSA', 'LISTING' ] },
              psa_type: { type: 'string', enum: [ 'RESIDENTIAL', 'VACANT_LAND', 'MANUFACTURED_HOME_LEASED_LAND', 'CONDOMINIUM', 'MULTIFAMILY', 'COMMERCIAL' ] },
              listing_type: { type: 'string', nullable: true },
              buyers_and_sellers: { type: 'string', nullable: true },
              pend_date: { type: 'string', format: 'date', nullable: true },
              close_date: { type: 'string', format: 'date', nullable: true },
              earnest_money: { type: 'number', nullable: true },
              listing_price: { type: 'number', nullable: true },
              parcel_number: { type: 'string', nullable: true },
              nwmls_number: { type: 'string', nullable: true },
              city_state: { type: 'string', nullable: true },
              title_co: { type: 'string', nullable: true },
              title_officer: { type: 'string', nullable: true },
              items_that_stay: { type: 'string', nullable: true },
              escrow_officer: { type: 'string', nullable: true },
              escrow_address: { type: 'string', nullable: true },
              escrow_agent_email: { type: 'string', nullable: true },
              title_number: { type: 'string', nullable: true },
              lender: { type: 'string', nullable: true },
              age: { type: 'string', format: 'date-time', nullable: true },
              team_id: { type: 'string', nullable: true, description: 'Optional team ID' },
              selected_task_ids: { type: 'array', items: { type: 'string' } },
              selected_tasks: {
                type: 'array',
                description: 'Array of task objects. Each item must include `transaction_task_type`. Do not send `type`.',
                items: { '$ref' => '#/components/schemas/SelectedTaskRequestItem' }
              },
              checklist_id: { type: 'string', nullable: true },
              base_date: { type: 'string', format: 'date', nullable: true },
              user_upload_id: { type: 'string', nullable: true },
              user_upload_ids: { type: 'array', items: { type: 'string' } }
            },
            required: [ 'amount', 'description', 'date', 'address', 'transaction_category' ]
          },
          TransactionsIdPutRequest: {
            type: 'object',
            description: 'Flat JSON request body in snake_case.',
            properties: {
              amount: { type: 'number' },
              description: { type: 'string' },
              date: { type: 'string', format: 'date' },
              address: { type: 'string' },
              agent_name: { type: 'string', nullable: true },
              agent_email: { type: 'string', nullable: true },
              agent_phone: { type: 'string', nullable: true },
              agent_paid: { type: 'boolean', nullable: true },
              broker_mint_email: { type: 'string', nullable: true },
              buyer_comm: { type: 'string', nullable: true },
              listing_comm: { type: 'string', nullable: true },
              list_sale_percent: { type: 'number', nullable: true },
              closing_costs: { type: 'number', nullable: true },
              transaction_category: { type: 'string', enum: [ 'PSA', 'LISTING' ] },
              psa_type: { type: 'string', enum: [ 'RESIDENTIAL', 'VACANT_LAND', 'MANUFACTURED_HOME_LEASED_LAND', 'CONDOMINIUM', 'MULTIFAMILY', 'COMMERCIAL' ] },
              listing_type: { type: 'string', nullable: true },
              buyers_and_sellers: { type: 'string', nullable: true },
              parcel_number: { type: 'string', nullable: true },
              nwmls_number: { type: 'string', nullable: true },
              city_state: { type: 'string', nullable: true },
              items_that_stay: { type: 'string', nullable: true },
              escrow_officer: { type: 'string', nullable: true },
              escrow_address: { type: 'string', nullable: true },
              escrow_agent_email: { type: 'string', nullable: true },
              title_number: { type: 'string', nullable: true },
              lender: { type: 'string', nullable: true },
              age: { type: 'string', format: 'date-time', nullable: true },
              close_date: { type: 'string', format: 'date', nullable: true },
              pend_date: { type: 'string', format: 'date', nullable: true },
              earnest_money: { type: 'number', nullable: true },
              listing_price: { type: 'number', nullable: true },
              title_co: { type: 'string', nullable: true },
              title_officer: { type: 'string', nullable: true },
              archived_at: { type: 'string', format: 'date-time', nullable: true },
              status: {
                type: 'string',
                enum: [ 'PENDING_INSPECTION', 'IN_PROGRESS', 'PENDING_APPRAISAL', 'CLEAR_TO_CLOSE', 'CLOSED', 'COMPLETED', 'CANCELLED', 'ARCHIVE' ]
              },
              team_id: { type: 'string', nullable: true },
              selected_tasks: {
                type: 'array',
                description: 'Array of task objects. Each item must include `transaction_task_type`. Do not send `type`.',
                items: { '$ref' => '#/components/schemas/SelectedTaskRequestItem' }
              }
            }
          },
          TransactionSummary: {
            type: 'object',
            required: [ 'id', 'amount', 'description', 'date', 'address', 'closeDate', 'pendDate', 'userId', 'lender', 'titleCo', 'titleOfficer', 'titleNumber', 'escrowOfficer', 'parcelNumber', 'nwmlsNumber', 'isActive', 'createdAt', 'updatedAt', 'transactionCategory', 'transactionTasks', 'totalTasks', 'totalCompletedTasks', 'userUploads', 'totalUploads' ],
            properties: {
              id: { type: 'string' },
              amount: { type: 'number', nullable: true },
              description: { type: 'string' },
              date: { type: 'string', format: 'date', nullable: true },
              age: { type: 'string', nullable: true },
              address: { type: 'string', nullable: true },
              isActive: { type: 'boolean' },
              createdAt: { type: 'string', format: 'date-time' },
              updatedAt: { type: 'string', format: 'date-time' },
              agentEmail: { type: 'string', nullable: true },
              agentName: { type: 'string', nullable: true },
              agentPaid: { type: 'boolean', nullable: true },
              agentPhone: { type: 'string', nullable: true },
              brokerMintEmail: { type: 'string', nullable: true },
              buyerComm: { type: 'string', nullable: true },
              cityState: { type: 'string', nullable: true },
              closeDate: { type: 'string', format: 'date-time', nullable: true },
              closingCosts: { type: 'number', nullable: true },
              earnestMoney: { type: 'number', nullable: true },
              escrowAddress: { type: 'string', nullable: true },
              escrowOfficer: { type: 'string', nullable: true },
              escrowAgentEmail: { type: 'string', nullable: true },
              itemsThatStay: { type: 'string', nullable: true },
              lender: { type: 'string', nullable: true },
              listSalePercent: { type: 'number', nullable: true },
              listingComm: { type: 'string', nullable: true },
              listingPrice: { type: 'number', nullable: true },
              nwmlsNumber: { type: 'string', nullable: true },
              parcelNumber: { type: 'string', nullable: true },
              pendDate: { type: 'string', format: 'date-time', nullable: true },
              statusChangedNwmls: { type: 'string', nullable: true },
              titleCo: { type: 'string', nullable: true },
              titleNumber: { type: 'string', nullable: true },
              titleOfficer: { type: 'string', nullable: true },
              userId: { type: 'string' },
              buyersAndSellers: { type: 'string', nullable: true },
              representing: { type: 'array', items: { type: 'string' }, nullable: true },
              archivedAt: { type: 'string', format: 'date-time', nullable: true },
              deletedAt: { type: 'string', format: 'date-time', nullable: true },
              transactionCategory: { type: 'string', enum: [ 'PSA', 'LISTING' ] },
              listingType: { type: 'string', nullable: true },
              psaType: { type: 'string', enum: [ 'RESIDENTIAL', 'VACANT_LAND', 'MANUFACTURED_HOME_LEASED_LAND', 'CONDOMINIUM', 'MULTIFAMILY', 'COMMERCIAL' ], nullable: true },
              status: { type: 'string', nullable: true },
              transactionTasks: {
                type: 'array',
                items: { '$ref' => '#/components/schemas/TransactionTask' }
              },
              totalTasks: { type: 'integer' },
              totalCompletedTasks: { type: 'integer' },
              userUploads: {
                type: 'array',
                items: {
                  type: 'object',
                  properties: {
                    id: { type: 'string' },
                    userId: { type: 'string' },
                    uploadedBy: { type: 'string', nullable: true },
                    relatedTransactionId: { type: 'string', nullable: true },
                    aiProcessingStatus: { type: 'string', nullable: true },
                    aiProcessingResult: { type: 'object', nullable: true },
                    aiProcessingCachedAt: { type: 'string', format: 'date-time', nullable: true },
                    createdAt: { type: 'string', format: 'date-time' },
                    updatedAt: { type: 'string', format: 'date-time' },
                    file: { type: 'object', nullable: true }
                  }
                }
              },
              totalUploads: { type: 'integer' }
            }
          },
          TransactionDetail: {
            type: 'object',
            required: [ 'id', 'amount', 'description', 'date', 'address', 'closeDate', 'pendDate', 'userId', 'lender', 'titleCo', 'titleOfficer', 'titleNumber', 'escrowOfficer', 'parcelNumber', 'nwmlsNumber', 'isActive', 'createdAt', 'updatedAt', 'transactionCategory', 'transactionTasks', 'totalTasks', 'totalCompletedTasks', 'userUploads', 'totalUploads' ],
            properties: {
              id: { type: 'string' },
              amount: { type: 'number', nullable: true },
              description: { type: 'string' },
              date: { type: 'string', format: 'date', nullable: true },
              age: { type: 'string', nullable: true },
              address: { type: 'string', nullable: true },
              isActive: { type: 'boolean' },
              createdAt: { type: 'string', format: 'date-time' },
              updatedAt: { type: 'string', format: 'date-time' },
              agentEmail: { type: 'string', nullable: true },
              agentName: { type: 'string', nullable: true },
              agentPaid: { type: 'boolean', nullable: true },
              agentPhone: { type: 'string', nullable: true },
              brokerMintEmail: { type: 'string', nullable: true },
              buyerComm: { type: 'string', nullable: true },
              cityState: { type: 'string', nullable: true },
              closeDate: { type: 'string', format: 'date-time', nullable: true },
              closingCosts: { type: 'number', nullable: true },
              earnestMoney: { type: 'number', nullable: true },
              escrowAddress: { type: 'string', nullable: true },
              escrowOfficer: { type: 'string', nullable: true },
              escrowAgentEmail: { type: 'string', nullable: true },
              itemsThatStay: { type: 'string', nullable: true },
              lender: { type: 'string', nullable: true },
              listSalePercent: { type: 'number', nullable: true },
              listingComm: { type: 'string', nullable: true },
              listingPrice: { type: 'number', nullable: true },
              nwmlsNumber: { type: 'string', nullable: true },
              parcelNumber: { type: 'string', nullable: true },
              pendDate: { type: 'string', format: 'date-time', nullable: true },
              statusChangedNwmls: { type: 'string', nullable: true },
              titleCo: { type: 'string', nullable: true },
              titleNumber: { type: 'string', nullable: true },
              titleOfficer: { type: 'string', nullable: true },
              userId: { type: 'string' },
              buyersAndSellers: { type: 'string', nullable: true },
              representing: { type: 'array', items: { type: 'string' }, nullable: true },
              archivedAt: { type: 'string', format: 'date-time', nullable: true },
              deletedAt: { type: 'string', format: 'date-time', nullable: true },
              transactionCategory: { type: 'string', enum: [ 'PSA', 'LISTING' ] },
              listingType: { type: 'string', nullable: true },
              psaType: { type: 'string', enum: [ 'RESIDENTIAL', 'VACANT_LAND', 'MANUFACTURED_HOME_LEASED_LAND', 'CONDOMINIUM', 'MULTIFAMILY', 'COMMERCIAL' ], nullable: true },
              status: { type: 'string', nullable: true },
              transactionTasks: {
                type: 'array',
                items: { '$ref' => '#/components/schemas/TransactionTask' }
              },
              totalTasks: { type: 'integer' },
              totalCompletedTasks: { type: 'integer' },
              userUploads: {
                type: 'array',
                items: {
                  type: 'object',
                  properties: {
                    id: { type: 'string' },
                    userId: { type: 'string' },
                    uploadedBy: { type: 'string', nullable: true },
                    relatedTransactionId: { type: 'string', nullable: true },
                    aiProcessingStatus: { type: 'string', nullable: true },
                    aiProcessingResult: { type: 'object', nullable: true },
                    aiProcessingCachedAt: { type: 'string', format: 'date-time', nullable: true },
                    createdAt: { type: 'string', format: 'date-time' },
                    updatedAt: { type: 'string', format: 'date-time' },
                    file: { type: 'object', nullable: true }
                  }
                }
              },
              totalUploads: { type: 'integer' }
            }
          },
          TransactionTask: {
            type: 'object',
            required: [ 'id', 'name', 'description', 'information', 'dueDate', 'completed', 'status', 'type', 'transactionId', 'taskId', 'address' ],
            properties: {
              id: { type: 'string' },
              name: { type: 'string' },
              description: { type: 'string', nullable: true },
              information: { type: 'string', nullable: true },
              dueDate: { type: 'string', format: 'date-time' },
              completed: { type: 'boolean' },
              status: {
                type: 'string',
                enum: [ 'PAST_DUE', 'ON_TRACK', 'COMING_UP', 'COMPLETED' ]
              },
              transactionId: { type: 'string' },
              type: { type: 'string', enum: [ 'TASK', 'FORM' ] },
              taskId: { type: 'string' },
              checklistTaskId: { type: 'string', nullable: true },
              priority: { type: 'integer', nullable: true },
              address: { type: 'string' }
            }
          },
          TransactionTaskListResponse: {
            type: 'object',
            properties: {
              data: {
                type: 'array',
                items: { '$ref' => '#/components/schemas/TransactionTask' }
              },
              pagination: {
                type: 'object',
                properties: {
                  page: { type: 'integer' },
                  limit: { type: 'integer' },
                  total: { type: 'integer' },
                  totalPages: { type: 'integer' }
                }
              },
              success: { type: 'boolean' }
            }
          },
          UrgentTasksResponse: {
            type: 'object',
            required: [ 'urgent_tasks', 'overdue_count', 'due_soon_count' ],
            properties: {
              urgent_tasks: {
                type: 'array',
                items: { '$ref' => '#/components/schemas/TransactionTask' }
              },
              overdue_count: { type: 'integer' },
              due_soon_count: { type: 'integer' }
            }
          }
        }
      }
    }
  }

  # Specify the format of the output Swagger file when running 'rswag:specs:swaggerize'.
  # The openapi_specs configuration option has the filename including format in
  # the key, this may want to be changed to avoid putting yaml in json files.
  # Defaults to json. Accepts ':json' and ':yaml'.
  config.openapi_format = :yaml
end
