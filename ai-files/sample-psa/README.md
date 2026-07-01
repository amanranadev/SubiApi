# Sample PSA Test Bed

This directory contains sample PSA PDFs for testing and improving the evidence engine.

## Usage

To process all PDFs in this directory and generate comparison reports:

```bash
bundle exec rake evidence_engine:process_sample_psas
```

## What It Does

1. **Extracts text** from each PDF using `DocumentExtractionService`
   - Uses standard PDF extraction first
   - Falls back to OCR (AWS Textract) if needed
   - Saves extracted text to `tmp/evidence_engine_comparison/`

2. **Processes with Evidence Engine** using `Ai::EvidenceBasedProcessor`
   - Extracts all facts (dates, parties, money, addresses, etc.)
   - Detects forms (21, 22A, 22D, etc.)
   - Resolves deadlines and dates
   - Attaches evidence anchors
   - Saves full analysis to JSON files

3. **Generates Comparison Reports**
   - Per-document summaries
   - Aggregate metrics across all documents
   - Field extraction statistics
   - Form detection rates
   - Date resolution statistics
   - Evidence coverage analysis

## Output Files

All output files are saved to `tmp/evidence_engine_comparison/`:

- `{pdf_name}_extracted_text.txt` - Raw extracted text from PDF
- `{pdf_name}_analysis.json` - Full analysis result with all extracted data
- `{pdf_name}_summary.json` - Summary with metrics for each document
- `comparison_report.json` - Complete comparison data (JSON)
- `comparison_summary.txt` - Human-readable summary report

## Metrics Tracked

### Primary Facts
- `pendDate` (mutual acceptance date)
- `closeDate` (closing date)
- `address`
- `county`
- `cityState`
- `amount` (purchase price)
- `earnestMoney`
- `titleCo` (title company)

### Forms & Tasks
- Forms detected (21, 22A, 22D, etc.)
- Total tasks extracted
- Tasks with resolved dates
- Tasks with unresolved dates

### Evidence Coverage
- Total facts extracted
- Facts with evidence anchors
- Evidence coverage percentage

### Date Resolution
- Date clauses resolved vs unresolved
- Task dates resolved vs unresolved
- Resolution rates

## Improving the Evidence Engine

Use the comparison reports to:

1. **Identify missing fields** - Check which primary facts are not being extracted
2. **Improve form detection** - See which forms are being missed
3. **Enhance date resolution** - Find unresolved dates and improve extraction logic
4. **Increase evidence coverage** - Ensure more facts have evidence anchors
5. **Compare across documents** - Find patterns in extraction quality

## Example Output

After running the task, you'll see:

```
================================================================================
EVIDENCE ENGINE COMPARISON REPORT
================================================================================
Generated: 2024-01-15 14:30:00

OVERVIEW
--------------------------------------------------------------------------------
Total PDFs processed: 6
Successful: 6
Failed: 0

AGGREGATE METRICS
--------------------------------------------------------------------------------
Average processing duration: 12.5s
Average text length: 45000 characters
Average forms detected: 8.2
Average tasks per document: 45.3
Average evidence coverage: 78.5%

FIELD EXTRACTION STATISTICS
--------------------------------------------------------------------------------
pendDate:
  Extracted: 6/6 (100.0%)
  Missing: 0
...
```

## Notes

- Processing may take several minutes per PDF depending on complexity
- OCR fallback (for scanned PDFs) requires AWS Textract credentials
- Full analysis JSON files can be large (several MB each)
- Use the summary files for quick review, full JSON for detailed analysis
