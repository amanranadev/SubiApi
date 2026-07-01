# AI Contact Matching System

This document describes the AI-powered contact matching system that automatically categorizes contacts from Google/Gmail as real estate professionals.

## Overview

The AI Contact Matching system uses OpenAI's GPT-4o-mini model to analyze contact information and email content to automatically identify and categorize real estate professionals into the following categories:

- **LENDER** - Mortgage lenders, loan officers, mortgage brokers
- **TITLE_COMPANY** - Title companies, title agents, title insurance providers  
- **ESCROW_CLOSER** - Escrow officers, closing attorneys, settlement agents
- **INSPECTOR** - Home inspectors, property inspectors, inspection companies
- **OTHER** - Any other real estate professional not in the above categories
- **NOT_REAL_ESTATE** - Not a real estate professional

## How It Works

### 1. Contact Gathering
The system gathers contacts from two sources:
- **Saved Contacts**: Contacts saved in Google Contacts
- **Email Correspondents**: People you've exchanged emails with (searches for real estate-related keywords)

### 2. Email Content Analysis
For contacts with email addresses, the system:
- Searches for recent emails from/to each contact
- Extracts email content to provide additional context for AI analysis
- Limits to first 50 contacts to avoid rate limits

### 3. AI Categorization
The AI analyzes each contact using:
- Contact name and company information
- Email address and domain
- Email content (when available)
- Website information

### 4. Best Match Selection
For each category, the system:
- Sorts contacts by AI confidence score
- Selects the highest confidence match (minimum 60% confidence)
- Saves the best match for each category

## API Endpoints

### Start AI Contact Matching
```http
POST /contacts/ai_match
Content-Type: application/json

{
  "provider": "google_oauth2"  // Optional, defaults to google_oauth2
}
```

**Response:**
```json
{
  "message": "AI contact matching job started. You'll be notified when it's complete.",
  "job_type": "ai_contact_matching",
  "provider": "google_oauth2"
}
```

### Get AI Matches
```http
GET /contacts/ai_matches
```

**Response:**
```json
{
  "contacts": [
    {
      "id": 123,
      "individual_name": "John Smith",
      "company_name": "First National Bank",
      "email": "john@fnb.com",
      "vendor_type": "Lender",
      "ai_confidence": 0.9,
      "ai_reasoning": "Company name indicates banking/lending",
      "confidence_percentage": 90.0,
      "high_confidence_ai": true
    }
  ],
  "grouped_by_type": {
    "Lender": [...],
    "Title Company": [...],
    "Escrow Closer": [...],
    "Inspector": [...]
  },
  "total_matches": 4,
  "categories_found": ["Lender", "Title Company", "Escrow Closer", "Inspector"]
}
```

### Updated Contact Stats
```http
GET /contacts/stats
```

**Response now includes:**
```json
{
  "total_contacts": 150,
  "ai_categorized_contacts": 25,
  "high_confidence_ai_contacts": 18,
  "by_vendor_type": {
    "Lender": 5,
    "Title Company": 4,
    "Escrow Closer": 3,
    "Inspector": 2,
    "Other": 11
  }
}
```

## Database Changes

### New Contact Fields
- `ai_confidence` (decimal, precision: 3, scale: 2) - AI confidence score (0.0-1.0)
- `ai_reasoning` (text) - AI explanation for the categorization

### New Contact Scopes
- `ai_categorized` - Contacts that have been AI categorized
- `high_confidence` - Contacts with AI confidence >= 0.7

### New Contact Methods
- `ai_categorized?` - Returns true if contact has AI categorization
- `high_confidence_ai?` - Returns true if AI confidence >= 0.7
- `confidence_percentage` - Returns confidence as percentage (e.g., 90.0)

## Background Job

The `AiContactMatchingJob` processes contacts in the background:

1. **Job Started**: Broadcasts job start notification
2. **Contact Gathering**: Collects contacts from Google/Gmail
3. **Email Analysis**: Fetches email content for context
4. **AI Categorization**: Uses OpenAI to categorize contacts
5. **Best Match Selection**: Finds highest confidence match per category
6. **Save Results**: Creates/updates contacts with AI data
7. **Job Completed**: Broadcasts completion with statistics

## Configuration

### Required Environment Variables
- `OPENAI_API_KEY` - OpenAI API key for AI categorization

### Google API Scopes Required
- `https://www.googleapis.com/auth/contacts.readonly`
- `https://www.googleapis.com/auth/gmail.readonly`

## Error Handling

The system includes comprehensive error handling:

- **AI Service Failures**: Returns default categorization (NOT_REAL_ESTATE, 0.0 confidence)
- **Google API Errors**: Logs errors and continues with available data
- **Rate Limiting**: Includes delays between API calls
- **Job Failures**: Broadcasts failure notifications with error details

## Performance Considerations

- **Batch Processing**: Processes contacts in batches of 10
- **Rate Limiting**: 1-second delay between AI API calls
- **Email Limits**: Limits to first 50 contacts for email content
- **Confidence Threshold**: Only saves matches with >60% confidence

## Usage Examples

### React Native Integration

```javascript
// Start AI contact matching
const startAiMatching = async () => {
  try {
    const response = await fetch('/contacts/ai_match', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'Authorization': `Bearer ${token}`
      },
      body: JSON.stringify({ provider: 'google_oauth2' })
    });
    
    const result = await response.json();
    console.log('Job started:', result.message);
  } catch (error) {
    console.error('Error starting AI matching:', error);
  }
};

// Get AI matches
const getAiMatches = async () => {
  try {
    const response = await fetch('/contacts/ai_matches', {
      headers: {
        'Authorization': `Bearer ${token}`
      }
    });
    
    const result = await response.json();
    console.log('AI matches:', result);
  } catch (error) {
    console.error('Error fetching AI matches:', error);
  }
};
```

## Monitoring

The system provides job notifications via ActionCable for real-time updates:

- **Job Started**: When AI matching begins
- **Job Completed**: When matching finishes with statistics
- **Job Failed**: When errors occur with error details

## Testing

Run the test suite:
```bash
bundle exec rspec spec/services/ai/contact_categorization_service_spec.rb
bundle exec rspec spec/jobs/ai_contact_matching_job_spec.rb
```

## Future Enhancements

Potential improvements:
- Support for Microsoft Outlook contacts
- Custom confidence thresholds per category
- Manual override of AI categorizations
- Bulk categorization of existing contacts
- Integration with transaction workflows
