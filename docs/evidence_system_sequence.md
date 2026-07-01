# Evidence-Based Processing System - Sequence Diagram

This document describes the flow of the new evidence-based architecture for processing Purchase and Sale Agreements, including user interaction flows for trigger date confirmation and task completion.

## Main Processing Flow

```mermaid
sequenceDiagram
    participant Client
    participant AiService
    participant EvidenceBasedProcessor
    participant DocumentExtractionService
    participant TextCanonicalizer
    participant DocumentEvidenceIndex
    participant FormDetector
    participant HeaderFactsExtractor
    participant FactExtractor
    participant WashingtonDeadlineCatalog
    participant ContingencyTimelineEngine
    participant DateCalculationService
    participant FactAdjudicator
    participant OutputFormatter

    Client->>AiService: process_document(pdf_file)
    AiService->>EvidenceBasedProcessor: process(pdf_file)
    
    Note over EvidenceBasedProcessor: PHASE 1: Text Extraction & Canonicalization
    
    EvidenceBasedProcessor->>DocumentExtractionService: extract_text(pdf_file)
    DocumentExtractionService-->>EvidenceBasedProcessor: raw_text
    
    EvidenceBasedProcessor->>TextCanonicalizer: canonicalize(raw_text)
    Note over TextCanonicalizer: - Remove PDF artifacts (cid:X)<br/>- Fix mid-word splits<br/>- Remove underscores between chars<br/>- Fix digit spacing (no newlines)<br/>- Un-glue dates from section numbers
    TextCanonicalizer-->>EvidenceBasedProcessor: canonical_text
    
    Note over EvidenceBasedProcessor: PHASE 2: Evidence Indexing
    
    EvidenceBasedProcessor->>DocumentEvidenceIndex: build_index(canonical_text)
    Note over DocumentEvidenceIndex: - Segment document<br/>- Extract date/number tokens<br/>- Build coordinate map<br/>- Create searchable index
    DocumentEvidenceIndex-->>EvidenceBasedProcessor: evidence_index
    
    Note over EvidenceBasedProcessor: PHASE 3: Form Detection
    
    EvidenceBasedProcessor->>FormDetector: detect_forms(canonical_text, evidence_index)
    FormDetector-->>EvidenceBasedProcessor: detected_forms[]
    
    Note over EvidenceBasedProcessor: PHASE 4: Header Facts Extraction (Deterministic)
    
    EvidenceBasedProcessor->>HeaderFactsExtractor: extract_header_facts(canonical_text)
    Note over HeaderFactsExtractor: Extract from Form 21:<br/>- Property address/county/city/state/zip<br/>- Purchase price, earnest money<br/>- Title company, escrow officer<br/>- Closing date<br/>- Broker/agent info
    HeaderFactsExtractor-->>EvidenceBasedProcessor: header_facts[]
    
    Note over EvidenceBasedProcessor: PHASE 5: Clause Extraction (Pass A: Facts)
    
    EvidenceBasedProcessor->>FactExtractor: extract_clauses(canonical_text, evidence_index, detected_forms)
    Note over FactExtractor: For each detected form:<br/>- Use anchor-based extraction<br/>- Extract offset days/trigger events<br/>- Use evidence index as fallback<br/>- Apply defaults from catalog
    FactExtractor->>WashingtonDeadlineCatalog: find_by_key(deadline_key)
    WashingtonDeadlineCatalog-->>FactExtractor: catalog_entry (default_days, offset_rule)
    FactExtractor-->>EvidenceBasedProcessor: extracted_clauses[]
    
    Note over EvidenceBasedProcessor: PHASE 6: Timeline Engine Integration (Hierarchy V2)
    
    EvidenceBasedProcessor->>ContingencyTimelineEngine: applicable_forms(detected_forms)
    ContingencyTimelineEngine-->>EvidenceBasedProcessor: applicable_rules[]
    
    EvidenceBasedProcessor->>ContingencyTimelineEngine: resolve_triggers(anchor_facts, evidence_index)
    Note over ContingencyTimelineEngine: For each rule:<br/>- Check trigger type (computed/evidence/user_action)<br/>- Resolve dependencies (depends_on_wbs)<br/>- Extract trigger dates from evidence<br/>- Set trigger_status (ready/waiting_for_evidence)
    ContingencyTimelineEngine-->>EvidenceBasedProcessor: activation_states[]
    
    EvidenceBasedProcessor->>ContingencyTimelineEngine: compute_deadlines(timezone)
    Note over ContingencyTimelineEngine: For ready triggers:<br/>- Apply offset rules (A/B)<br/>- Compute deadline dates<br/>- Store deadline_computation metadata
    ContingencyTimelineEngine-->>EvidenceBasedProcessor: tasks_with_deadlines[]
    
    EvidenceBasedProcessor->>EvidenceBasedProcessor: merge_hierarchy_v2_tasks(forms)
    Note over EvidenceBasedProcessor: Merge timeline engine tasks with extracted clauses:<br/>- Add rule_id, wbs, hierarchy_level<br/>- Include trigger_evidence metadata<br/>- Set waiting_for_trigger flag if unresolved
    
    Note over EvidenceBasedProcessor: PHASE 7: Deadline Resolution (Pass B: Dates)
    
    EvidenceBasedProcessor->>EvidenceBasedProcessor: resolve_mutual_acceptance(header_facts)
    Note over EvidenceBasedProcessor: Priority:<br/>1. Explicit "Mutual Acceptance Date"<br/>2. Form 21 "Date" field<br/>3. Latest signature date<br/>4. Offer expiration date
    
    loop For each extracted clause
        EvidenceBasedProcessor->>DateCalculationService: compute_deadline(clause, mutual_acceptance)
        Note over DateCalculationService: Apply offset rules:<br/>- Rule A: <=5 days = business days<br/>- Rule A: >5 days = calendar days<br/>- Rule B: calendar days<br/>- Handle holidays/weekends
        DateCalculationService-->>EvidenceBasedProcessor: resolved_deadline
    end
    
    Note over EvidenceBasedProcessor: PHASE 8: Fact Adjudication
    
    EvidenceBasedProcessor->>FactAdjudicator: adjudicate_facts(all_facts)
    Note over FactAdjudicator: Resolve conflicts:<br/>- Filled-in beats default<br/>- Form 21 beats addenda<br/>- Higher confidence wins<br/>- Earlier page wins
    FactAdjudicator-->>EvidenceBasedProcessor: adjudicated_facts[], conflicts[]
    
    Note over EvidenceBasedProcessor: PHASE 9: Promotion & Formatting
    
    EvidenceBasedProcessor->>EvidenceBasedProcessor: promote_facts_to_schema(adjudicated_facts)
    Note over EvidenceBasedProcessor: Map canonical facts to legacy schema:<br/>- closeDate, pendDate<br/>- address, county, cityState<br/>- amount, listingPrice<br/>- earnestMoney, etc.
    
    EvidenceBasedProcessor->>OutputFormatter: format_result(facts, forms, clauses, tasks)
    OutputFormatter-->>EvidenceBasedProcessor: formatted_output
    
    EvidenceBasedProcessor-->>AiService: result (with metadata, tasks, trigger_evidence)
    AiService-->>Client: JSON response
```

## User Interaction Flow (Post-Processing)

```mermaid
sequenceDiagram
    participant User
    participant Frontend
    participant TimelineController
    participant TimelineTasksController
    participant TransactionAnalysis
    participant DateCalculationService
    participant TransactionTask

    Note over User,TransactionTask: User Confirms Trigger Date
    
    User->>Frontend: Click "Confirm Date" on timeline node
    Frontend->>TimelineController: POST /timeline/:deal_id/trigger-date<br/>{rule_id, trigger_date}
    
    TimelineController->>TransactionAnalysis: Load analysis_result
    TransactionAnalysis-->>TimelineController: analysis_result (forms, tasks)
    
    TimelineController->>TimelineController: Store confirmed_trigger_dates[rule_id]
    
    TimelineController->>TimelineController: recompute_timeline_with_trigger()
    Note over TimelineController: For each task with matching rule_id:<br/>- Get offset_days, offset_rule, trigger_event<br/>- Recompute deadline using confirmed trigger
    
    TimelineController->>DateCalculationService: compute_date_from_rule(rule, trigger_date)
    DateCalculationService-->>TimelineController: computed_deadline_date
    
    TimelineController->>TransactionAnalysis: Update task.dueDate.normalized<br/>Set resolutionStatus = "resolved"<br/>Set waiting_for_trigger = false
    
    TimelineController->>TransactionAnalysis: Save updated analysis_result
    TransactionAnalysis-->>TimelineController: success
    
    TimelineController-->>Frontend: {success, timeline: {forms, dateClauses, pendDate, closeDate}}
    Frontend->>User: Show updated timeline with resolved dates
    
    Note over User,TransactionTask: User Marks Task Complete
    
    User->>Frontend: Click "Mark Complete" on task
    Frontend->>TimelineTasksController: POST /tasks/:deal_id/complete<br/>{rule_id}
    
    TimelineTasksController->>TransactionAnalysis: Load analysis_result
    TimelineTasksController->>TransactionAnalysis: Add rule_id to completed_tasks[]
    TimelineTasksController->>TransactionAnalysis: Save updated analysis_result
    
    TimelineTasksController->>TransactionTask: find_or_initialize_by(rule_id)
    TimelineTasksController->>TransactionTask: Set status = COMPLETED<br/>Set completed_at = now
    TransactionTask-->>TimelineTasksController: saved_task
    
    TimelineTasksController-->>Frontend: {success, task: {id, name, status, completed_at}}
    Frontend->>User: Update UI to show task as completed
```

## Key Components

### 1. TextCanonicalizer
- **Purpose**: Clean PDF extraction artifacts
- **Key Operations**:
  - Remove `(cid:X)` tokens
  - Fix mid-word splits ("wi thin" → "within")
  - Remove underscores between characters
  - Fix digit spacing (spaces/tabs only, never newlines)
  - Un-glue dates from section numbers ("12/24/202511." → "12/24/2025 11.")

### 2. DocumentEvidenceIndex
- **Purpose**: Build searchable index of document evidence
- **Key Operations**:
  - Segment document into logical sections
  - Extract date tokens with context
  - Extract number tokens with context
  - Build coordinate map (page, position)
  - Create searchable index by keywords

### 3. FormDetector
- **Purpose**: Identify NWMLS forms in document
- **Key Operations**:
  - Detect form headers (Form 21, 22A, 22K, etc.)
  - Classify pages by form type
  - Extract form version/revision numbers

### 4. HeaderFactsExtractor
- **Purpose**: Extract deterministic header/identity fields
- **Key Operations**:
  - Property address (table row parser)
  - Purchase price (line-above-label strategy)
  - Earnest money amount
  - Title/escrow parties
  - Closing date (standalone date line)
  - Broker/agent info (signature block parser)

### 5. FactExtractor
- **Purpose**: Extract deadline clauses with offsets
- **Key Operations**:
  - Anchor-based extraction for known clauses
  - Span locators for critical fields
  - Evidence index fallback
  - Default value application from catalog

### 6. WashingtonDeadlineCatalog
- **Purpose**: Centralized catalog of WA/NWMLS deadlines
- **Key Data**:
  - `deadline_key`: Stable identifier
  - `default_days`: Default if field blank
  - `offset_rule`: Rule A or B
  - `trigger_event`: mutual_acceptance, closing_date, etc.
  - `anchor_phrases`: Regex patterns for extraction

### 7. DateCalculationService
- **Purpose**: Deterministic date computation
- **Key Operations**:
  - Apply offset rules (A/B)
  - Handle business days vs calendar days
  - Adjust for holidays/weekends
  - Compute from trigger events

### 8. ContingencyTimelineEngine
- **Purpose**: Manage timeline rules with hierarchy and trigger dependencies
- **Key Operations**:
  - Build UI tree (for frontend rendering)
  - Build trigger dependency DAG (for activation logic)
  - Resolve triggers (computed/evidence/user_action)
  - Compute deadlines from trigger dates
  - Track activation states (is_applicable, trigger_status, trigger_date, deadline_date)
- **Trigger Types**:
  - `computed`: Derived from anchor facts (mutual acceptance, closing date)
  - `evidence`: Requires evidence extraction from document
  - `user_action`: Requires user confirmation
- **Activation States**:
  - `unknown`: Not yet evaluated
  - `waiting_for_evidence`: Trigger not found, waiting for evidence or user confirmation
  - `ready`: Trigger resolved, deadline can be computed

### 9. FactAdjudicator
- **Purpose**: Resolve conflicts between duplicate facts
- **Scoring Rules**:
  1. Filled-in value beats default
  2. Specific term beats generic
  3. Form 21 beats addenda
  4. Higher evidence quality
  5. Earlier page number
  6. Higher confidence score

### 10. TimelineController
- **Purpose**: Handle user confirmation of trigger dates
- **Key Operations**:
  - Accept trigger date confirmation from frontend
  - Store confirmed dates in `analysis_result["confirmed_trigger_dates"]`
  - Recompute affected task deadlines using `DateCalculationService`
  - Update task resolution status and normalized dates
- **Endpoint**: `POST /timeline/:deal_id/trigger-date`

### 11. TimelineTasksController
- **Purpose**: Handle task completion tracking
- **Key Operations**:
  - Mark tasks as complete in analysis_result
  - Create/update TransactionTask records
  - Track completion timestamps
- **Endpoint**: `POST /tasks/:deal_id/complete`

## Data Flow Summary

### Initial Processing Flow
1. **PDF → Text**: Extract raw text from PDF
2. **Canonicalize**: Clean artifacts and normalize
3. **Index**: Build searchable evidence index
4. **Detect Forms**: Identify NWMLS forms
5. **Extract Header Facts**: Deterministic extraction of identity fields
6. **Extract Clauses**: Anchor-based + evidence index extraction
7. **Timeline Engine**: Apply hierarchy V2 rules, resolve triggers, compute deadlines
8. **Merge Tasks**: Combine timeline engine tasks with extracted clauses
9. **Resolve Deadlines**: Compute dates from offsets and triggers
10. **Adjudicate**: Resolve conflicts between facts
11. **Promote**: Map to legacy schema fields
12. **Format**: Create final JSON output with tasks, trigger_evidence, and metadata

### User Interaction Flow
1. **View Timeline**: Frontend displays tasks with trigger status (ready/waiting_for_evidence)
2. **Confirm Trigger Date**: User provides date for unresolved trigger
3. **Recompute**: Backend recalculates affected task deadlines
4. **Update Timeline**: Frontend refreshes with resolved dates
5. **Mark Complete**: User marks tasks as completed
6. **Persist**: Backend saves completion status to analysis_result and TransactionTask

## Key Design Principles

1. **Evidence-First**: All extractions cite evidence snippets with page/bbox coordinates
2. **Deterministic Core**: Rules-based extraction, LLM only as fallback
3. **Two-Pass Processing**: Facts (Pass A) → Deadlines (Pass B)
4. **Canonical Facts**: Single source of truth for all extracted data
5. **Audit Trail**: Full traceability of extraction decisions
6. **Confidence Tracking**: Every fact has a confidence score
7. **Conflict Detection**: Explicit handling of duplicate/conflicting facts
8. **Hierarchical Rules**: Two-graph system (UI tree + trigger dependency DAG)
9. **User Collaboration**: Support for user confirmation of unresolved triggers
10. **Incremental Updates**: Timeline can be recomputed when users provide missing trigger dates
11. **Task Tracking**: Integration with TransactionTask model for completion tracking

## API Endpoints

### Timeline Management
- `POST /timeline/:deal_id/trigger-date` - Confirm a trigger date for a rule
  - Request: `{rule_id: string, trigger_date: string (YYYY-MM-DD)}`
  - Response: `{success: boolean, timeline: {forms, dateClauses, pendDate, closeDate}}`

### Task Completion
- `POST /tasks/:deal_id/complete` - Mark a task as complete
  - Request: `{rule_id: string}`
  - Response: `{success: boolean, task: {id, name, status, completed_at}}`

## Data Structures

### Task Structure (in analysis_result)
```json
{
  "rule_id": "21_residential_psa__23_firpta__c50e0434fd",
  "wbs": "21.23",
  "hierarchy_level": 2,
  "ui_level": 1,
  "dueDate": {
    "normalized": "12-15-2024",
    "resolutionStatus": "resolved",
    "triggerEvent": "mutual_acceptance",
    "offsetDays": 3,
    "offsetRule": "A"
  },
  "waiting_for_trigger": false,
  "trigger_evidence": {
    "page": 5,
    "bbox": [100, 200, 300, 250],
    "text": "Notice delivered on 12/10/2024"
  }
}
```

### Activation State (in ContingencyTimelineEngine)
```ruby
{
  is_applicable: true,
  trigger_status: "ready",  # or "waiting_for_evidence" or "unknown"
  trigger_date: Date,
  deadline_date: Date,
  trigger_evidence: {page, bbox, text, normalized_date},
  deadline_computation: {rule: "A", days: 3, trigger_date: Date}
}
```


