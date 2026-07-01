# Evidence-Based PSA Parsing Validation Test

## Overview

This test suite validates that the AI evidence engine correctly parses all appropriate data points from PSA (Purchase and Sale Agreement) documents. It tests both `test 3.txt` and `test 4.txt` files to ensure comprehensive coverage.

## Test Files

- **Test 3**: Standard residential PSA with forms 21, 22A, 22D, 22J, 22K, 22T, 22VV, 35
- **Test 4**: PSA with additional forms including 22R (Well), 22S (Septic), 34 (Amendment), 36 (Counteroffer)

## What Gets Validated

### Primary Facts
- `pendDate` (mutual acceptance date) - **CRITICAL**
- `closeDate` (closing date)
- `address` (property address) - **CRITICAL**
- `cityState` (city and state)
- `county` (county name)
- `parcelNumber` (tax parcel number)
- `amount` (purchase price)
- `earnestMoney` (earnest money amount)
- `titleCo` (title insurance company)
- `buyers` (buyer names and contact info)
- `sellers` (seller names and contact info)

### Forms Detection
- Validates that all expected forms are detected
- Checks for unexpected forms
- Reports form detection coverage percentage
- Lists tasks per form

### Date Clauses
- Validates that date clauses are extracted
- Checks resolution status (resolved vs unresolved)
- Reports normalized dates where available
- Shows conditional dates with trigger events

### Evidence Anchors
- Validates that facts have evidence anchors attached
- Checks evidence coverage percentage
- Ensures forms have evidence for tasks

## Running the Tests

### Using VCR (Cached Responses - Recommended)
```bash
bundle exec rspec spec/services/ai/evidence_parsing_validation_spec.rb
```

This uses cached API responses from VCR cassettes, so it's fast and doesn't incur API costs.

### Using Real API Calls
```bash
USE_REAL_AI=true bundle exec rspec spec/services/ai/evidence_parsing_validation_spec.rb
```

⚠️ **WARNING**: This will make real API calls to OpenAI and incur costs. Use only when you need to test with the latest AI model or update VCR cassettes.

## Test Output

The test provides detailed output including:

- ✓ Success indicators for correctly extracted fields
- ⚠️ Warnings for non-critical mismatches or missing optional fields
- ❌ Errors for critical missing fields (pendDate, address, parties)
- 📊 Summary statistics (coverage percentages, counts)

## Expected Results

### Test 3 Expected Data
- pendDate: `11-05-2025`
- closeDate: `12-24-2025`
- address: `123 Downtown St`
- cityState: `YourCity, WA`
- county: `Chelan`
- parcelNumber: `0000000000111112`
- earnestMoney: `9000.0`
- Forms: 21, 22A, 22D, 22J, 22K, 22T, 22VV, 35

### Test 4 Expected Data
- pendDate: `12-18-2025`
- closeDate: `01-16-2026`
- address: `11397 Dodson Road NW`
- cityState: `Ephrata, WA`
- county: `Grant`
- parcelNumber: `131701000`
- amount: `315000.0`
- earnestMoney: `2000.0`
- Forms: 21, 22A, 22D, 22K, 22R, 22S, 22T, 35, 34, 36

## Test Philosophy

The test is designed to be **flexible** and **iterative**:

1. **Critical Fields**: pendDate and address are required - test will fail if missing
2. **Important Fields**: Other fields generate warnings but don't fail the test
3. **Form Detection**: Reports coverage but allows for some missing forms (warns if >30% missing)
4. **Evidence Anchors**: Validates presence but warns if <50% coverage

This approach allows the test to:
- Catch critical parsing failures
- Identify areas for improvement
- Track progress over time
- Not be overly brittle during development

## Output Files

Test results are saved to:
- `tmp/test_3_analysis.json` - Full analysis result for test 3
- `tmp/test_4_analysis.json` - Full analysis result for test 4

These files can be used for:
- Debugging parsing issues
- Comparing results over time
- Understanding what the AI extracted
- Manual validation

## Iterating on Tests

When the test reveals issues:

1. **Check the analysis JSON files** to see what was actually extracted
2. **Review warnings** to identify non-critical issues
3. **Fix critical errors** first (missing pendDate, address, etc.)
4. **Update expected values** if the document interpretation changes
5. **Adjust tolerance** for fields that may vary (amounts, dates, etc.)

## Integration with Other Tests

This test complements:
- `date_extraction_diagnostic_spec.rb` - Focuses on date extraction accuracy
- `analysis_validation_spec.rb` - Validates JSON structure and schema

Together, these tests ensure:
- ✅ Data is extracted correctly
- ✅ Dates are computed accurately
- ✅ JSON structure is valid
- ✅ Evidence anchors are present


