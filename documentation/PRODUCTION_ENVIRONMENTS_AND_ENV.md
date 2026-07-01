# Production Environments and Environment Variables

This document describes production environment details for all platforms and how to correctly update environment variables in the backend (SubiAPI) when using Render for infrastructure.

---

## Platform Overview

| Platform        | Purpose                          | URL / Notes                                      |
|----------------|-----------------------------------|--------------------------------------------------|
| **Render**     | Hosting (API + Worker + DB)       | Web Service, Background Worker, PostgreSQL        |
| **AWS ECR**    | Docker image registry             | Images built by GitHub Actions, pulled by Render |
| **AWS S3**     | File storage (Active Storage)    | Configured via Rails credentials / env           |
| **Frontend**   | Web app (React Router / Vite)     | Separate repo (Web); set `VITE_*` at build time |

Production domain: **oksubi.com** (app: app.oksubi.com; staging: staging.oksubi.com as referenced in config).

---

## Render Services

Deployments use **Render** with Docker images stored in **AWS ECR**. Two Render services use the same image:

1. **Web Service (API)**  
   - Serves HTTP/HTTPS, runs migrations on deploy when `RUN_DB_MIGRATE=true`.  
   - Start command: `bundle exec puma -t 5:5 -p ${PORT:-80} -e ${RACK_ENV:-production}`

2. **Background Worker (Sidekiq)**  
   - Runs Sidekiq; does not run migrations.  
   - Start command: `bundle exec sidekiq -C config/sidekiq.yml`

Both need the same env vars that affect app behavior (e.g. `JWT_SECRET`, `FRONTEND_URL`, `REDIS_URL`). Database and Redis are typically provided by Render add-ons (PostgreSQL, Redis), which set `DATABASE_URL` and `REDIS_URL` when linked.

---

## Backend (SubiAPI) Environment Variables

### Where they are set (Render)

- **Render Dashboard** → your service (Web or Worker) → **Environment** tab.  
- Add or edit **Environment Variables** (and **Environment Groups** if you use them).  
- Changes take effect on the next deploy or manual redeploy.  
- **Sensitive values**: use Render’s “Secret” (lock icon) so they are not shown in logs.

### Required for production

| Variable              | Required | Description |
|-----------------------|----------|-------------|
| `JWT_SECRET`          | Yes      | JWT signing secret (Devise JWT). Fallback: `Rails.application.credentials.secret_key_base`. |
| `RAILS_MASTER_KEY`    | Yes      | Decrypts Rails credentials (Stripe, AWS, etc.). |
| `DATABASE_URL`        | Yes      | PostgreSQL URL. Usually set by Render PostgreSQL add-on. |
| `REDIS_URL`           | Yes      | Redis URL for Sidekiq. Usually set by Render Redis add-on. |
| `GEMINI_API_KEY`      | Yes*     | Google AI (Gemini) for document analysis. *Or OpenAI key in credentials. |
| `FRONTEND_URL`        | Yes      | Full frontend origin (e.g. `https://app.oksubi.com`). Used for OAuth redirects, links in emails, CORS, ActionCable. |
| `BACKEND_URL`         | Yes      | Full API origin (e.g. `https://subi-api.onrender.com`). Used for blob URLs (avatars, logos). |

### AI / document processing

| Variable                         | Required | Description |
|----------------------------------|----------|-------------|
| `OPENAI_TIMEOUT`                 | Recommended | Request timeout (seconds). Default 600. |
| `OPENAI_MAX_RETRIES`            | Optional | Default 3. |
| `OPENAI_RETRY_INTERVAL`         | Optional | Default 2. |
| `OPENAI_RETRY_BACKOFF`          | Optional | Default 2. |
| `OPENAI_RETRY_RANDOMNESS`       | Optional | Default 0.5. |
| `SIDEKIQ_TIMEOUT`               | Recommended | Job timeout (seconds). e.g. 1800. |
| `AI_ANALYSIS_JOB_TIMEOUT`       | Optional | Default 1800. |
| `DOCUMENT_PROCESSOR_API_URL`    | Optional | Override for document processor service. |
| `DOCUMENT_PROCESSOR_TIMEOUT`    | Optional | Default 300. |
| `DOCUMENT_PROCESSOR_JOB_TIMEOUT`| Optional | Default 600. |
| `DISABLE_EVIDENCE_BASED_PROCESSING` | Optional | Set to `true` to disable. |
| `DISABLE_3RD_PARTY_DOCUMENT_PROCESSOR` | Optional | Set to `true` to disable. |

OpenAI key is read from **Rails credentials** (`openai.api_key`) first; fallback: `OPENAI_API_KEY`.

### OAuth (Google / Microsoft)

| Variable                  | Required | Description |
|---------------------------|----------|-------------|
| `GOOGLE_CLIENT_ID`        | If using Google OAuth | Google OAuth client ID. |
| `GOOGLE_CLIENT_SECRET`    | If using Google OAuth | Google OAuth client secret. |
| `MICROSOFT_CLIENT_ID`     | If using Microsoft OAuth | Microsoft app (client) ID. |
| `MICROSOFT_CLIENT_SECRET` | If using Microsoft OAuth | Microsoft client secret. |
| `MICROSOFT_TENANT_ID`     | Optional | Default `common`. |

### Optional features

| Variable                    | Description |
|-----------------------------|-------------|
| `SWAGGER_USERNAME` / `SWAGGER_PASSWORD` | Enable and protect Swagger in production. |
| `CORS_ALLOWED_ORIGINS`     | Comma-separated origins. Defaults to `FRONTEND_URL` + localhost. |
| `SLACK_WEBHOOK_URL`        | Slack notifications (e.g. processing cancelled). |
| `SLACK_WEBHOOK_URL_REPORTED`| Slack for problem reports. |
| `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` / `AWS_REGION` | If using AWS Textract (can also use credentials). |
| `TWILIO_SID` / `TWILIO_AUTH_TOKEN` / `TWILIO_PHONE_NUMBER` | If using Twilio (credentials take precedence). |
| `ALLOW_NOTIFICATION_JOB_ANYTIME` | Set to `true` to allow past-due notification job outside normal window. |

### Rails / runtime

| Variable           | Description |
|--------------------|-------------|
| `PORT`             | Set by Render. Puma uses it. |
| `RACK_ENV`         | Usually `production`. |
| `RUN_DB_MIGRATE`   | Set to `true` on the **Web** service to run migrations on deploy. |

Stripe: **secret_key** and **webhook_secret** come from **Rails credentials** only (no ENV). See [STRIPE_SETUP.md](STRIPE_SETUP.md). Price IDs can use credentials or ENV fallbacks: `STRIPE_PREMIUM_MONTHLY_PRICE_ID`, `STRIPE_PREMIUM_YEARLY_PRICE_ID`.

---

## Steps to Correctly Update Env in the Backend (Render)

1. **Open Render**  
   Go to [dashboard.render.com](https://dashboard.render.com) and select the correct **team** and **service** (Web API or Worker).

2. **Go to Environment**  
   Click the service → **Environment** in the left sidebar.

3. **Add or edit variables**  
   - **Key**: exact name (e.g. `FRONTEND_URL`).  
   - **Value**: new value. Use **Secret** for passwords, API keys, `JWT_SECRET`, `RAILS_MASTER_KEY`.  
   - Save.

4. **Apply to both services**  
   If a variable affects both API and Sidekiq (e.g. `REDIS_URL`, `JWT_SECRET`, `FRONTEND_URL`), update it on **both** the Web Service and the Background Worker so they stay in sync.

5. **Redeploy**  
   Env changes apply on next deploy. Use **Manual Deploy** → **Deploy latest commit** (or trigger a deploy from CI) so the new env is picked up without code changes.

6. **Verify**  
   - Check service logs in Render for startup errors.  
   - Call `/health` on the API.  
   - Test one flow that uses the changed config (e.g. login if you changed `FRONTEND_URL` or OAuth vars).

### Checklist when adding a new env var

- [ ] Variable name matches what the code expects (see list above or grep for `ENV[...]` in the repo).  
- [ ] Set on **Web** and **Worker** if both need it.  
- [ ] Marked as **Secret** in Render if it’s sensitive.  
- [ ] Redeploy after saving.  
- [ ] Document in this file or in the team’s runbook if it’s required for production.

---

## Frontend (Web) Production Env

The Web app is a separate repo. Build-time env is via **Vite** (`VITE_*`):

| Variable                    | Description |
|-----------------------------|-------------|
| `VITE_BASE_URL`             | API base URL (e.g. `https://subi-api.onrender.com`). |
| `VITE_WEBSOCKET_URL`        | ActionCable WebSocket URL (e.g. `wss://subi-api.onrender.com/cable`). |
| `VITE_STRIPE_PUBLISHABLE_KEY` | Stripe publishable key (must match backend Stripe mode). |

These must be set in the environment where `npm run build` (or the equivalent) runs (e.g. Render Static Site or your CI/CD) so they are baked into the client bundle.

---

## Credentials (Rails) vs ENV

- **Rails credentials** (`rails credentials:edit -e production`): Stripe `secret_key` and `webhook_secret`, optional AWS/OpenAI/Twilio keys.  
- **ENV on Render**: Everything listed in the tables above.  
- Never commit real secrets to the repo; use Render secrets and Rails credentials.

---

## Related Docs

- [DOCKER_DEPLOYMENT.md](../DOCKER_DEPLOYMENT.md) – Render + ECR deploy, start commands, GitHub Actions.  
- [MIGRATIONS_AND_SERVICES.md](MIGRATIONS_AND_SERVICES.md) – Migrations and when they run (`RUN_DB_MIGRATE`).  
- [STRIPE_SETUP.md](STRIPE_SETUP.md) – Stripe credentials and env.  
- [README.md](../README.md) – General setup and Render link.
