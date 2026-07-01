# Washington State Knowledge Pack

This document describes the Washington-specific knowledge pack for NWMLS forms.

## Form Registry

### Form 21 - Residential Purchase and Sale Agreement

**Key Fields:**
- `offer_expiration_date`: Often blank, extracted if present
- `earnest_money_delivery`: "Delivery Date ___ days after mutual acceptance" (default: 2 days)
- `closing_date`: Required field, extracted as absolute date
- `possession_date`: "on Closing" or "Other: [date]"
- `information_verification`: "Expires ___ days after mutual acceptance" (default: 10 days)
- `addenda_list`: Extracts referenced forms (22A, 35, 22T, etc.)

**Clauses:**
- `earnest_money_delivery`: 2 days after mutual acceptance (Rule A)
- `information_verification`: 10 days after mutual acceptance (Rule A)

### Form 22A - Financing Contingency

**Key Fields:**
- `loan_application`: "apply for loan within ___ days" (default: 5 days)
- `seller_notice_to_perform`: "Seller may give Notice to Perform ___ days after" (default: 21 days)

**Clauses:**
- `loan_application`: 5 days after mutual acceptance (Rule A)
- `seller_notice_to_perform`: 21 days after mutual acceptance (Rule A)

### Form 35 - Inspection Addendum

**Key Fields:**
- `initial_inspection_period`: "within ___ days (10 days if not filled in)" (default: 10 days)
- `additional_inspections`: "___ days after giving notice" (default: 5 days)
- `seller_response`: "Seller shall have ___ days (3 days if not filled in)" (default: 3 days)
- `repairs_complete`: "no fewer than ___ days prior to Closing Date" (default: 3 days, Rule D)

**Clauses:**
- `initial_inspection`: 10 days after mutual acceptance (Rule A)
- `additional_inspections`: 5 days after buyer notice (Rule B)
- `seller_response`: 3 days after buyer request (Rule B)
- `repairs_complete`: 3 days before closing (Rule D)

## Default Resolution Rules

### Hard Rule: Contract Text Takes Precedence

```
"X days (Y days if not filled in)" → use X if present, Y if blank
```

### Examples from test 3.pdf:

1. **Earnest Money**: "Delivery Date 3 days after mutual acceptance"
   - Extracted: 3 days (filled value)
   - Default: 2 days (not used)

2. **Information Verification**: "Expires 5 days after mutual acceptance"
   - Extracted: 5 days (filled value)
   - Default: 10 days (not used)

3. **Initial Inspection**: "within 4 days (10 days if not filled in)"
   - Extracted: 4 days (filled value)
   - Default: 10 days (not used)

## Version Tracking

Forms include version information:
- Form 21: "Rev. 8/24"
- Form 35: "Rev. 7/23"

Version is extracted and stored for future rule pack versioning.

## Adding New Forms

To add a new NWMLS form:

1. **Register form** in `StateKnowledgePack#load_*_config`:
```ruby
register_form("22X", {
  name: "Form 22X",
  full_name: "New Form Name",
  fields: { ... }
})
```

2. **Register clauses**:
```ruby
register_clause("22X", "clause_id", {
  field_label: "Clause Label",
  patterns: [/pattern1/i, /pattern2/i],
  deadline_type: "relative",
  default_days: 5,
  offset_rule: "A",
  trigger_event: "mutual_acceptance",
  responsible: "buyer"
})
```

3. **Add form patterns** to `FormDetector::FORM_PATTERNS`:
```ruby
"22X" => [
  /Form\s+22X\b/i,
  /22X\s*\(Description\)/i
]
```

## Testing Checklist

For Form 21 in WA, ensure reliable capture of:

- [x] Offer Expiration Date (often blank)
- [x] Earnest money delivery "___ days after mutual acceptance"
- [x] Closing Date
- [x] Possession "on Closing / Other"
- [x] Information Verification Period "Expires ___ days after mutual acceptance / waived"
- [x] Addenda list (to trigger parsing of 22A, 35, 22T, etc.)

