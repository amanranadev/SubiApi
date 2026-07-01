# ECR Authentication Renewal System

This directory contains scripts and workflows to automatically handle ECR authentication renewal for Render deployments.

## Problem

AWS ECR authentication tokens expire after 12 hours. When Render tries to pull Docker images from ECR with expired tokens, deployments fail with errors like:
```
[ERROR] Failed to trigger Render service deployment
[ERROR] Response: {"message":"lookup error: the provided URL (209479291332.dkr.ecr.us-east-1.amazonaws.com/subi-api:latest) could not be fetched."}
```

## Solution

The ECR authentication renewal system provides:

1. **Automatic Renewal**: Scheduled GitHub Actions workflow runs every 6 hours
2. **Deployment Renewal**: ECR tokens are renewed before each deployment
3. **Manual Renewal**: Scripts available for manual token renewal
4. **Multiple API Approaches**: Tries multiple methods to update Render registry credentials
5. **Fallback Instructions**: Provides manual update instructions when API fails

## Files

- `render-deploy.sh` - **NEW**: Main deployment script with robust ECR authentication
- `ecr-auth-renewal.sh` - Legacy script for ECR authentication renewal
- `manual-ecr-update.sh` - Manual token generation and update instructions
- `../.github/workflows/ecr-auth-renewal.yml` - Scheduled renewal workflow
- `../.github/workflows/deploy.yml` - Updated with new deployment script

## Usage

### Automatic (Recommended)
The system automatically handles ECR authentication renewal:
- Every 6 hours via scheduled GitHub Actions
- Before each deployment via GitHub Actions

### Manual Deployment
```bash
# Using the new robust deployment script
./scripts/render-deploy.sh deploy

# Using the legacy script
./scripts/ecr-auth-renewal.sh renew-and-deploy

# Generate fresh token only
./scripts/render-deploy.sh generate-token
```

### Environment Variables
```bash
export RENDER_API_KEY=your_render_api_key
export RENDER_WEB_SERVICE_ID=your_render_service_id
export RENDER_WORKER_SERVICE_ID=your_render_worker_service_id
```

## How It Works

### New Deployment Script (`render-deploy.sh`)

1. **Token Generation**: Uses AWS CLI to generate fresh ECR authentication token
2. **Service Validation**: Checks if Render services are accessible before attempting updates
3. **Multiple API Approaches**: Tries three different methods to update registry credentials:
   - Service patch with `registryCredentials` object
   - Registry credentials endpoint
   - Service configuration update
4. **Fallback Instructions**: If all API methods fail, provides detailed manual update instructions
5. **Retry Logic**: Implements retry logic for deployment triggers
6. **Deployment Trigger**: Triggers Render service deployments with fresh credentials

### Legacy Script (`ecr-auth-renewal.sh`)

1. **Token Generation**: Uses AWS CLI to generate fresh ECR authentication token
2. **Deployment Trigger**: Triggers Render service deployments (credentials are managed separately)
3. **Manual Credential Update**: Provides fresh tokens for manual credential updates in Render dashboard

**Note**: The new script tries multiple approaches to update credentials via API, but if all fail, it provides manual instructions since Render API may not support direct registry credential updates.

## Monitoring

Check the GitHub Actions logs to monitor ECR authentication renewal:
- Scheduled renewal: `.github/workflows/ecr-auth-renewal.yml`
- Deployment renewal: `.github/workflows/deploy.yml`

## Troubleshooting

### Common Issues

1. **Missing Environment Variables**
   - Ensure `RENDER_API_KEY` is set
   - Ensure service IDs are configured

2. **AWS Credentials**
   - Verify AWS credentials have ECR permissions
   - Check AWS region configuration

3. **Render API Issues**
   - Verify Render API key is valid
   - Check service IDs are correct

### Manual Token Check
```bash
# Check if current ECR token is valid
./scripts/ecr-auth-renewal.sh check-expiration
```

## Security

- ECR tokens are generated fresh for each renewal
- Tokens are only valid for 12 hours
- Render API credentials are stored as GitHub secrets
- No long-term credentials are stored in the codebase
