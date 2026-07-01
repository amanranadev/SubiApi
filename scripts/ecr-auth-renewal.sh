#!/bin/bash

# ECR Authentication Renewal Script for Render Deployments
# This script handles the renewal of ECR authentication tokens for Render deployments
# ECR tokens expire after 12 hours, so this script ensures fresh authentication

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
    log_info "Generating fresh ECR authentication token..."
    
    local account_id=$(get_account_id)
    local ecr_registry="$account_id.dkr.ecr.$AWS_REGION.amazonaws.com"
    
    # Get fresh ECR login password
    local ecr_password=$(aws ecr get-login-password --region $AWS_REGION)
    
    if [ -z "$ecr_password" ]; then
        log_error "Failed to generate ECR authentication token"
        return 1
    fi
    
    log_success "ECR authentication token generated successfully"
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
    
    log_info "Getting registry credential ID for service $service_id..."
    
    # Get service details to find registry credential ID
    local service_response=$(curl -s -H "Authorization: Bearer $render_api_key" \
        "$RENDER_API_BASE/services/$service_id")
    
    # Check for registryCredential.id (the correct field name)
    if echo "$service_response" | grep -q '"registryCredential"'; then
        local credential_id=$(echo "$service_response" | jq -r '.registryCredential.id' 2>/dev/null)
        if [ "$credential_id" != "null" ] && [ -n "$credential_id" ]; then
            log_success "Found registry credential ID: $credential_id"
            echo "$credential_id"
            return 0
        fi
    fi
    
    # Fallback: Check for registryCredentialId (legacy field name)
    if echo "$service_response" | grep -q '"registryCredentialId"'; then
        local credential_id=$(echo "$service_response" | jq -r '.registryCredentialId' 2>/dev/null)
        if [ "$credential_id" != "null" ] && [ -n "$credential_id" ]; then
            log_success "Found registry credential ID (legacy): $credential_id"
            echo "$credential_id"
            return 0
        fi
    fi
    
    log_warning "No registry credential ID found for service"
    return 1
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
    
    # Get the registry credential ID for this service
    local credential_id=$(get_registry_credential_id "$service_id" "$render_api_key")
    if [ $? -ne 0 ] || [ -z "$credential_id" ]; then
        log_warning "Could not find registry credential ID, trying alternative approaches..."
        
        # Fallback: Try to update via service patch
        log_info "Trying fallback: Service patch..."
        local response1=$(curl -s -X PATCH \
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
        
        if echo "$response1" | grep -q '"id"'; then
            log_success "Registry credentials updated successfully via service patch"
            return 0
        fi
        
        # If fallback fails, provide manual instructions
        log_warning "All API approaches failed to update registry credentials"
        log_info "Fresh ECR credentials generated:"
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
        return 0
    fi
    
    # Update the registry credential using the correct API endpoint
    log_info "Updating registry credential $credential_id..."
    
    # Create JSON payload with proper escaping using the correct API format
    local account_id=$(get_account_id)
    local json_payload=$(jq -n --arg registry "AWS_ECR" --arg name "ECR Credentials" --arg username "$account_id" --arg authToken "$ecr_password" '{
        registry: $registry,
        name: $name,
        username: $username,
        authToken: $authToken
    }')
    
    local response=$(curl -s -X PATCH \
        -H "Authorization: Bearer $render_api_key" \
        -H "Content-Type: application/json" \
        -H "Accept: application/json" \
        -d "$json_payload" \
        "$RENDER_API_BASE/registrycredentials/$credential_id")
    
    
    # Check if the response contains the credential ID (success indicator)
    if echo "$response" | grep -q '"id"' && echo "$response" | grep -q '"updatedAt"'; then
        log_success "Registry credentials updated successfully via registry credentials API"
        log_info "Updated credential: $(echo "$response" | jq -r '.id' 2>/dev/null)"
        return 0
    else
        log_warning "Failed to update registry credentials via API"
        log_info "Response: $response"
        log_info "Fresh ECR credentials generated:"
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
        return 0
    fi
}

# Deploy service with fresh credentials
deploy_render_service() {
    local service_id="$1"
    local render_api_key="$2"
    
    if [ -z "$service_id" ] || [ -z "$render_api_key" ]; then
        log_error "Missing required parameters for Render deployment"
        return 1
    fi
    
    log_info "Triggering deployment for Render service $service_id..."
    
    # Trigger deployment
    local response=$(curl -s -X POST \
        -H "Authorization: Bearer $render_api_key" \
        -H "Content-Type: application/json" \
        "$RENDER_API_BASE/services/$service_id/deploys")
    
    # Check if deployment was triggered successfully
    if echo "$response" | grep -q '"id"'; then
        log_success "Render service deployment triggered successfully"
        return 0
    else
        log_error "Failed to trigger Render service deployment"
        log_error "Response: $response"
        return 1
    fi
}

# Alternative approach: Just trigger deployment (Render will use existing credentials)
trigger_deployment_only() {
    local web_service_id="$1"
    local worker_service_id="$2"
    local render_api_key="$3"
    
    log_info "Triggering deployment with existing ECR credentials..."
    
    # Deploy web service
    if [ -n "$web_service_id" ]; then
        deploy_render_service "$web_service_id" "$render_api_key"
        if [ $? -ne 0 ]; then
            log_error "Failed to deploy web service"
            return 1
        fi
    fi
    
    # Deploy worker service
    if [ -n "$worker_service_id" ]; then
        deploy_render_service "$worker_service_id" "$render_api_key"
        if [ $? -ne 0 ]; then
            log_error "Failed to deploy worker service"
            return 1
        fi
    fi
    
    log_success "Deployment triggered successfully"
}

# Full ECR auth renewal and deployment process
renew_and_deploy() {
    local web_service_id="$1"
    local worker_service_id="$2"
    local render_api_key="$3"
    
    log_info "Starting ECR authentication renewal and deployment process..."
    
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
    if [ -n "$web_service_id" ]; then
        log_info "Updating credentials for web service..."
        update_render_credentials "$web_service_id" "$ecr_password" "$render_api_key"
    fi
    
    # Try to update credentials for worker service
    if [ -n "$worker_service_id" ]; then
        log_info "Updating credentials for worker service..."
        update_render_credentials "$worker_service_id" "$ecr_password" "$render_api_key"
    fi
    
    # Wait for credentials to propagate
    log_info "Waiting for credentials to propagate..."
    sleep 10
    
    # Deploy web service
    if [ -n "$web_service_id" ]; then
        deploy_render_service "$web_service_id" "$render_api_key" || {
            log_error "Web service deployment failed"
            return 1
        }
    fi
    
    # Deploy worker service
    if [ -n "$worker_service_id" ]; then
        deploy_render_service "$worker_service_id" "$render_api_key" || {
            log_error "Worker service deployment failed"
            return 1
        }
    fi
    
    log_success "All deployments completed successfully"
    return 0
}

# Check ECR token expiration
check_token_expiration() {
    log_info "Checking ECR token expiration..."
    
    # Try to get repository information to test current token
    if aws ecr describe-repositories --repository-names $ECR_REPOSITORY --region $AWS_REGION >/dev/null 2>&1; then
        log_success "ECR token is still valid"
        return 0
    else
        log_warning "ECR token appears to be expired or invalid"
        return 1
    fi
}

# Show usage
usage() {
    echo "Usage: $0 [COMMAND] [OPTIONS]"
    echo ""
    echo "Commands:"
    echo "  generate-token     - Generate fresh ECR authentication token"
    echo "  update-credentials - Update Render service registry credentials"
    echo "  deploy            - Trigger Render service deployment"
    echo "  renew-and-deploy  - Full process: renew ECR auth and deploy"
    echo "  deploy-only       - Trigger deployment without credential update"
    echo "  check-expiration  - Check if current ECR token is expired"
    echo ""
    echo "Environment Variables Required:"
    echo "  RENDER_API_KEY           - Render API key for authentication"
    echo "  RENDER_WEB_SERVICE_ID    - Render web service ID (optional)"
    echo "  RENDER_WORKER_SERVICE_ID - Render worker service ID (optional)"
    echo ""
    echo "Examples:"
    echo "  $0 generate-token"
    echo "  $0 renew-and-deploy"
    echo "  $0 deploy-only"
    echo "  $0 check-expiration"
    echo ""
    echo "For full deployment with both services:"
    echo "  RENDER_WEB_SERVICE_ID=your-web-id RENDER_WORKER_SERVICE_ID=your-worker-id $0 renew-and-deploy"
}

# Main script logic
case "${1:-}" in
    generate-token)
        generate_ecr_token
        ;;
    update-credentials)
        if [ -z "$RENDER_API_KEY" ]; then
            log_error "RENDER_API_KEY environment variable is required"
            exit 1
        fi
        
        local service_id="${2:-$RENDER_WEB_SERVICE_ID}"
        if [ -z "$service_id" ]; then
            log_error "Service ID is required (provide as argument or set RENDER_WEB_SERVICE_ID)"
            exit 1
        fi
        
        local ecr_password=$(generate_ecr_token)
        update_render_credentials "$service_id" "$ecr_password" "$RENDER_API_KEY"
        ;;
    deploy)
        if [ -z "$RENDER_API_KEY" ]; then
            log_error "RENDER_API_KEY environment variable is required"
            exit 1
        fi
        
        local service_id="${2:-$RENDER_WEB_SERVICE_ID}"
        if [ -z "$service_id" ]; then
            log_error "Service ID is required (provide as argument or set RENDER_WEB_SERVICE_ID)"
            exit 1
        fi
        
        deploy_render_service "$service_id" "$RENDER_API_KEY"
        ;;
    renew-and-deploy)
        if [ -z "$RENDER_API_KEY" ]; then
            log_error "RENDER_API_KEY environment variable is required"
            exit 1
        fi
        
        renew_and_deploy "$RENDER_WEB_SERVICE_ID" "$RENDER_WORKER_SERVICE_ID" "$RENDER_API_KEY"
        ;;
    deploy-only)
        if [ -z "$RENDER_API_KEY" ]; then
            log_error "RENDER_API_KEY environment variable is required"
            exit 1
        fi
        
        trigger_deployment_only "$RENDER_WEB_SERVICE_ID" "$RENDER_WORKER_SERVICE_ID" "$RENDER_API_KEY"
        ;;
    check-expiration)
        check_token_expiration
        ;;
    *)
        usage
        exit 1
        ;;
esac
