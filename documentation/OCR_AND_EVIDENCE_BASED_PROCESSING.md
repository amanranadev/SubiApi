# OCR Integration with Evidence-Based Processing

## Overview

The evidence-based processing architecture seamlessly handles both regular PDF text extraction and OCR-extracted text from scanned documents. 

**Important**: OCR is **only used as a fallback** when standard PDF extraction fails. It is NOT used for regular PDFs with text layers, as OCR is expensive and slower than standard extraction.

### When OCR Runs

1. **PDFs with no text layer** (scanned documents): Standard extraction fails → OCR fallback
2. **Image files** (JPG, PNG, etc.): OCR is required (images have no text layer)
3. **Never for regular PDFs**: If standard extraction succeeds, OCR is never called

## OCR Flow

### 1. Document Extraction (`DocumentExtractionJob`)

1. **Primary Extraction**: Attempts standard PDF text extraction using `pdf-reader` and `hexapdf`
   - This is fast and free - used for all PDFs with text layers
   - If successful, extraction stops here (OCR is never called)
2. **OCR Fallback (ONLY if needed)**: 
   - Only triggers if `result_text.strip.empty?` (no text found)
   - Automatically falls back to AWS Textract for scanned/image PDFs
   - OCR is expensive and slow, so we avoid it when possible
3. **Text Storage**: Extracted text (from either method) is stored in `user_upload.extracted_text`
4. **Scanned Flag**: Sets `user_upload.scanned = true` when OCR is used

### 2. AI Processing (`AiDocumentAnalysisJob`)

1. **Text Retrieval**: Retrieves `user_upload.extracted_text` (same regardless of extraction method)
2. **Metadata Enhancement**: Adds `scanned: true` to metadata if OCR was used
3. **Evidence-Based Processing**: Text goes through the same evidence-based pipeline:
   - **Canonicalization**: `TextCanonicalizer` handles both PDF artifacts and OCR spacing issues
   - **Evidence Indexing**: Builds document evidence index from canonicalized text
   - **Fact Extraction**: Extracts facts using same patterns (works with OCR text)
   - **Deadline Resolution**: Computes dates using same rules

### 3. Text Canonicalization

The `TextCanonicalizer` handles both PDF and OCR text issues:

**PDF-Specific Issues:**
- Underscores between characters: `N__o_v_e_m_b__er` → `November`
- Spaced digits with underscores: `2_1_______` → `21`
- Mid-word splits: `wi thin` → `within`

**OCR-Specific Issues:**
- Excessive line breaks: `\n{3,}` → `\n\n`
- Spaced digits: `1 1 / 5 / 2 0 2 5` → `11/5/2025`
- Spaces around separators: `11 / 5 / 2025` → `11/5/2025`

## Frontend Communication

### Response Format

The backend sends results in this format:

```json
{
  "user_upload_id": "123",
  "transaction_data": {
    "pendDate": "11-05-2025",
    "closeDate": "12-24-2025",
    "forms": [...],
    "dateClauses": [...],
    "metadata": {
      "processing_method": "evidence_based_two_pass",
      "scanned": true  // if OCR was used
    }
  },
  "cached": false
}
```

### Frontend Handling

The frontend handles both naming conventions:
- `transaction_data` (snake_case) from WebSocket messages
- `transactionData` (camelCase) from direct API responses

Both are normalized and used consistently throughout the UI.

## Loading States

### Extraction Phase
- Status: "Extracting text from document..."
- Progress: 0-60%
- WebSocket: `DocumentExtractionJob` progress updates

### AI Analysis Phase
- Status: "AI analysis in progress..."
- Progress: 60-100%
- WebSocket: `AiDocumentAnalysisJob` progress updates
- Shows "Analyzing extracted text with AI..." message

### Completion
- Status: "Document processing completed successfully!"
- Progress: 100%
- WebSocket: Job completed with `transaction_data`

## OCR Quality Handling

### Automatic Detection

The system automatically detects OCR text by:
1. `scanned` flag from extraction service
2. Excessive line breaks in text (common OCR artifact)
3. Metadata flag passed to evidence-based processor

### Quality Improvements

1. **Canonicalization**: Fixes spacing and formatting issues
2. **Span Locators**: More tolerant to spacing breaks when finding clauses
3. **Evidence Index**: Uses normalized text for all matching
4. **Fallback Patterns**: Multiple regex patterns handle variations

## AWS Textract Configuration

### Required Credentials

```yaml
# config/credentials.yml.enc
aws:
  access_key_id: your_access_key
  secret_access_key: your_secret_key
  region: us-east-1
```

### File Size Limits

- **Synchronous**: Files ≤ 10MB processed directly
- **Page-by-Page**: Files > 10MB processed page-by-page (no size limit)

### Error Handling

- If OCR fails, extraction job fails with clear error message
- User is notified via Slack/email notification
- Frontend shows error state with retry option

## Testing OCR Integration

### Test Scanned Document

1. Upload a scanned PDF (image-based, no text layer)
2. System should:
   - Detect no text in primary extraction
   - Automatically use AWS Textract
   - Extract text successfully
   - Process through evidence-based pipeline
   - Return results with `scanned: true` in metadata

### Verify Processing

Check logs for:
- `"No text extracted from PDF, attempting OCR fallback"`
- `"Using AWS Textract for OCR extraction"`
- `"Processing OCR/scanned document text"`
- `"Evidence-based processing completed"`

## Troubleshooting

### OCR Not Triggering

- Check AWS credentials are configured
- Verify file is actually scanned (no text layer)
- Check logs for extraction method used

### OCR Text Quality Issues

- Check `TextCanonicalizer` logs for fixes applied
- Review evidence index for extracted dates/numbers
- Verify span locators are finding clauses

### Frontend Not Receiving Results

- Check WebSocket connection status
- Verify job completed successfully
- Check response format matches expected structure
- Review browser console for errors

