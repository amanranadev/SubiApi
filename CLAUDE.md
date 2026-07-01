# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Development Commands

### Database Operations
- `rails db:create` - Create database
- `rails db:migrate` - Run migrations
- `rails db:seed` - Seed database with sample data
- `rails db:reset` - Drop, create, migrate, and seed

### Running the Application
- `rails server` - Start development server (port 4000 in development mode)
- `bin/dev` - Start all services with Foreman (Rails, Sidekiq)
- `bundle install` - Install Ruby dependencies

### Testing
- `rspec` - Run all tests
- `rspec spec/models/` - Run specific test directory
- `rspec spec/models/user_spec.rb` - Run specific test file

### Background Jobs
- `sidekiq` - Start Sidekiq for background job processing

### Code Quality
- `rubocop` - Run Ruby linter
- `brakeman` - Run security scanner

### API Documentation
- `rails rswag:specs:swaggerize` - Generate Swagger documentation from RSpec request specs
- **IMPORTANT**: Run this command whenever you add new endpoints with RSpec request specs
- The generated documentation is available at `/api-docs` and `/api-docs/v1/swagger.yaml`
- Always commit both the spec files and the generated `swagger/v1/swagger.yaml` file
- **Security**: Swagger is disabled in production by default. Use environment variables `SWAGGER_USERNAME` and `SWAGGER_PASSWORD` if needed in production

## Architecture Overview

This is a Rails 8 API-only application with a TypeScript frontend integration. The app manages real estate transactions with task management, team collaboration, and AI-powered document analysis.

### Core Models
- **User**: Devise authentication with JWT tokens, team memberships
- **Transaction**: Core entity (PSA/LISTING) with tasks, file uploads, and AI analysis
- **Team**: Multi-user workspaces with role-based access
- **TransactionTask**: Task management with calendar integrations (Google, Microsoft, Apple)
- **ConnectedAccount**: OAuth integrations (Google, Microsoft) and credential-based (Apple Calendar)

### Key Services
- **AI::AiService**: Google Gemini API integration for document analysis
- **GoogleCalendar::GoogleCalendarService**: Google Calendar API integration
- **MicrosoftCalendar::MicrosoftCalendarService**: Microsoft Graph Calendar API integration
- **AppleCalendar::AppleCalendarService**: Apple iCloud Calendar CalDAV integration

### Authentication & Authorization
- JWT-based authentication via Devise
- CanCanCan for authorization
- OAuth support for Google
- Token denylist for logout/revocation

### Background Processing
- Sidekiq for job processing
- Google Calendar sync jobs
- Token refresh jobs

## Environment Configuration

Required environment variables:
- `JWT_SECRET` - JWT token signing secret
- `GEMINI_API_KEY` - Google AI API key for document analysis
- Database credentials (PostgreSQL)

Copy `.env.sample` to `.env` and configure these values.

## Frontend Integration

The `/frontend` directory contains TypeScript React components:
- API utilities in `app/api/`
- Route components in `app/routes/`
- Onboarding flows including calendar sync

## Testing

Uses RSpec with:
- FactoryBot for test data
- VCR for API mocking
- SimpleCov for coverage
- Shoulda matchers for model testing

## API Structure

RESTful API with:
- **Development server**: `http://localhost:4000` (port 4000)
- JWT authentication on all endpoints
- JSON responses via Jbuilder
- Swagger documentation at `/api-docs`
- CORS enabled for frontend integration

## Real-time WebSocket Integration

ActionCable setup for real-time features:
- **WebSocket server**: `ws://localhost:4000/cable`
- JWT-based WebSocket authentication
- Real-time job status notifications
- Background job progress updates

### WebSocket Usage
- Connect with JWT token: `ws://localhost:4000/cable?token=JWT_TOKEN`
- Subscribe to `JobStatusChannel` for job updates
- Automatic user-specific message routing

## File Storage

- Active Storage for file uploads
- AWS S3 integration configured
- PDF processing for real estate documents

## Security Features

- Brakeman security scanning
- CORS configuration
- JWT token management with denylist
- Parameter filtering for sensitive data

## Tailwind CSS Rules and Best Practices

### Core Principles
- **Always use Tailwind CSS v4.1+** - Ensure the codebase is using the latest version
- **Do not use deprecated or removed utilities** - ALWAYS use the replacement
- **Never use `@apply`** - Use CSS variables, the `--spacing()` function, or framework components instead
- **Check for redundant classes** - Remove any classes that aren't necessary
- **Group elements logically** to simplify responsive tweaks later

### Breaking Changes Reference

#### Removed Utilities (NEVER use these in v4)
| ❌ Deprecated           | ✅ Replacement                                    |
| ----------------------- | ------------------------------------------------- |
| `bg-opacity-*`          | Use opacity modifiers like `bg-black/50`          |
| `text-opacity-*`        | Use opacity modifiers like `text-black/50`        |
| `border-opacity-*`      | Use opacity modifiers like `border-black/50`      |
| `flex-shrink-*`         | `shrink-*`                                        |
| `flex-grow-*`           | `grow-*`                                          |
| `overflow-ellipsis`     | `text-ellipsis`                                   |

#### Renamed Utilities (ALWAYS use the v4 name)
| ❌ v3              | ✅ v4              |
| ------------------ | ------------------ |
| `bg-gradient-*`    | `bg-linear-*`      |
| `shadow-sm`        | `shadow-xs`        |
| `shadow`           | `shadow-sm`        |
| `rounded-sm`       | `rounded-xs`       |
| `rounded`          | `rounded-sm`       |
| `outline-none`     | `outline-hidden`   |
| `ring`             | `ring-3`           |

### Layout and Spacing Rules

#### Always use gap utilities for internal spacing
```html
<!-- ❌ Don't do this -->
<div class="flex">
  <div class="mr-4">Item 1</div>
  <div class="mr-4">Item 2</div>
  <div>Item 3</div>
</div>

<!-- ✅ Do this instead -->
<div class="flex gap-4">
  <div>Item 1</div>
  <div>Item 2</div>
  <div>Item 3</div>
</div>
```

#### General Spacing Guidelines
- **Prefer top and left margins** over bottom and right margins
- **Use padding on parent containers** instead of bottom margins on the last child
- **Always use `min-h-dvh` instead of `min-h-screen`** - `min-h-screen` is buggy on mobile Safari
- **Prefer `size-*` utilities** over separate `w-*` and `h-*` when setting equal dimensions

### Typography Rules

#### Line Heights
- **Never use `leading-*` classes** - Always use line height modifiers with text size
- **Always use fixed line heights from the spacing scale** - Don't use named values

```html
<!-- ❌ Don't do this -->
<p class="text-base leading-7">Text with separate line height</p>

<!-- ✅ Do this instead -->
<p class="text-base/7">Text with line height modifier</p>
```

### Color and Opacity

#### Opacity Modifiers
**Never use `bg-opacity-*`, `text-opacity-*`, etc.** - use the opacity modifier syntax:

```html
<!-- ❌ Don't do this -->
<div class="bg-red-500 bg-opacity-60">Old opacity syntax</div>

<!-- ✅ Do this instead -->
<div class="bg-red-500/60">Modern opacity syntax</div>
```

### Gradient Utilities
- **ALWAYS Use `bg-linear-*` instead of `bg-gradient-*` utilities** - The gradient utilities were renamed in v4

```html
<!-- ✅ Use the new gradient utilities -->
<div class="h-14 bg-linear-to-br from-violet-500 to-fuchsia-500"></div>

<!-- ❌ Do not use bg-gradient-* utilities -->
<div class="h-14 bg-gradient-to-br from-violet-500 to-fuchsia-500"></div>
```

### Common Pitfalls to Avoid
1. **Using old opacity utilities** - Always use `/opacity` syntax like `bg-red-500/60`
2. **Redundant breakpoint classes** - Only specify changes
3. **Space utilities in flex/grid** - Always use gap
4. **Leading utilities** - Use line-height modifiers like `text-sm/6`
5. **@apply directive** - Use components or CSS variables
6. **min-h-screen on mobile** - Use min-h-dvh
7. **Separate width/height** - Use size utilities when equal
8. **Arbitrary values** - Always use Tailwind's predefined scale whenever possible

## Figma Design Implementation

- **Always match Figma values precisely** - Never guess or approximate sizes, spacing, or typography
- **Use the Figma MCP server to verify exact values** - Check font sizes, padding, margins, border radius, and dimensions
- **Don't increase font sizes on responsive breakpoints** unless explicitly shown in the design
- **Maintain exact spacing and sizing** - If Figma shows 16px padding, use `px-4`, not `px-6`
- **Apply border radius to the correct elements** - Individual items vs containers as specified in the design
- **Match background colors and opacity values exactly** - Use the exact rgba values from Figma
- **Verify icon and image sizes** - Don't scale icons larger on desktop unless the design shows it