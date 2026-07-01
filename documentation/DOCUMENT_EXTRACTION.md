# Document Extraction System

This system provides a two-step process for analyzing documents:

1. **Document Text Extraction** - Extracts raw text from uploaded documents
2. **AI Analysis** - Processes the extracted text to extract structured information

## Overview

The document extraction system follows this workflow:

1. User uploads a document via `/file/upload`
2. `DocumentExtractionJob` automatically starts to extract text
3. Once text is extracted, `AiDocumentAnalysisJob` can be triggered to analyze the content
4. Results are cached in the database to avoid reprocessing

## Features

### Text Extraction Methods

- **PDF files**: Uses `pdf-reader` gem for text extraction
- **DOCX files**: Uses `docx` gem for text extraction  
- **Text files**: Direct text reading
- **Fallback**: AWS Textract for OCR when free methods fail

### Smart Processing

- **Free first**: Tries free extraction methods before using paid OCR
- **Scanned detection**: Automatically detects if a document is scanned (image-based)
- **Caching**: Stores extracted text to avoid reprocessing
- **Status tracking**: Monitors extraction and analysis progress

## API Endpoints

### File Upload
```
POST /file/upload
```
- Uploads a file and automatically starts text extraction
- Returns user_upload ID for tracking

### Manual Text Extraction
```
POST /file/:id/extract
```
- Manually triggers text extraction for a specific file
- Useful for retrying failed extractions

### AI Analysis
```
POST /file/:id/analyze
```
- Starts AI analysis of extracted text
- Requires text extraction to be completed first

### File Status
```
GET /files/:id
```
- Returns file information and processing status

## Database Schema

The `user_uploads` table has been extended with:

- `extracted_text`: The raw text extracted from the document
- `extraction_status`: Enum tracking extraction progress
- `scanned`: Boolean indicating if OCR was used
- `extraction_cached_at`: Timestamp of when text was extracted

## Jobs

### DocumentExtractionJob
- Extracts text from uploaded documents
- Tries free methods first, falls back to OCR
- Updates extraction status and caches results

### AiDocumentAnalysisJob (Updated)
- Now requires extracted text to be available
- Processes text instead of raw files
- More efficient and reliable

## Usage Example

```ruby
# 1. Upload a document
response = post '/file/upload', params: { file: file }
user_upload_id = response.json[:file][:id]

# 2. Check extraction status
user_upload = UserUpload.find(user_upload_id)
if user_upload.extraction_cached?
  puts "Text extracted: #{user_upload.extracted_text}"
  puts "Scanned document: #{user_upload.scanned}"
end

# 3. Trigger AI analysis
post "/file/#{user_upload_id}/analyze"

# 4. Check AI analysis results
if user_upload.ai_processing_cached?
  puts "AI results: #{user_upload.ai_processing_result}"
end
```

## Configuration

### Required Gems
- `pdf-reader` - PDF text extraction
- `docx` - DOCX text extraction
- `aws-sdk-s3` - For AWS Textract OCR (optional)

### Environment Variables
- `AWS_ACCESS_KEY_ID` - For AWS Textract OCR
- `AWS_SECRET_ACCESS_KEY` - For AWS Textract OCR

## Error Handling

- **Extraction failures**: Marked as `extraction_failed` in database
- **AI analysis failures**: Marked as `failed` in database
- **Missing files**: Proper error messages returned
- **Dependencies**: AI analysis requires text extraction to complete first

## Monitoring

The system provides real-time updates via:
- Job status broadcasts
- Database status tracking
- Comprehensive logging
- Error reporting

## Future Enhancements

- AWS Textract integration for OCR
- Support for more document formats
- Batch processing capabilities
- Advanced text preprocessing
- Document classification
