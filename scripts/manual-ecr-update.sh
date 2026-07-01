#!/bin/bash

# Manual ECR Credential Update Helper
# This script generates fresh ECR tokens and provides instructions for manual updates

set -e

# Configuration
AWS_REGION="us-east-1"
ECR_REPOSITORY="subi-api"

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
    
    echo ""
    echo "=========================================="
    echo "ECR CREDENTIALS FOR MANUAL UPDATE"
    echo "=========================================="
    echo "Registry Server: $ecr_registry"
    echo "Username: $account_id"
    echo "Password: $ecr_password"
    echo "=========================================="
    echo ""
    
    log_info "To update credentials in Render:"
    echo "1. Go to your Render dashboard"
    echo "2. Navigate to your service settings"
    echo "3. Go to 'Registry' section"
    echo "4. Update the password with the token above"
    echo "5. Save the changes"
    echo ""
    
    return 0
}

# Show usage
usage() {
    echo "Usage: $0 [COMMAND]"
    echo ""
    echo "Commands:"
    echo "  generate - Generate fresh ECR token and show manual update instructions"
    echo ""
    echo "Examples:"
    echo "  $0 generate"
}

# Main script logic
case "${1:-}" in
    generate)
        generate_ecr_token
        ;;
    *)
        usage
        exit 1
        ;;
esac
