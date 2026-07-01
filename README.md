# SUBI Rails Application

This README documents the steps necessary to get the application up and running.

## Getting Started

### Prerequisites

**Optional:** Install direnv to automatically add .bin to PATH

**For Docker:**
* Docker and Docker Compose

**For Local Development:**
* Ruby version: 3.3.x
* Rails version: 8.x
* PostgreSQL
* Node.js and npm/yarn for asset compilation

### Setup Instructions

1. Clone the repository
   ```bash
   git clone <repository-url>
   cd SubiAPI
   ```

2. Environment Configuration
   - Copy the sample environment file:
     ```bash
     cp .env.sample .env
     ```
   - Edit the `.env` file and set the following required variables:
     ```
     JWT_SECRET=your_jwt_secret_here
     GEMINI_API_KEY=your_gemini_api_key_here
     # Dotloop OAuth
     DOTLOOP_CLIENT_ID=your_dotloop_client_id
     DOTLOOP_CLIENT_SECRET=your_dotloop_client_secret
     BASE_URL=http://localhost:4000
     ```
   - For PDF OCR processing with AWS Textract, add to Rails credentials:
     ```bash
     rails credentials:edit --environment=development
     ```
     Then add:
     ```yaml
     aws:
       access_key_id: your_aws_access_key_id
       secret_access_key: your_aws_secret_access_key
       region: us-east-1
     ```
   - Note: JWT_SECRET and GEMINI_API_KEY are required for the application to function properly. AWS credentials are optional but recommended for better PDF processing. For Dotloop, configure `DOTLOOP_CLIENT_ID`, `DOTLOOP_CLIENT_SECRET`, and `BASE_URL` used for OAuth callback: `/auth/dotloop/callback`.
   - Large files (>10MB) are automatically processed page-by-page with no size limits.

**Using Docker:**

3. Start the application
   ```bash
   docker compose up -d
   ```

4. Setup the database
   ```bash
   docker compose exec web rails db:prepare
   docker compose exec -e RAILS_ENV=test web rails db:test:prepare
   ```

5. Access the application at `http://localhost:4000`
   - Note: It may take a few minutes for the application to become available

6. Run tests
```bash
docker compose exec -e RAILS_ENV=test web rspec
```

**Using Local Development:**

3. Install dependencies
   ```bash
   bundle install
   ```

4. Database setup
   ```bash
   rails db:create
   rails db:migrate
   rails db:seed # if you want sample data
   ```

5. Start the server
   ```bash
   rails server
   ```

6. Access the application at `http://localhost:4000` (Note: This application runs on port 4000 by default)

## Configuration Details

### JWT Configuration

The application uses JWT (JSON Web Tokens) for authentication. You can set the JWT secret in one of two ways:

1. Using environment variables (recommended for development):
   - Copy the `.env.sample` file to `.env`: `cp .env.sample .env`
   - Edit the `.env` file and set a strong, random string for `JWT_SECRET`
   - The application will automatically use this value for JWT encoding/decoding

2. Using Rails credentials (recommended for production):
   - The application will fall back to using `Rails.application.credentials.secret_key_base` if no JWT_SECRET environment variable is set
   - To edit Rails credentials: `EDITOR=vim rails credentials:edit` (replace vim with your preferred editor)
   - This will open the encrypted credentials file where you can set or update the secret_key_base

Note: For security, make sure your JWT secret is a strong, random string and is kept confidential.

### API Authentication

The API uses JWT for authentication. Here's how to authenticate your requests:

1. Login or Signup:
   - Send a POST request to `/auth/login` or `/auth/signup` with your credentials
   - The response will include a JWT token

2. Use the token for subsequent requests:
   - Include the token in the Authorization header of all subsequent requests
   - Format: `Authorization: Bearer your_token_here`
   - Example: `Authorization: Bearer eyJhbGciOiJIUzI1NiJ9...`

3. Token expiration:
   - Tokens expire after 24 hours
   - If you receive a 401 Unauthorized error, you may need to login again to get a new token

### Gemini API Integration

The application uses Google's Gemini API for AI-powered features. You must set the GEMINI_API_KEY in your .env file to enable these features.

## API Documentation

### Swagger/OpenAPI Documentation

The SUBI API includes comprehensive Swagger documentation that provides:

- **Interactive API Explorer**: Test endpoints directly from the browser
- **Complete Endpoint Documentation**: All available routes, parameters, and responses
- **Authentication Examples**: How to use JWT tokens with each endpoint
- **Request/Response Schemas**: Detailed data structures for all API operations

#### Accessing the API Documentation

1. **Swagger UI (Interactive)**: Visit `http://localhost:4000/api-docs`
   - Browse and test all API endpoints interactively
   - See request/response examples
   - Try out authentication flows

2. **OpenAPI Specification (Raw)**: Visit `http://localhost:4000/api-docs/v1/swagger.yaml`
   - Download the raw OpenAPI 3.0 specification
   - Import into tools like Postman, Insomnia, or other API clients
   - Use for code generation in various programming languages

#### Key API Features Documented

- **Authentication**: JWT-based login/signup, password reset, OAuth providers
- **User Management**: Profile management, email/phone number handling
- **Team Collaboration**: Team creation, member management, role-based access
- **Transaction Management**: Real estate transaction tracking (PSA/LISTING types)
- **Task Management**: Transaction-related tasks with due dates and status tracking
- **File Management**: Document upload and AI-powered analysis
- **Client Management**: Customer relationship management
- **Calendar Integration**: Google Calendar synchronization
- **Real-time Features**: WebSocket connections for live updates

#### For Developers

When adding new API endpoints:

1. **Write RSpec Request Specs**: Include Swagger documentation in your request specs
2. **Generate Documentation**: Run `rails rswag:specs:swaggerize` to update the documentation
3. **Commit Both Files**: Always commit both the spec files and the generated `swagger/v1/swagger.yaml`

Example RSpec spec with Swagger documentation:
```ruby
path '/api/endpoint' do
  post 'Creates a new resource' do
    tags 'Resources'
    consumes 'application/json'
    produces 'application/json'
    security [bearerAuth: []]

    parameter name: :resource, in: :body, schema: {
      type: :object,
      properties: {
        name: { type: :string },
        description: { type: :string }
      }
    }

    response '201', 'resource created' do
      schema type: :object,
        properties: {
          id: { type: :string },
          name: { type: :string },
          description: { type: :string }
        }
      run_test!
    end
  end
end
```

The documentation is automatically generated from these RSpec request specifications, ensuring it stays synchronized with the actual API implementation.

#### Security Considerations

**Important**: API documentation is automatically disabled in production environments for security reasons.

- **Development/Staging**: Swagger UI is freely accessible at `/api-docs`
- **Production**: Swagger endpoints are disabled by default to prevent exposing API structure to unauthorized users

If you need API documentation in production (for internal teams), you can:

1. **Enable with Basic Authentication**: Set environment variables:
   ```bash
   SWAGGER_USERNAME=your_username
   SWAGGER_PASSWORD=your_secure_password
   ```

2. **Alternative**: Use external documentation hosting (recommended) by exporting the OpenAPI spec:
   ```bash
   # Generate and host documentation externally
   rails rswag:specs:swaggerize
   # Upload swagger/v1/swagger.yaml to your documentation platform
   ```

This approach protects your API structure from being exposed publicly while still allowing authorized access when needed.

## Development

### Database Creation and Initialization
```
rails db:create
rails db:migrate
rails db:seed # optional, for sample data
```

### Running Tests
```
rspec
```

### Services
The application may use various services such as:
- Background job processing
- Caching
- External API integrations

## Deployment

### Render.com (Current Platform)

This application is configured for automatic deployment on [Render.com](https://render.com) using Docker:

- **Automatic Deployment**: The `main` branch automatically deploys to production via GitHub Actions
- **Docker Environment**: Uses Docker images stored in AWS ECR
- **PDF Processing**: Includes ghostscript, poppler-utils, and mupdf-tools for enhanced PDF processing
- **Environment**: Production environment with Rails 8.x and Ruby 3.3.x

**📋 For detailed deployment instructions, see [DOCKER_DEPLOYMENT.md](DOCKER_DEPLOYMENT.md)**

**📋 For production env details and how to update env vars on Render, see [documentation/PRODUCTION_ENVIRONMENTS_AND_ENV.md](documentation/PRODUCTION_ENVIRONMENTS_AND_ENV.md)**

#### Required Environment Variables on Render

Set these environment variables in your Render dashboard:

1. **Required for Application**:
   ```
   JWT_SECRET=your_secure_jwt_secret_here
   GEMINI_API_KEY=your_gemini_api_key_here
   RAILS_MASTER_KEY=your_rails_master_key_here
   OPENAI_TIMEOUT=600
   OPENAI_MAX_RETRIES=3
   OPENAI_RETRY_INTERVAL=2
   OPENAI_RETRY_BACKOFF=2
   OPENAI_RETRY_RANDOMNESS=0.5
   SIDEKIQ_TIMEOUT=1800
   ```

2. **Database** (automatically configured by Render PostgreSQL add-on):
   ```
   DATABASE_URL=postgresql://... (auto-generated)
   ```

3. **Optional - For Swagger in Production** (if needed for internal teams):
   ```
   SWAGGER_USERNAME=your_username
   SWAGGER_PASSWORD=your_secure_password
   ```

#### Deployment Process

1. **Push to Main**: Any commit to the `main` branch triggers automatic deployment
2. **Build Process**: Render automatically runs migrations and generates API documentation
3. **Health Checks**: Render monitors the application and restarts if needed
4. **SSL**: Automatic HTTPS/SSL certificates provided by Render

#### Accessing Production

- **API Base URL**: Your Render app URL (e.g., `https://your-app-name.onrender.com`)
- **Swagger Documentation**: Disabled in production for security (unless auth enabled)
- **Database**: Managed PostgreSQL instance with automatic backups

#### Production Monitoring

- **Logs**: Available in Render dashboard
- **Metrics**: CPU, memory, and request metrics in Render dashboard
- **Alerts**: Configure notifications for deployment failures or downtime

### Other Deployment Options

While optimized for Render, the application can also be deployed to:
- Heroku
- AWS (with additional configuration)
- Digital Ocean App Platform
- Railway

Remember to configure environment variables and database connections for any alternative platform.
