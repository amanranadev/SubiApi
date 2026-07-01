# Migrations and Backend Services

This document describes how to run database migrations and how backend services are structured and used.

---

## Database Migrations

### Local development

From the project root:

| Command | Purpose |
|--------|--------|
| `rails db:create` | Create the database (PostgreSQL). |
| `rails db:migrate` | Run all pending migrations. |
| `rails db:rollback` | Roll back the last migration. |
| `rails db:seed` | Load seed data (optional). |
| `rails db:reset` | Drop, create, migrate, and seed (fresh DB). |
| `rails db:prepare` | Create DB if missing and run migrations (idempotent). |

**First-time or clean setup:**

```bash
bundle install
rails db:create
rails db:migrate
rails db:seed   # optional
```

**After pulling new migrations:**

```bash
rails db:migrate
```

**Test database:** Use the same commands with `RAILS_ENV=test` when needed, e.g.:

```bash
rails db:test:prepare
# or
RAILS_ENV=test rails db:migrate
```

### Creating a new migration

```bash
rails generate migration MigrationName
# or with a specific change:
rails generate migration AddColumnToTable column_name:type
```

Edit the generated file in `db/migrate/` (use `change` with reversible DSL, or `up`/`down`). Then run:

```bash
rails db:migrate
```

Migrations are timestamped (e.g. `20250622125549_convert_tables_to_uuid.rb`). Do not edit migrations that have already been run in shared environments.

### Docker (local)

With Docker Compose:

```bash
docker compose exec web rails db:prepare
docker compose exec web rails db:migrate
```

For the test database:

```bash
docker compose exec -e RAILS_ENV=test web rails db:test:prepare
```

### Migration-only (e.g. CI or one-off containers)

The `bin/migrate-only` script only runs migrations and exits (no server):

```bash
bin/migrate-only
# runs: bundle check → bundle install if needed → rails db:migrate
```

Use this when the deploy or pipeline runs migrations in a separate step from the web process.

### Production / Docker entrypoint

`bin/docker-entrypoint` does **not** run migrations by default. It only runs them when:

- `RUN_DB_MIGRATE=true` is set, or
- The command is not Sidekiq (workers skip migrations).

So in production you typically either:

1. Set `RUN_DB_MIGRATE=true` for the web service so migrations run on deploy, or  
2. Run migrations in a separate job/container (e.g. using `bin/migrate-only`) before starting the app.

Database config is in `config/database.yml`. Production often uses `DATABASE_URL`. Development uses PostgreSQL (e.g. `subi_development`) with credentials in that file or env.

---

## Backend Services Overview

Services live under `app/services/`. They encapsulate external APIs, document processing, AI, calendars, and notifications. Controllers and **background jobs** (Sidekiq) call these services; the web process does not do long-running work directly.

### How services are used

- **Controllers** call services for request-scoped work (e.g. calendar list, health check).  
- **Jobs** (`app/jobs/`) call services for heavy or slow work (document extraction, AI analysis, calendar sync).  
- Jobs are enqueued from controllers or other jobs and processed by Sidekiq (`bundle exec sidekiq` or via `bin/dev` with Foreman).

---

## Service catalog

### AI (`app/services/ai/`)

- **`Ai::AiService`** – Main entry for document analysis. Uses OpenAI (RubyLLM) and supports evidence-based processing. Extracts structured data from PSA/listing text.  
  - Used by: `AiDocumentAnalysisJob`.  
  - Requires: `OPENAI_API_KEY` or Rails credentials `openai.api_key`.

- **`Ai::EvidenceBasedProcessor`** – Evidence-based pipeline used by `AiService` (facts, deadlines, state rules).

- **`Ai::ContactCategorizationService`** – Categorizes contacts using AI.  
  - Used by: `AiContactMatchingJob`.

Other AI modules under `ai/` support the main flow: fact extraction, deadline engine, form detection, clause classification, Washington deadline catalog, etc.

### Document processing

- **`DocumentExtractionService`** – Extracts text from uploads (PDF, DOCX, images). Uses `pdf-reader`, HexaPDF, and optionally **`AwsTextractService`** for OCR when AWS credentials are present.  
  - Used by: `DocumentExtractionJob`, and indirectly by the AI analysis pipeline when it needs document text.

- **`DocumentProcessorService`** – Calls an external document processor API (multipart POST to `/process`). Returns structured transaction data.  
  - Config: `DOCUMENT_PROCESSOR_API_URL`, optional `DOCUMENT_PROCESSOR_TIMEOUT`.  
  - Used by: `DocumentProcessorJob`.

- **`PdfPageProcessor`** – Page-level PDF handling used by extraction.

- **`AwsTextractService`** – AWS Textract OCR; used by `DocumentExtractionService` when configured (Rails credentials or env for AWS).

### Calendars

- **`GoogleCalendar::GoogleCalendarService`** – Google Calendar API (list calendars, create/update/delete events).  
  - Initialized with a `ConnectedAccount`.  
  - Used by: `GoogleCalendarSyncJob`, calendar controllers.

- **`MicrosoftCalendar::MicrosoftCalendarService`** – Microsoft Graph Calendar API.  
  - Used by: `MicrosoftCalendarSyncJob`, calendar controllers.

- **`AppleCalendar::AppleCalendarService`** – Apple CalDAV (iCloud) calendar.  
  - Used by: `AppleCalendarSyncJob`, calendar controllers.

- **`IcalFeedService`** – iCal feed parsing (e.g. for user calendar URLs).

### Notifications and messaging

- **`JobNotificationService`** – Broadcasts job progress to clients (e.g. ActionCable `JobStatusChannel`).

- **`NotificationTriggerService`** – Evaluates and fires notification triggers.  
  - Used by: `NotificationTriggerJob`.

- **`UserNotificationPreferenceService`** – Resolves how to notify a user (email, SMS, etc.).

- **`TwilioSmsService`** – Sends SMS via Twilio.

- **`SmsResponseService`** – Handles incoming SMS (e.g. webhooks).

Mailers and notification classes live in `app/mailers/` and `app/notifications/`; services provide the logic they need.

### Other services

- **`StripeService`** – Stripe billing/payments.
- **`Rollout::RolloutTmsService`** – TMS (transaction management) sync. Used by: `RolloutTmsSyncJob`.
- **`ChatService`** – Chat/conversation logic (e.g. for user chats).
- **`ContactImportService`** – Importing contacts.
- **`ChecklistApplicationService`** – Applying checklists to transactions.
- **`TransactionEmailService`** – Transaction-related email.
- **`UploadCancellationService`** – Cancelling document processing.
- **`VoiceService`** – Voice/call integration.
- **`TimezoneService`**, **`BusinessDayCalendar`**, **`DateCalculationService`** – Time and date helpers used by deadlines and tasks.

---

## Background jobs that use services

| Job | Service(s) |
|-----|------------|
| `AiDocumentAnalysisJob` | `Ai::AiService`, `DocumentExtractionService` (indirect) |
| `AiContactMatchingJob` | `Ai::ContactCategorizationService` |
| `DocumentExtractionJob` | `DocumentExtractionService` |
| `DocumentProcessorJob` | `DocumentProcessorService` |
| `GoogleCalendarSyncJob` | `GoogleCalendar::GoogleCalendarService` |
| `MicrosoftCalendarSyncJob` | `MicrosoftCalendar::MicrosoftCalendarService` |
| `AppleCalendarSyncJob` | `AppleCalendar::AppleCalendarService` |
| `NotificationTriggerJob` | `NotificationTriggerService` |
| `RolloutTmsSyncJob` | `Rollout::RolloutTmsService` |

Run the app and workers together locally with:

```bash
bin/dev
```

This starts Rails and Sidekiq via Foreman (`Procfile.dev`).

---

## Configuration summary

- **Database:** `config/database.yml`; production often uses `DATABASE_URL`.
- **Migrations in Docker:** `RUN_DB_MIGRATE=true` in entrypoint, or run `bin/migrate-only` in a separate step.
- **AI (OpenAI):** `OPENAI_API_KEY` or Rails credentials `openai.api_key`.
- **Document processor:** `DOCUMENT_PROCESSOR_API_URL`, optional `DOCUMENT_PROCESSOR_TIMEOUT`.
- **AWS (Textract):** Rails credentials `aws.access_key_id`, `aws.secret_access_key`, `aws.region` (or equivalent env).
- **JWT:** `JWT_SECRET` (or Rails `secret_key_base`) for API auth.

For more detail on a given area, see the other docs in `documentation/` (e.g. `DOCUMENT_EXTRACTION.md`, `NOTIFICATION_SYSTEM.md`, `AWS_TEXTRACT_INTEGRATION.md`).
