# Evidence-Based AI Processing Architecture

This document describes the new evidence-first architecture for AI processing of real estate documents.

## Architecture Overview

The new system is built on a **two-layer architecture**:

1. **State/Form Knowledge Pack (declarative rules + defaults)** - Washington-specific form configurations
2. **Generic Extraction + Resolution Engine (state-agnostic)** - Works with any knowledge pack

### Core Principles

1. **Ingest → Classify → Route** - Identify forms before extraction, don't assume "Form 21" forever
2. **Extract "facts" first, then derive deadlines** - Two-pass system: facts (explicit > default), then resolution
3. **Use rule engine for relative dates** - Not prompt-only; deterministic computation with audit trail
4. **State knowledge packs** - Washington as first pack, easily replicable for other states
5. **LLM does classification + span finding, not final truth** - Hard rules enforce contract precedence
6. **Confidence + conflicts by design** - Every output includes confidence scores and audit trails

## Two-Pass Processing Pipeline

### Pass A: Fact Extraction (No Business Logic)

Extracts raw facts from the document:

- **Absolute dates**: Closing Date, Offer Expiration Date, signature dates
- **Day counts**: "Delivery Date ___ days after mutual acceptance"
- **Checkboxes**: Possession "on Closing" vs "Other"
- **Referenced addenda**: List of forms to parse
- **Version information**: "Rev. 8/24" for rule pack matching

Each fact stored with:
- `value` - The extracted value
- `raw_text_span` - Context around the extraction
- `page` - Page number if available
- `confidence` - Extraction confidence (0.0-1.0)
- `source` - "filled_field", "body_clause", "signature_block", etc.

### Pass B: Deadline Resolution (Business Logic)

Takes extracted facts + knowledge pack → produces tasks/deadlines:

- **Event graph**: Maps anchors (mutual_acceptance_date, closing_date, etc.)
- **Rule application**: Applies offset rules (A/B/D) from knowledge pack
- **Default resolution**: Uses defaults only when field is truly blank
- **Deterministic computation**: All date math done by engine, not AI

## Core Components

### StateKnowledgePack

Washington-specific form and clause configurations:

- **Form registry**: Form 21, 22A, 35, 22T, etc. with field definitions
- **Clause library**: Each clause has patterns, default_days, offset_rule, trigger_event
- **Version tracking**: "Rev. 8/24" maps to correct rule pack
- **Default resolution**: "X days (Y days if not filled in)" → use X if present, Y if blank

```ruby
pack = StateKnowledgePack.new(state: "WA")
form_config = pack.get_form_config("21")
clause_config = pack.get_clause_config("21", "earnest_money_delivery")
resolved_days = pack.resolve_default(filled_value, default_value, clause_config)
```

### FormDetector

Identifies forms before extraction:

- **Pattern matching**: Detects "Form 21", "22A(Financing)", etc.
- **Version extraction**: Captures "Rev. 8/24" for rule pack selection
- **Addenda parsing**: Extracts form list from "Addenda:" section
- **Confidence scoring**: Higher confidence for explicit form headers

```ruby
detector = FormDetector.new(text_content, evidence_index)
detection = detector.detect_forms
# => { forms: [...], versions: {...}, main_form: {...} }
```

### FactExtractor

Pass A: Extracts facts without business logic:

- **Form-specific extraction**: Uses knowledge pack field definitions
- **Generic extraction**: Signature dates, mutual acceptance labels
- **Context preservation**: Stores raw text spans for audit trail
- **Confidence calculation**: Based on source type (filled_field=0.9, body_clause=0.7)

```ruby
extractor = FactExtractor.new(evidence_index, knowledge_pack)
facts = extractor.extract_facts(text_content, detected_forms: ["21", "22A", "35"])
# => [{ field_key: :earnest_money_delivery, value: 3, source: "filled_field", ... }, ...]
```

### DocumentEvidenceIndex

Builds a deterministic evidence index before any AI processing:

- **Document segmentation**: Splits packet into "Main PSA" vs "Addenda/Form 22A/35/etc"
- **Normalized text + coordinates**: Stores (page, x, y) for each token if available
- **Date tokens & number tokens**: Lists all date-like and number-like strings with context windows
- **Section hints**: Tracks which section each token belongs to

```ruby
evidence_index = DocumentEvidenceIndex.new(text_content).build_index
evidence_index.find_dates_in_context("earnest money")
evidence_index.find_numbers_in_context("loan application")
```

### DocumentSegmenter

Deterministically segments documents using markers:

- **Main PSA**: Form 21, Purchase and Sale Agreement headers
- **Addenda**: Form 22A, 35, 22K, 22VV, etc.
- **Form boundaries**: Authentisign IDs, form headers

```ruby
segmenter = DocumentSegmenter.new(text_content, evidence_index).segment
main_psa_text = segmenter.main_psa_text
form_22a_text = segmenter.form_text("22A")
```

### ClauseClassifier

Classifies clauses into structured semantics (not calendar dates):

- **Regex patterns**: Fast deterministic classification for common clauses
- **AI fallback**: Uses AI only for unusual clauses
- **Structured output**: Returns clause type, trigger, offset, responsible party

```ruby
classifier = ClauseClassifier.new(ai_service)
semantics = classifier.classify_clause("Buyer must apply for loan within 5 business days")
# => { clause_type: "loan_application", trigger: "mutual_acceptance", 
#      offset: { n: 5, unit: "business_days", direction: "after" }, ... }
```

### DeadlineEngine

Internal deadline DSL that all PSAs map into:

- **Anchor events**: mutual_acceptance, closing_date, receipt_of_*, etc.
- **Offsets**: {n, unit, direction}
- **Resolution**: Computes dates deterministically when anchors are known

```ruby
engine = DeadlineEngine.new(timezone: "America/Los_Angeles")
engine.set_anchor("mutual_acceptance", "11-05-2025")
result = engine.compute_deadline({
  trigger: "mutual_acceptance",
  offset: { n: 5, unit: "business_days", direction: "after" }
})
# => { resolved: true, normalized: "11-12-2025", ... }
```

### MutualAcceptanceResolver

Deterministic mutual acceptance derivation:

- **Prefer explicit label**: "Mutual Acceptance Date: ..."
- **Use latest signature in main PSA**: Never let addenda override
- **Confidence scoring**: Returns confidence and reasoning

```ruby
resolver = MutualAcceptanceResolver.new(text_content, evidence_index, segmenter)
result = resolver.resolve_with_confidence
# => { date: "11-05-2025", confidence: 0.9, reason: "Latest signature in main PSA", ... }
```

### FormParserRegistry

Form-specific micro-parsers as plugins:

- **Known forms**: High precision parsers for Form 22A, 35, 22K, etc.
- **Generic fallback**: Still works for unknown forms
- **Progressive enhancement**: Better results for known forms

```ruby
registry = FormParserRegistry.new
parsed = registry.parse_form("22A", form_text, evidence_index, deadline_engine)
```

### ConfidenceTracker

Tracks confidence scores and conflicts:

- **Field-level confidence**: Each field has confidence score and source
- **Conflict detection**: Multiple candidates for same field
- **Audit trail**: Every output points to evidence snippets

```ruby
tracker = ConfidenceTracker.new
tracker.set_confidence("pendDate", "11-05-2025", 0.9, "explicit_label")
tracker.audit_trail("pendDate")
```

## Usage

### Enable Evidence-Based Processing

```ruby
ai_service = Ai::AiService.new
result = ai_service.analyze_text_content(
  text_content,
  metadata: {
    "use_evidence_based_processing" => true,
    "transaction_category" => "PSA"
  }
)
```

### Legacy Processing (Default)

The old system is still available and used by default:

```ruby
result = ai_service.analyze_text_content(text_content, metadata: {})
```

## Migration Path

1. **Phase 1**: New architecture is available but not default
2. **Phase 2**: Test with real documents, compare results
3. **Phase 3**: Make evidence-based processing default
4. **Phase 4**: Remove legacy processing (if desired)

## Benefits

1. **Deterministic**: Evidence extraction happens before AI, reducing variability
2. **Debuggable**: Every output has audit trail pointing to evidence
3. **Robust**: Handles any PSA type through progressive enhancement
4. **Consistent**: All dates computed by same engine, not AI guesses
5. **Confidence-aware**: System knows when it's uncertain
6. **Conflict-aware**: System detects and reports conflicts

## Key Differences from Old System

| Old System | New System |
|------------|------------|
| AI guesses dates directly | AI classifies semantics, code computes dates |
| Timeline defaults mixed with AI | Evidence-first, defaults only when blank |
| No audit trail | Full audit trail for every field |
| Form-agnostic prompts | Form-specific micro-parsers |
| AI decides mutual acceptance | Deterministic rules for mutual acceptance |
| No confidence scores | Confidence scores for all fields |
| Conflicts not tracked | Conflicts detected and reported |

## Future Enhancements

1. **Clause templates**: Replace timeline YAML with clause templates
2. **Anchor resolver**: Handle "receipt of ___" dependencies
3. **More form parsers**: Add parsers for additional NWMLS forms
4. **PDF coordinates**: Use bounding boxes for better field detection
5. **Validation rules**: Sanity checks (inspection can't be after closing)

