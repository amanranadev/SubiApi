# Docker Deployment Guide for Render with AWS ECR

This guide covers deploying the SUBI API to Render using Docker images stored in AWS ECR (Elastic Container Registry).

## Prerequisites

- AWS account with ECR access
- Render account
- Docker installed locally
- AWS CLI configured
- GitHub repository with the SUBI API code

## Platform Requirements

**Important**: Render requires Docker images to be built for the `linux/amd64` platform. This is automatically handled in the configuration, but if you're building locally on Apple Silicon (M1/M2) Macs, you need to specify the platform explicitly.

## Architecture Overview

```
GitHub → AWS ECR → Render
   ↓        ↓        ↓
  Code   Docker   Production
         Image    Deployment
```

## Step 1: Set Up AWS ECR

### 1.1 Create ECR Repository

```bash
# Create ECR repository
aws ecr create-repository \
    --repository-name subi-api \
    --region us-east-1

# Get login token
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin <account-id>.dkr.ecr.us-east-1.amazonaws.com
```

### 1.2 Build and Push Docker Image

```bash
# Build the Docker image for linux/amd64 platform (required by Render)
docker build --platform linux/amd64 -t subi-api .

# Tag for ECR
docker tag subi-api:latest <account-id>.dkr.ecr.us-east-1.amazonaws.com/subi-api:latest

# Push to ECR
docker push <account-id>.dkr.ecr.us-east-1.amazonaws.com/subi-api:latest
```

## Step 2: Configure Render for Docker Deployment

### 2.1 Create Web Service on Render

1. **Connect Repository:**
   - Go to Render dashboard
   - Click "New +" → "Web Service"
   - Connect your GitHub repository

2. **Configure Service:**
   - **Name**: `subi-api`
   - **Environment**: `Docker`
   - **Dockerfile Path**: `Dockerfile` (or leave blank for auto-detection)
   - **Docker Context**: `.` (root directory)

### 2.2 Set Environment Variables

In Render dashboard, add these environment variables:

```bash
# Required
JWT_SECRET=your_secure_jwt_secret_here
GEMINI_API_KEY=your_gemini_api_key_here
RAILS_MASTER_KEY=your_rails_master_key_here

# Database (auto-configured by Render PostgreSQL add-on)
DATABASE_URL=postgresql://...

# AI Processing Timeouts (Required for reliable AI document analysis)
OPENAI_TIMEOUT=600
OPENAI_MAX_RETRIES=3
OPENAI_RETRY_INTERVAL=2
OPENAI_RETRY_BACKOFF=2
OPENAI_RETRY_RANDOMNESS=0.5
SIDEKIQ_TIMEOUT=1800

# Optional - AWS Textract
AWS_ACCESS_KEY_ID=your_aws_access_key_id
AWS_SECRET_ACCESS_KEY=your_aws_secret_access_key
AWS_REGION=us-east-1

# Optional - Swagger in production
SWAGGER_USERNAME=your_username
SWAGGER_PASSWORD=your_secure_password
```

### 2.3 Add PostgreSQL Database

1. In Render dashboard, go to "New +" → "PostgreSQL"
2. Configure database settings
3. Render will automatically set `DATABASE_URL`

## Step 3: Automated Deployment with GitHub Actions

Create `.github/workflows/deploy.yml`:

```yaml
name: Build and Deploy to Render

on:
  push:
    branches: [main]
  pull_request:
    branches: [main]

jobs:
  build-and-push:
    runs-on: ubuntu-latest
    
    steps:
    - name: Checkout code
      uses: actions/checkout@v4
      
    - name: Configure AWS credentials
      uses: aws-actions/configure-aws-credentials@v4
      with:
        aws-access-key-id: ${{ secrets.AWS_ACCESS_KEY_ID }}
        aws-secret-access-key: ${{ secrets.AWS_SECRET_ACCESS_KEY }}
        aws-region: us-east-1
        
    - name: Login to Amazon ECR
      id: login-ecr
      uses: aws-actions/amazon-ecr-login@v2
      
    - name: Build, tag, and push image to Amazon ECR
      env:
        ECR_REGISTRY: ${{ steps.login-ecr.outputs.registry }}
        ECR_REPOSITORY: subi-api
        IMAGE_TAG: ${{ github.sha }}
      run: |
        docker build -t $ECR_REGISTRY/$ECR_REPOSITORY:$IMAGE_TAG .
        docker push $ECR_REGISTRY/$ECR_REPOSITORY:$IMAGE_TAG
        docker tag $ECR_REGISTRY/$ECR_REPOSITORY:$IMAGE_TAG $ECR_REGISTRY/$ECR_REPOSITORY:latest
        docker push $ECR_REGISTRY/$ECR_REPOSITORY:latest
        
    - name: Deploy to Render
      uses: johnbeynon/render-deploy-action@v0.0.8
      with:
        service-id: ${{ secrets.RENDER_SERVICE_ID }}
        api-key: ${{ secrets.RENDER_API_KEY }}
```

## Step 4: GitHub Secrets Configuration

Add these secrets to your GitHub repository:

```bash
# AWS Credentials
AWS_ACCESS_KEY_ID=your_aws_access_key_id
AWS_SECRET_ACCESS_KEY=your_aws_secret_access_key

# Render Credentials
RENDER_SERVICE_ID=your_render_service_id
RENDER_WORKER_SERVICE_ID=your_render_worker_service_id
RENDER_API_KEY=your_render_api_key
```

## Step 4.1: ECR Authentication Renewal

**Important**: ECR authentication tokens expire after 12 hours. To ensure uninterrupted deployments, the system includes automatic ECR authentication renewal:

### Automatic Renewal
- **Scheduled Renewal**: Runs every 6 hours via GitHub Actions
- **Deployment Renewal**: Automatically renews tokens before each deployment
- **Manual Renewal**: Available via `scripts/ecr-auth-renewal.sh`

### Manual ECR Auth Renewal
```bash
# Renew ECR authentication for Render services
./scripts/docker-ops.sh renew-auth

# Or use the dedicated script directly
./scripts/ecr-auth-renewal.sh renew-and-deploy
```

### Environment Variables for Manual Renewal
```bash
export RENDER_API_KEY=your_render_api_key
export RENDER_WEB_SERVICE_ID=your_render_service_id
export RENDER_WORKER_SERVICE_ID=your_render_worker_service_id
```

## Step 5: Manual Deployment (Alternative)

If you prefer manual deployment:

### 5.1 Build and Push to ECR

```bash
# Build image
docker build -t subi-api .

# Tag for ECR
docker tag subi-api:latest <account-id>.dkr.ecr.us-east-1.amazonaws.com/subi-api:latest

# Push to ECR
docker push <account-id>.dkr.ecr.us-east-1.amazonaws.com/subi-api:latest
```

### 5.2 Deploy to Render

1. Go to Render dashboard
2. Click "Manual Deploy" on your service
3. Select "Deploy latest commit"
4. Render will pull the latest image from ECR

## Docker Image Contents

The Docker image includes:

- **Ruby 3.3.5** - Application runtime
- **Rails 8.x** - Web framework
- **PostgreSQL client** - Database connectivity
- **PDF Processing Tools:**
  - `ghostscript` - PDF flattening and form field processing
  - `poppler-utils` - PDF text extraction (includes `pdftotext`)
  - `mupdf-tools` - Advanced PDF text extraction (includes `mutool`)
- **Image Processing:**
  - `libvips` - High-performance image processing
- **Security:**
  - Non-root user execution
  - Minimal attack surface
  - Secure file permissions

## Application Startup Process

### Web Application (Main Service)
The Docker container follows this startup sequence:

1. **Bundle Install**: Checks and installs gems if needed
2. **Database Migration**: Runs `rails db:migrate` automatically
3. **Server Start**: Launches Puma with configuration:
   - Threads: 5:5 (min:max)
   - Port: Uses `PORT` environment variable (defaults to 80)
   - Environment: Uses `RACK_ENV` environment variable (defaults to production)

### Worker Service (Sidekiq)
The same Docker image can run as a worker by overriding the command:

1. **Bundle Install**: Checks and installs gems if needed
2. **Skip Migrations**: Detects worker mode and skips database migrations
3. **Worker Start**: Launches Sidekiq with configuration:
   - Uses `config/sidekiq.yml` for configuration
   - Connects to the same database as the main application
   - No database migrations (handled by main application)

### Environment Variables

- `PORT`: Server port (default: 80)
- `RACK_ENV`: Rails environment (default: production)
- `RAILS_MASTER_KEY`: Required for Rails credentials

## Render Service Configuration

### Web Application Service
- **Dockerfile**: `Dockerfile`
- **Docker Context**: `.`
- **Environment**: Docker
- **Platform**: linux/amd64 (automatically handled)
- **Start Command**: `bundle exec puma -t 5:5 -p ${PORT:-80} -e ${RACK_ENV:-production}`

### Worker Service (Sidekiq)
- **Dockerfile**: `Dockerfile` (same as web service)
- **Docker Context**: `.`
- **Environment**: Docker
- **Platform**: linux/amd64 (automatically handled)
- **Start Command**: `bundle exec sidekiq -C config/sidekiq.yml`

## Environment-Specific Configuration

### Development
- Uses `Dockerfile.dev` for development environment
- Includes development tools and debugging capabilities

### Production
- Uses optimized `Dockerfile` for production
- Multi-stage build for smaller image size
- Security hardening with non-root user
- Automatic database migrations on startup (web service only)
- Configurable Puma server with environment variables

## Testing the Deployment

### Health Checks

The application includes a comprehensive health check endpoint that verifies:
- Application status
- Environment information
- PDF processing tools availability (ghostscript, pdftotext, mutool)

**Health Check Endpoints**:
- `GET /` - Root endpoint (redirects to health)
- `GET /health` - Detailed health information

### Manual Testing

1. **Check Application Status**:
   ```bash
   curl https://your-app-name.onrender.com/health
   ```

   **Expected Response**:
   ```json
   {
     "status": "ok",
     "message": "SUBI API is running",
     "version": "SubiAPI",
     "environment": "production",
     "timestamp": "2025-10-22T07:56:48.822Z",
     "pdf_processing": {
       "ghostscript": true,
       "pdftotext": true,
       "mutool": true
     }
   }
   ```

2. **Test API Endpoints**:
   ```bash
   curl https://your-app-name.onrender.com/api/auth/login
   ```

3. **Local Testing**:
   ```bash
   # Build single image for both web and worker
   ./scripts/docker-ops.sh build
   ./scripts/docker-ops.sh test
   
   # Test worker mode locally
   docker run -d -p 3001:80 \
     -e RAILS_MASTER_KEY=your_key \
     -e DATABASE_URL=postgresql://postgres:password@host.docker.internal:5432/subi_development \
     --name subi-worker-test \
     subi-api bundle exec sidekiq -C config/sidekiq.yml
   ```

4. **Deploying Both Services**:
   ```bash
   # Build single image
   ./scripts/docker-ops.sh build
   
   # Deploy to ECR (same image for both services)
   ./scripts/docker-ops.sh tag v1.0.0
   ./scripts/docker-ops.sh push v1.0.0
   ```

## Monitoring and Logs

### Render Dashboard
- **Logs**: Real-time application logs
- **Metrics**: CPU, memory, and request metrics
- **Health Checks**: Automatic health monitoring

### AWS ECR
- **Image History**: Track image versions
- **Vulnerability Scanning**: Security scanning of images
- **Lifecycle Policies**: Automatic cleanup of old images

## Troubleshooting

### Build Issues
```bash
# Check Docker build locally
docker build -t subi-api .

# Test image locally
docker run -p 3000:80 -e RAILS_MASTER_KEY=your_key subi-api
```

### Deployment Issues
- Check Render build logs
- Verify ECR image exists
- Ensure environment variables are set
- Check database connectivity

### PDF Processing Issues
- Verify tools are installed: `docker exec <container> which gs pdftotext mutool`
- Test with sample PDF
- Check AWS credentials for Textract

## Security Best Practices

1. **Image Security:**
   - Regular base image updates
   - Vulnerability scanning
   - Minimal dependencies

2. **Runtime Security:**
   - Non-root user execution
   - Secure environment variables
   - Network isolation

3. **Registry Security:**
   - Private ECR repository
   - Access control policies
   - Image signing

## Cost Optimization

1. **ECR Storage:**
   - Lifecycle policies for old images
   - Compression and deduplication

2. **Render Resources:**
   - Right-size service instances
   - Auto-scaling configuration
   - Resource monitoring

## Backup and Recovery

1. **Database:**
   - Render PostgreSQL automatic backups
   - Point-in-time recovery

2. **Application:**
   - ECR image versioning
   - GitHub repository backup
   - Configuration backup
