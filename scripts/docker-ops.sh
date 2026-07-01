#!/bin/bash

# Docker Operations Script for SUBI API
# This script helps with building, pushing, and managing Docker images for ECR

set -e

# Configuration
AWS_REGION="us-east-1"
ECR_REPOSITORY="subi-api"
IMAGE_NAME="subi-api"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Helper functions
log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Get AWS account ID
get_account_id() {
    aws sts get-caller-identity --query Account --output text
}

# Login to ECR
ecr_login() {
    log_info "Logging into Amazon ECR..."
    aws ecr get-login-password --region $AWS_REGION | docker login --username $(get_account_id) --password-stdin $(get_account_id).dkr.ecr.$AWS_REGION.amazonaws.com
    log_success "Successfully logged into ECR"
}

# Create ECR repository if it doesn't exist
create_ecr_repo() {
    log_info "Checking if ECR repository exists..."
    if aws ecr describe-repositories --repository-names $ECR_REPOSITORY --region $AWS_REGION >/dev/null 2>&1; then
        log_info "ECR repository '$ECR_REPOSITORY' already exists"
    else
        log_info "Creating ECR repository '$ECR_REPOSITORY'..."
        aws ecr create-repository --repository-name $ECR_REPOSITORY --region $AWS_REGION
        log_success "ECR repository created successfully"
    fi
}

# Build Docker image
build_image() {
    log_info "Building Docker image for linux/amd64 platform..."
    docker build --platform linux/amd64 -t $IMAGE_NAME .
    
    # Verify the platform of the built image
    log_info "Verifying image platform..."
    
    # Try multiple methods to get platform information
    local arch=""
    local os=""
    
    # Method 1: Try docker image inspect (most reliable for images)
    arch=$(docker image inspect $image_name --format='{{.Architecture}}' 2>/dev/null)
    os=$(docker image inspect $image_name --format='{{.Os}}' 2>/dev/null)
    
    # Method 2: If that fails, try docker inspect
    if [ -z "$arch" ] || [ -z "$os" ]; then
        arch=$(docker inspect $image_name --format='{{.Architecture}}' 2>/dev/null)
        os=$(docker inspect $image_name --format='{{.Os}}' 2>/dev/null)
    fi
    
    # Method 3: If still failing, try the config format
    if [ -z "$arch" ] || [ -z "$os" ]; then
        arch=$(docker inspect $image_name --format='{{.Config.Architecture}}' 2>/dev/null)
        os=$(docker inspect $image_name --format='{{.Config.Os}}' 2>/dev/null)
    fi
    
    # Method 4: If still failing, try the manifest format
    if [ -z "$arch" ] || [ -z "$os" ]; then
        local manifest_info=$(docker image inspect $image_name --format='{{json .}}' 2>/dev/null | jq -r '.Architecture // .Config.Architecture // "unknown"' 2>/dev/null)
        local os_info=$(docker image inspect $image_name --format='{{json .}}' 2>/dev/null | jq -r '.Os // .Config.Os // "unknown"' 2>/dev/null)
        arch=${manifest_info:-"unknown"}
        os=${os_info:-"unknown"}
    fi
    
    log_info "Built image platform: $os/$arch"
    
    if [ "$arch" = "amd64" ] && [ "$os" = "linux" ]; then
        log_success "Docker image built successfully for linux/amd64 platform"
    elif [ "$arch" = "unknown" ] || [ "$os" = "unknown" ]; then
        log_warning "Could not determine exact platform, but image was built with --platform linux/amd64"
        log_info "This is likely correct for Render deployment"
    else
        log_error "Image was built for $os/$arch instead of linux/amd64"
        return 1
    fi
}

# Tag image for ECR
tag_image() {
    local tag=${1:-latest}
    local account_id=$(get_account_id)
    local ecr_uri="$account_id.dkr.ecr.$AWS_REGION.amazonaws.com/$ECR_REPOSITORY:$tag"
    
    log_info "Tagging image for ECR..."
    docker tag $IMAGE_NAME:latest $ecr_uri
    log_success "Image tagged as $ecr_uri"
}

# Push image to ECR
push_image() {
    local tag=${1:-latest}
    local account_id=$(get_account_id)
    local ecr_uri="$account_id.dkr.ecr.$AWS_REGION.amazonaws.com/$ECR_REPOSITORY:$tag"
    
    log_info "Pushing image to ECR..."
    docker push $ecr_uri
    log_success "Image pushed to ECR successfully"
}

# Test image locally
test_image() {
    log_info "Testing Docker image locally..."
    log_warning "Make sure to set RAILS_MASTER_KEY environment variable"
    log_warning "Note: Database migrations will run automatically on startup"
    
    # Check if RAILS_MASTER_KEY is set
    if [ -z "$RAILS_MASTER_KEY" ]; then
        log_error "RAILS_MASTER_KEY environment variable is not set"
        log_info "Set it with: export RAILS_MASTER_KEY=your_master_key"
        exit 1
    fi
    
    # Clean up any existing test container
    docker stop subi-api-test 2>/dev/null || true
    docker rm subi-api-test 2>/dev/null || true
    
    log_info "Starting container with new startup process..."
    log_info "Startup sequence: bundle install → db:migrate → puma server"
    log_warning "Note: Database connection required for migrations"
    docker run -d -p 3000:80 \
        -e RAILS_MASTER_KEY=$RAILS_MASTER_KEY \
        -e PORT=80 \
        -e RACK_ENV=development \
        --name subi-api-test $IMAGE_NAME
    
    # Wait for container to start and complete startup sequence
    log_info "Waiting for application startup (this may take 30-60 seconds)..."
    log_info "Monitoring container logs..."
    
    # Monitor logs for startup completion
    local max_attempts=30
    local attempt=0
    local server_started=false
    
    while [ $attempt -lt $max_attempts ]; do
        attempt=$((attempt + 1))
        log_info "Startup attempt $attempt/$max_attempts..."
        
        # Check if container is still running
        if ! docker ps | grep -q subi-api-test; then
            log_error "Container stopped unexpectedly. Checking logs:"
            docker logs subi-api-test
            exit 1
        fi
        
        # Check for server startup in logs
        if docker logs subi-api-test 2>&1 | grep -q "Puma starting"; then
            log_success "Puma server detected in logs!"
            server_started=true
            break
        fi
        
        # Check for errors in logs
        if docker logs subi-api-test 2>&1 | grep -i "error\|failed\|exception"; then
            log_warning "Errors detected in logs, but continuing to wait..."
        fi
        
        sleep 2
    done
    
    if [ "$server_started" = false ]; then
        log_error "Server did not start within expected time. Container logs:"
        docker logs subi-api-test
        exit 1
    fi
    
    # Additional wait for server to be fully ready
    log_info "Waiting for server to be fully ready..."
    sleep 5
    
    # Test health endpoint
    log_info "Testing health endpoint..."
    local health_attempts=0
    local max_health_attempts=10
    
    while [ $health_attempts -lt $max_health_attempts ]; do
        health_attempts=$((health_attempts + 1))
        
        if curl -f http://localhost:3000/health >/dev/null 2>&1; then
            log_success "Health check passed! Application is running correctly."
            log_info "Access the API at:"
            log_info "  - Health check: http://localhost:3000/health"
            log_info "  - API docs: http://localhost:3000/api-docs (if in development)"
            log_info "  - Root: http://localhost:3000/"
            log_info "  - Puma config: 5:5 threads, port 80, development mode"
            break
        else
            if [ $health_attempts -eq $max_health_attempts ]; then
                log_error "Health check failed after $max_health_attempts attempts. Container logs:"
                docker logs subi-api-test
                exit 1
            else
                log_info "Health check attempt $health_attempts/$max_health_attempts failed, retrying..."
                sleep 3
            fi
        fi
    done
    
    log_info "To stop: docker stop subi-api-test && docker rm subi-api-test"
}

# Clean up local images
cleanup() {
    log_info "Cleaning up local Docker images..."
    docker rmi $IMAGE_NAME:latest 2>/dev/null || true
    log_success "Cleanup completed"
}

# Renew ECR authentication for Render
renew_ecr_auth() {
    log_info "Renewing ECR authentication for Render services..."
    
    # Check if ECR auth renewal script exists
    if [ ! -f "scripts/ecr-auth-renewal.sh" ]; then
        log_error "ECR auth renewal script not found at scripts/ecr-auth-renewal.sh"
        return 1
    fi
    
    # Make script executable
    chmod +x scripts/ecr-auth-renewal.sh
    
    # Run the renewal script
    if [ -n "$RENDER_API_KEY" ] && [ -n "$RENDER_WEB_SERVICE_ID" ]; then
        log_info "Running ECR authentication renewal with Render API..."
        ./scripts/ecr-auth-renewal.sh renew-and-deploy
    else
        log_warning "RENDER_API_KEY or RENDER_WEB_SERVICE_ID not set, skipping Render credential update"
        log_info "Generating fresh ECR token only..."
        ./scripts/ecr-auth-renewal.sh generate-token
    fi
}

# Show usage
usage() {
    echo "Usage: $0 [COMMAND] [OPTIONS]"
    echo ""
    echo "Commands:"
    echo "  setup     - Create ECR repository and login"
    echo "  build     - Build Docker image for linux/amd64"
    echo "  tag       - Tag image for ECR (default: latest)"
    echo "  push      - Push image to ECR (default: latest)"
    echo "  deploy    - Full deployment (build, tag, push)"
    echo "  renew-auth - Renew ECR authentication for Render services"
    echo "  test      - Test image locally with full startup sequence"
    echo "  logs      - Show logs from test container"
    echo "  verify    - Verify image platform compatibility"
    echo "  cleanup   - Clean up local images"
    echo "  info      - Show ECR information and startup process"
    echo ""
    echo "Examples:"
    echo "  $0 setup"
    echo "  $0 deploy"
    echo "  $0 build            # Build single image for both web and worker"
    echo "  $0 tag v1.0.0"
    echo "  $0 push v1.0.0"
    echo "  $0 renew-auth       # Renew ECR auth for Render (requires RENDER_API_KEY)"
    echo "  $0 test"
    echo "  $0 logs"
    echo "  $0 verify"
}

# Verify platform of an image
verify_platform() {
    local image_name=${1:-$IMAGE_NAME}
    log_info "Verifying platform for image: $image_name"
    
    # Check if image exists
    if ! docker inspect $image_name >/dev/null 2>&1; then
        log_error "Image $image_name does not exist"
        return 1
    fi
    
    # Try multiple methods to get platform information
    local arch=""
    local os=""
    
    # Method 1: Try docker image inspect (most reliable for images)
    arch=$(docker image inspect $image_name --format='{{.Architecture}}' 2>/dev/null)
    os=$(docker image inspect $image_name --format='{{.Os}}' 2>/dev/null)
    
    # Method 2: If that fails, try docker inspect
    if [ -z "$arch" ] || [ -z "$os" ]; then
        arch=$(docker inspect $image_name --format='{{.Architecture}}' 2>/dev/null)
        os=$(docker inspect $image_name --format='{{.Os}}' 2>/dev/null)
    fi
    
    # Method 3: If still failing, try the config format
    if [ -z "$arch" ] || [ -z "$os" ]; then
        arch=$(docker inspect $image_name --format='{{.Config.Architecture}}' 2>/dev/null)
        os=$(docker inspect $image_name --format='{{.Config.Os}}' 2>/dev/null)
    fi
    
    # Method 4: If still failing, try the manifest format
    if [ -z "$arch" ] || [ -z "$os" ]; then
        local manifest_info=$(docker image inspect $image_name --format='{{json .}}' 2>/dev/null | jq -r '.Architecture // .Config.Architecture // "unknown"' 2>/dev/null)
        local os_info=$(docker image inspect $image_name --format='{{json .}}' 2>/dev/null | jq -r '.Os // .Config.Os // "unknown"' 2>/dev/null)
        arch=${manifest_info:-"unknown"}
        os=${os_info:-"unknown"}
    fi
    
    log_info "Image platform: $os/$arch"
    
    if [ "$arch" = "amd64" ] && [ "$os" = "linux" ]; then
        log_success "Image is compatible with Render (linux/amd64)"
        return 0
    elif [ "$arch" = "unknown" ] || [ "$os" = "unknown" ]; then
        log_warning "Could not determine exact platform, but image was built with --platform linux/amd64"
        log_info "This is likely compatible with Render deployment"
        return 0
    else
        log_error "Image platform $os/$arch is not compatible with Render (requires linux/amd64)"
        return 1
    fi
}

# Show container logs
show_logs() {
    log_info "Showing logs for test container..."
    if docker ps | grep -q subi-api-test; then
        docker logs -f subi-api-test
    else
        log_error "Test container 'subi-api-test' is not running"
        log_info "Start it with: $0 test"
    fi
}

# Show ECR information
show_info() {
    local account_id=$(get_account_id)
    echo "ECR Configuration:"
    echo "  Account ID: $account_id"
    echo "  Region: $AWS_REGION"
    echo "  Repository: $ECR_REPOSITORY"
    echo "  Full URI: $account_id.dkr.ecr.$AWS_REGION.amazonaws.com/$ECR_REPOSITORY"
    echo ""
    echo "To use with Render:"
    echo "  Set Dockerfile Path: Dockerfile"
    echo "  Set Docker Context: ."
    echo "  Environment: Docker"
    echo "  Platform: linux/amd64 (automatically handled)"
    echo ""
    echo "Startup Process:"
    echo "  1. Bundle install (if needed)"
    echo "  2. Database migration (rails db:migrate)"
    echo "  3. Puma server start (5:5 threads, configurable port)"
}

# Main script logic
case "${1:-}" in
    setup)
        create_ecr_repo
        ecr_login
        ;;
    build)
        build_image
        ;;
    tag)
        tag_image "$2"
        ;;
    push)
        push_image "$2"
        ;;
    deploy)
        build_image
        tag_image "$2"
        push_image "$2"
        ;;
    renew-auth)
        renew_ecr_auth
        ;;
    test)
        test_image
        ;;
    cleanup)
        cleanup
        ;;
    verify)
        verify_platform "$2"
        ;;
    logs)
        show_logs
        ;;
    info)
        show_info
        ;;
    *)
        usage
        exit 1
        ;;
esac
