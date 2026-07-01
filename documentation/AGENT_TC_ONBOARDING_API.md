# Agent and Transaction Coordinator Onboarding API

This document describes the API endpoints for managing agent and transaction coordinator profiles during user onboarding.

## Overview

The system supports three user types:
- `agent` (0): Solo agent
- `transaction_coordinator` (1): Transaction coordinator
- `both` (2): Both agent and transaction coordinator

Users can have separate profiles for each role they fulfill.

## API Endpoints

### Onboarding Profiles (Unified Endpoint)

#### GET /onboarding_profiles
Get the current user's agent and/or transaction coordinator profiles.

**Response:**
```json
{
  "data": {
    "agent": {
      "id": "uuid",
      "agent_name": "John Doe",
      "brokerage_name": "ABC Realty",
      "phone": "(555) 123-4567",
      "email": "john@example.com",
      "license": "12345",
      "avatar_url": "/rails/active_storage/blobs/...",
      "display_name": "John Doe",
      "full_display_name": "John Doe - ABC Realty",
      "has_team": false,
      "has_managing_broker": true,
      "created_at": "2024-01-01T00:00:00Z",
      "updated_at": "2024-01-01T00:00:00Z"
    },
    "transaction_coordinator": {
      "id": "uuid",
      "company_name": "TC Services LLC",
      "name_of_individual": "Jane Smith",
      "what_counties_serve": "King, Pierce, Snohomish",
      "counties_served": ["King", "Pierce", "Snohomish"],
      "phone": "(555) 987-6543",
      "email": "jane@tcservices.com",
      "license": "67890",
      "avatar_url": "/rails/active_storage/blobs/...",
      "display_name": "TC Services LLC",
      "full_display_name": "TC Services LLC - Jane Smith",
      "created_at": "2024-01-01T00:00:00Z",
      "updated_at": "2024-01-01T00:00:00Z"
    }
  },
  "user_type": "both"
}
```

#### POST /onboarding_profiles
Create agent and/or transaction coordinator profiles based on user type.

**Request Body:**
```json
{
  "agent": {
    "agent_name": "John Doe",
    "brokerage_name": "ABC Realty",
    "name_of_team": "Team Alpha",
    "managing_broker_name": "Bob Manager",
    "managing_broker_phone": "(555) 111-2222",
    "phone": "(555) 123-4567",
    "email": "john@example.com",
    "website": "https://johndoe.com",
    "license": "12345",
    "socials": "@johndoe"
  },
  "transaction_coordinator": {
    "company_name": "TC Services LLC",
    "name_of_individual": "Jane Smith",
    "what_counties_serve": "King, Pierce, Snohomish",
    "phone": "(555) 987-6543",
    "email": "jane@tcservices.com",
    "website": "https://tcservices.com",
    "license": "67890",
    "socials": "@tcservices"
  }
}
```

**Response:**
```json
{
  "message": "Profile(s) created successfully",
  "data": {
    "agent": { /* agent object */ },
    "transaction_coordinator": { /* tc object */ }
  }
}
```

#### PUT /onboarding_profiles
Update existing agent and/or transaction coordinator profiles.

**Request Body:** Same as POST, but only include the profiles you want to update.

**Response:**
```json
{
  "message": "Profile(s) updated successfully",
  "data": {
    "agent": { /* updated agent object */ },
    "transaction_coordinator": { /* updated tc object */ }
  }
}
```

## Individual Profile Endpoints

### Agents

#### GET /agents
Get the current user's agent profile.

#### POST /agents
Create an agent profile for the current user.

#### PUT /agents/:id
Update the agent profile.

#### DELETE /agents/:id
Delete the agent profile.

### Transaction Coordinators

#### GET /transaction_coordinators
Get the current user's transaction coordinator profile.

#### POST /transaction_coordinators
Create a transaction coordinator profile for the current user.

#### PUT /transaction_coordinators/:id
Update the transaction coordinator profile.

#### DELETE /transaction_coordinators/:id
Delete the transaction coordinator profile.

## Frontend Integration Example

```typescript
// During onboarding, after user selects their type(s)
const createProfiles = async (formData: AgentDetailsFormData) => {
  const payload: any = {};
  
  if (isAgent) {
    payload.agent = {
      agent_name: formData.agentName,
      brokerage_name: formData.brokerageName,
      name_of_team: formData.nameOfTeam,
      managing_broker_name: formData.managingBrokerName,
      managing_broker_phone: formData.managingBrokerPhone,
      phone: formData.phone,
      email: formData.email,
      website: formData.website,
      license: formData.license,
      socials: formData.socials
    };
  }
  
  if (isTC) {
    payload.transaction_coordinator = {
      company_name: formData.companyName,
      name_of_individual: formData.nameOfIndividual,
      what_counties_serve: formData.whatCountiesServe,
      phone: formData.phone,
      email: formData.email,
      website: formData.website,
      license: formData.license,
      socials: formData.socials
    };
  }
  
  const response = await fetch('/onboarding_profiles', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'Authorization': `Bearer ${token}`
    },
    body: JSON.stringify(payload)
  });
  
  return response.json();
};
```

## Error Handling

All endpoints return appropriate HTTP status codes and error messages:

- `400 Bad Request`: Invalid request data
- `401 Unauthorized`: Missing or invalid authentication token
- `403 Forbidden`: User doesn't have permission to perform action
- `404 Not Found`: Profile not found
- `422 Unprocessable Entity`: Validation errors

Example error response:
```json
{
  "message": "Some profiles could not be created",
  "errors": [
    { "agent": ["Agent name can't be blank", "Email is invalid"] }
  ],
  "data": {
    "transaction_coordinator": { /* successfully created tc object */ }
  }
}
```

## Validation Rules

### Agent Profile
- `agent_name`: Required
- `phone`: Required
- `email`: Required, valid email format, unique per user
- `license`: Required
- `website`: Optional, must be valid URL if provided

### Transaction Coordinator Profile
- `company_name`: Required
- `name_of_individual`: Required
- `phone`: Required
- `email`: Required, valid email format, unique per user
- `license`: Required
- `website`: Optional, must be valid URL if provided

## Notes

- Users can only have one agent profile and one transaction coordinator profile
- Phone numbers are automatically normalized to standard format
- Email addresses are automatically normalized to lowercase
- Avatar uploads are handled via Active Storage
- All timestamps are in ISO 8601 format
