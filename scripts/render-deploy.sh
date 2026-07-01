#!/bin/bash

# Render Deployment Script with ECR Authentication
# This script handles ECR authentication renewal and Render deployments
# It uses a more robust approach to handle Render's API limitations

set -e

# Configuration
AWS_REGION="us-east-1"
ECR_REPOSITORY="subi-api"
RENDER_API_BASE="https://api.render.com/v1"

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

# Generate fresh ECR authentication token
generate_ecr_token() {
    local silent="${1:-}"
    if [ "$silent" != "silent" ]; then
        log_info "Generating fresh ECR authentication token..." >&2
    fi
    
    local account_id=$(get_account_id)
    local ecr_registry="$account_id.dkr.ecr.$AWS_REGION.amazonaws.com"
    
    # Get fresh ECR login password (redirect errors to stderr)
    local ecr_password=$(aws ecr get-login-password --region $AWS_REGION 2>&1)
    
    # Check if we got an error message instead of a token
    if echo "$ecr_password" | grep -q "error\|Error\|ERROR" 2>/dev/null; then
        if [ "$silent" != "silent" ]; then
            log_error "Failed to generate ECR authentication token" >&2
            log_error "AWS error: $ecr_password" >&2
        fi
        return 1
    fi
    
    if [ -z "$ecr_password" ]; then
        if [ "$silent" != "silent" ]; then
            log_error "Failed to generate ECR authentication token (empty response)" >&2
        fi
        return 1
    fi
    
    if [ "$silent" != "silent" ]; then
        log_success "ECR authentication token generated successfully" >&2
    fi
    
    # Output only the token to stdout (for capturing in variables)
    echo "$ecr_password"
}

# Check if Render service exists and is accessible
check_render_service() {
    local service_id="$1"
    local render_api_key="$2"
    
    if [ -z "$service_id" ] || [ -z "$render_api_key" ]; then
        log_error "Missing required parameters for service check"
        return 1
    fi
    
    log_info "Checking Render service $service_id..."
    
    local response=$(curl -s -H "Authorization: Bearer $render_api_key" \
        "$RENDER_API_BASE/services/$service_id")
    
    if echo "$response" | grep -q '"id"'; then
        log_success "Render service is accessible"
        return 0
    else
        log_error "Render service not found or not accessible"
        log_error "Response: $response"
        return 1
    fi
}

# Get registry credential ID for a service
get_registry_credential_id() {
    local service_id="$1"
    local render_api_key="$2"
    
    log_info "Getting registry credential ID for service $service_id..." >&2
    
    # Get service details to find registry credential ID
    local service_response=$(curl -s -H "Authorization: Bearer $render_api_key" \
        "$RENDER_API_BASE/services/$service_id")
    
    # Check for registryCredential.id (the correct field name)
    if echo "$service_response" | grep -q '"registryCredential"'; then
        local credential_id=$(echo "$service_response" | jq -r '.registryCredential.id' 2>/dev/null)
        if [ "$credential_id" != "null" ] && [ -n "$credential_id" ]; then
            log_success "Found registry credential ID: $credential_id" >&2
            echo "$credential_id"
            return 0
        fi
    fi
    
    # Fallback: Check for registryCredentialId (legacy field name)
    if echo "$service_response" | grep -q '"registryCredentialId"'; then
        local credential_id=$(echo "$service_response" | jq -r '.registryCredentialId' 2>/dev/null)
        if [ "$credential_id" != "null" ] && [ -n "$credential_id" ]; then
            log_success "Found registry credential ID (legacy): $credential_id" >&2
            echo "$credential_id"
            return 0
        fi
    fi
    
    log_warning "No registry credential ID found for service" >&2
    return 1
}

# Verify image exists in ECR
verify_ecr_image() {
    local image_tag="${1:-latest}"
    
    log_info "Verifying image exists in ECR..."
    
    local account_id=$(get_account_id)
    local ecr_registry="$account_id.dkr.ecr.$AWS_REGION.amazonaws.com"
    local image_uri="$ecr_registry/$ECR_REPOSITORY:$image_tag"
    
    if aws ecr describe-images --repository-name "$ECR_REPOSITORY" --image-ids imageTag="$image_tag" --region "$AWS_REGION" >/dev/null 2>&1; then
        log_success "Image $image_uri exists in ECR"
        return 0
    else
        log_error "Image $image_uri not found in ECR"
        log_info "Available tags in repository:"
        aws ecr list-images --repository-name "$ECR_REPOSITORY" --region "$AWS_REGION" --query 'imageIds[*].imageTag' --output text 2>/dev/null || log_warning "Could not list images"
        return 1
    fi
}

# Update Render service registry credentials using the correct API
update_render_credentials() {
    local service_id="$1"
    local ecr_password="$2"
    local render_api_key="$3"
    
    if [ -z "$service_id" ] || [ -z "$ecr_password" ] || [ -z "$render_api_key" ]; then
        log_error "Missing required parameters for Render credential update"
        return 1
    fi
    
    log_info "Attempting to update Render service registry credentials..."
    
    local account_id=$(get_account_id)
    local ecr_registry="$account_id.dkr.ecr.$AWS_REGION.amazonaws.com"
    local credentials_updated=0
    local response=""
    
    # Get the registry credential ID for this service
    local credential_id
    credential_id=$(get_registry_credential_id "$service_id" "$render_api_key")
    if [ $? -ne 0 ] || [ -z "$credential_id" ]; then
        log_warning "Could not find registry credential ID, trying alternative approaches..."
        
        # Fallback: Try to update via service patch
        log_info "Trying fallback: Service patch..."
        response=$(curl -s -X PATCH \
            -H "Authorization: Bearer $render_api_key" \
            -H "Content-Type: application/json" \
            -d "{
                \"service\": {
                    \"registryCredentials\": {
                        \"server\": \"$ecr_registry\",
                        \"username\": \"$account_id\",
                        \"password\": \"$ecr_password\"
                    }
                }
            }" \
            "$RENDER_API_BASE/services/$service_id")
        
        if echo "$response" | grep -q '"id"'; then
            log_success "Registry credentials updated successfully via service patch"
            credentials_updated=1
        fi
    else
        # Update the registry credential using the correct API endpoint
        log_info "Updating registry credential $credential_id..."
        
        
        # Create JSON payload with proper escaping using the correct API format
        local json_payload=$(jq -n --arg registry "AWS_ECR" --arg name "ECR Credentials" --arg username "$account_id" --arg authToken "$ecr_password" '{
            registry: $registry,
            name: $name,
            username: $username,
            authToken: $authToken
        }')
        
        response=$(curl -s -X PATCH \
            -H "Authorization: Bearer $render_api_key" \
            -H "Content-Type: application/json" \
            -H "Accept: application/json" \
            -d "$json_payload" \
            "$RENDER_API_BASE/registrycredentials/$credential_id")
        
        # Check if the response contains the credential ID (success indicator)
        if [ -n "$response" ] && echo "$response" | grep -q '"id"' && echo "$response" | grep -q '"updatedAt"'; then
            log_success "Registry credentials updated successfully via registry credentials API"
            log_info "Updated credential: $(echo "$response" | jq -r '.id' 2>/dev/null)"
            credentials_updated=1
        else
            log_warning "API response did not indicate success"
            log_info "Response: $response"
        fi
    fi
    
    if [ $credentials_updated -eq 0 ]; then
        log_warning "Failed to update registry credentials via API"
        if [ -n "$response" ]; then
            log_info "Response: $response"
        fi
        log_error "CREDENTIAL UPDATE FAILED - Manual intervention required"
        echo ""
        echo "=========================================="
        echo "ECR CREDENTIALS FOR MANUAL UPDATE"
        echo "=========================================="
        echo "Registry Server: $ecr_registry"
        echo "Username: $account_id"
        echo "Password: $ecr_password"
        echo "=========================================="
        echo ""
        log_info "To update credentials manually:"
        echo "1. Go to https://dashboard.render.com"
        echo "2. Navigate to your service: $service_id"
        echo "3. Go to 'Settings' > 'Registry'"
        echo "4. Update the password with the token above"
        echo "5. Save the changes"
        echo ""
        log_warning "Deployment will fail if credentials are not updated manually"
        return 1
    fi
    
    return 0
}

# Deploy service with retry logic
deploy_render_service() {
    local service_id="$1"
    local render_api_key="$2"
    local max_retries=3
    local retry_count=0
    
    if [ -z "$service_id" ] || [ -z "$render_api_key" ]; then
        log_error "Missing required parameters for Render deployment"
        return 1
    fi
    
    log_info "Triggering deployment for Render service $service_id..."
    
    while [ $retry_count -lt $max_retries ]; do
        log_info "Deployment attempt $((retry_count + 1))/$max_retries"
        
        # Trigger deployment
        local response=$(curl -s -X POST \
            -H "Authorization: Bearer $render_api_key" \
            -H "Content-Type: application/json" \
            "$RENDER_API_BASE/services/$service_id/deploys")
        
        # Check if deployment was triggered successfully
        if echo "$response" | grep -q '"id"'; then
            local deploy_id=$(echo "$response" | jq -r '.id' 2>/dev/null || echo "unknown")
            log_success "Render service deployment triggered successfully (ID: $deploy_id)"
            return 0
        else
            log_warning "Deployment attempt $((retry_count + 1)) failed"
            log_warning "Response: $response"
            
            # Check for specific error types
            if echo "$response" | grep -q "lookup error"; then
                log_error "Image lookup failed - This usually means:"
                log_error "1. ECR credentials are incorrect or expired"
                log_error "2. The image tag does not exist in ECR"
                log_error "3. Render cannot access the ECR registry"
                log_error "4. Network/firewall issues between Render and ECR"
            fi
            
            if [ $retry_count -lt $((max_retries - 1)) ]; then
                log_info "Waiting 15 seconds before retry..."
                sleep 15
            fi
        fi
        
        retry_count=$((retry_count + 1))
    done
    
    log_error "Failed to trigger Render service deployment after $max_retries attempts"
    return 1
}

# Full deployment process with ECR authentication
deploy_with_ecr_auth() {
    local web_service_id="$1"
    local worker_service_id="$2"
    local render_api_key="$3"
    
    log_info "Starting deployment process with ECR authentication..."
    
    # Verify image exists in ECR before proceeding
    log_info "Verifying Docker image exists in ECR..."
    if ! verify_ecr_image "latest"; then
        log_error "Docker image 'latest' not found in ECR. Cannot proceed with deployment."
        log_info "Please ensure the image has been built and pushed to ECR first."
        return 1
    fi
    
    # Generate fresh ECR token
    local ecr_password=$(generate_ecr_token)
    if [ $? -ne 0 ]; then
        log_error "Failed to generate ECR token"
        return 1
    fi
    
    log_info "Generated fresh ECR token: ${ecr_password:0:10}..."
    
    # Check services are accessible
    if [ -n "$web_service_id" ]; then
        check_render_service "$web_service_id" "$render_api_key" || {
            log_error "Web service check failed"
            return 1
        }
    fi
    
    if [ -n "$worker_service_id" ]; then
        check_render_service "$worker_service_id" "$render_api_key" || {
            log_error "Worker service check failed"
            return 1
        }
    fi
    
    # Try to update credentials for web service
    local credentials_updated=1
    if [ -n "$web_service_id" ]; then
        log_info "Updating credentials for web service..."
        if ! update_render_credentials "$web_service_id" "$ecr_password" "$render_api_key"; then
            log_warning "Failed to update credentials for web service via API"
            credentials_updated=0
        fi
    fi
    
    # Try to update credentials for worker service
    if [ -n "$worker_service_id" ]; then
        log_info "Updating credentials for worker service..."
        if ! update_render_credentials "$worker_service_id" "$ecr_password" "$render_api_key"; then
            log_warning "Failed to update credentials for worker service via API"
            credentials_updated=0
        fi
    fi
    
    # Wait for credentials to propagate (longer wait if updated via API)
    if [ $credentials_updated -eq 1 ]; then
        log_info "Credentials updated successfully. Waiting 30 seconds for propagation..."
        sleep 30
    else
        log_warning "Credentials were not updated via API. Waiting 60 seconds in case of manual update..."
        log_warning "If credentials were not updated manually, deployment will fail."
        sleep 60
    fi
    
    # Deploy web service
    if [ -n "$web_service_id" ]; then
        deploy_render_service "$web_service_id" "$render_api_key" || {
            log_error "Web service deployment failed"
            log_error "This may be due to:"
            log_error "1. ECR credentials not being updated correctly"
            log_error "2. Image not accessible from Render's network"
            log_error "3. Image platform mismatch (must be linux/amd64)"
            return 1
        }
    fi
    
    # Deploy worker service
    if [ -n "$worker_service_id" ]; then
        deploy_render_service "$worker_service_id" "$render_api_key" || {
            log_error "Worker service deployment failed"
            log_error "This may be due to:"
            log_error "1. ECR credentials not being updated correctly"
            log_error "2. Image not accessible from Render's network"
            log_error "3. Image platform mismatch (must be linux/amd64)"
            return 1
        }
    fi
    
    log_success "All deployments completed successfully"
    return 0
}

# Show usage
usage() {
    echo "Usage: $0 [COMMAND] [OPTIONS]"
    echo ""
    echo "Commands:"
    echo "  deploy            - Deploy services with ECR authentication"
    echo "  generate-token    - Generate fresh ECR authentication token"
    echo "  check-service     - Check if Render service is accessible"
    echo "  update-credentials - Update Render service registry credentials"
    echo ""
    echo "Environment Variables Required:"
    echo "  RENDER_API_KEY           - Render API key for authentication"
    echo "  RENDER_WEB_SERVICE_ID    - Render web service ID (optional)"
    echo "  RENDER_WORKER_SERVICE_ID - Render worker service ID (optional)"
    echo ""
    echo "Examples:"
    echo "  $0 deploy"
    echo "  $0 generate-token"
    echo "  $0 check-service"
    echo ""
    echo "For full deployment with both services:"
    echo "  RENDER_WEB_SERVICE_ID=your-web-id RENDER_WORKER_SERVICE_ID=your-worker-id $0 deploy"
}

# Main script logic
case "${1:-}" in
    deploy)
        if [ -z "$RENDER_API_KEY" ]; then
            log_error "RENDER_API_KEY environment variable is required"
            exit 1
        fi
        
        deploy_with_ecr_auth "$RENDER_WEB_SERVICE_ID" "$RENDER_WORKER_SERVICE_ID" "$RENDER_API_KEY"
        ;;
    generate-token)
        generate_ecr_token
        ;;
    check-service)
        if [ -z "$RENDER_API_KEY" ]; then
            log_error "RENDER_API_KEY environment variable is required"
            exit 1
        fi
        
        service_id="${2:-$RENDER_WEB_SERVICE_ID}"
        if [ -z "$service_id" ]; then
            log_error "Service ID is required (provide as argument or set RENDER_WEB_SERVICE_ID)"
            exit 1
        fi
        
        check_render_service "$service_id" "$RENDER_API_KEY"
        ;;
    update-credentials)
        if [ -z "$RENDER_API_KEY" ]; then
            log_error "RENDER_API_KEY environment variable is required"
            exit 1
        fi
        
        service_id="${2:-$RENDER_WEB_SERVICE_ID}"
        if [ -z "$service_id" ]; then
            log_error "Service ID is required (provide as argument or set RENDER_WEB_SERVICE_ID)"
            exit 1
        fi
        
        ecr_password=$(generate_ecr_token 2>/dev/null)
        if [ -z "$ecr_password" ]; then
            log_error "Failed to generate ECR token"
            exit 1
        fi
        update_render_credentials "$service_id" "$ecr_password" "$RENDER_API_KEY"
        ;;
    *)
        usage
        exit 1
        ;;
esac
