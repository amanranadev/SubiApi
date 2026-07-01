# AWS Textract Integration

This document describes the AWS Textract integration for PDF OCR processing in the SubiAPI application.

## Overview

AWS Textract is integrated to provide OCR (Optical Character Recognition) capabilities for processing scanned PDFs and other image-based documents that cannot be processed by standard text extraction methods.

## Features

- **Synchronous Processing**: For smaller documents using `detect_document_text`
- **Asynchronous Processing**: For larger documents using `start_document_text_detection` and `get_document_text_detection`
- **Confidence Scoring**: Provides confidence scores for extracted text
- **Fallback Integration**: Automatically used when standard PDF extraction fails

## Configuration

### Rails Credentials Configuration

Add AWS credentials to your Rails encrypted credentials to enable AWS Textract:

```bash
# For development
rails credentials:edit --environment=development

# For production
rails credentials:edit --environment=production
```

Then add the following to your credentials:

```yaml
aws:
  access_key_id: your_aws_access_key_id
  secret_access_key: your_aws_secret_access_key
  region: us-east-1
```

### Large File Processing

For files larger than 10MB, the system automatically uses page-by-page processing:

- **No size limits**: Each page is processed individually, eliminating file size constraints
- **Automatic detection**: Files >10MB are automatically processed page-by-page
- **Reliable processing**: Uses HexaPDF for robust PDF page extraction
- **No external dependencies**: No ImageMagick or other system tools required

### AWS IAM Permissions

Your AWS user/role needs the following permissions:

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Action": [
                "textract:DetectDocumentText",
                "textract:StartDocumentTextDetection",
                "textract:GetDocumentTextDetection"
            ],
            "Resource": "*"
        }
    ]
}
```

## Usage

### Automatic Integration

The AWS Textract service is automatically used as a fallback when:

1. Standard PDF extraction (pdf-reader gem) fails
2. No text is extracted from a PDF document
3. The document appears to be scanned/image-based

### Manual Usage

You can also use the service directly:

```ruby
# Synchronous processing
textract_service = AwsTextractService.new
result = textract_service.extract_text_from_document(file)

# Asynchronous processing (for larger documents)
job_result = textract_service.extract_text_from_document_async(file, s3_bucket, s3_key)
# Later, check the result
final_result = textract_service.get_document_analysis_result(job_result[:job_id])
```

## Service Architecture

### AwsTextractService

Main service class that handles all AWS Textract operations:

- `extract_text_from_document(file)` - Synchronous text extraction
- `extract_text_from_document_async(file, s3_bucket, s3_key)` - Asynchronous text extraction
- `get_document_analysis_result(job_id)` - Get results from async job
- `self.available?` - Check if AWS credentials are configured

### DocumentExtractionService Integration

The existing `DocumentExtractionService` automatically falls back to AWS Textract when:

- PDF extraction fails
- No text is found in the document
- AWS credentials are available

## Response Format

The service returns a hash with the following structure:

```ruby
{
  text: "Extracted text content",
  confidence: 95.5,  # Average confidence score (0-100)
  method: "aws_textract",  # or "aws_textract_async"
  scanned: true
}
```

## Error Handling

The service handles various error scenarios:

- **Missing AWS Credentials**: Gracefully falls back to standard extraction
- **AWS Service Errors**: Logs errors and raises descriptive exceptions
- **Invalid Documents**: Returns appropriate error messages
- **Network Issues**: Handles timeouts and connection problems

## Testing

Comprehensive test coverage is provided in:

- `spec/services/aws_textract_service_spec.rb` - Unit tests for the service
- `spec/services/document_extraction_service_spec.rb` - Integration tests

## Cost Considerations

AWS Textract pricing (as of 2024):
- **DetectDocumentText**: $1.50 per 1,000 pages
- **StartDocumentTextDetection**: $1.50 per 1,000 pages

Consider implementing document size limits or user quotas to manage costs.

## Best Practices

1. **Use Synchronous for Small Documents**: Documents under 10 pages
2. **Use Asynchronous for Large Documents**: Documents over 10 pages or complex layouts
3. **Implement Caching**: Cache extraction results to avoid reprocessing
4. **Monitor Usage**: Track API calls and costs
5. **Handle Failures Gracefully**: Always have fallback options

## Troubleshooting

### Common Issues

1. **"AWS Textract not available"**: Check environment variables
2. **"Service error"**: Verify AWS credentials and permissions
3. **"Document processing failed"**: Check document format and size
4. **High costs**: Implement document size limits

### Debugging

Enable detailed logging by setting the log level to DEBUG in your Rails configuration.

## Future Enhancements

Potential improvements:

1. **Form Detection**: Use `AnalyzeDocument` for form fields
2. **Table Extraction**: Extract structured table data
3. **Signature Detection**: Identify signatures in documents
4. **Multi-page Optimization**: Batch processing for multiple pages
5. **Cost Optimization**: Implement smart document size detection
