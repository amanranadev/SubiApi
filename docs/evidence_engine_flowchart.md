# Evidence Engine Architecture Flowchart

This document provides a visual representation of how the evidence-based processing engine works.

## Main Processing Flow

```mermaid
flowchart TD
    Start([PDF Document Input]) --> Extract[Document Extraction Service<br/>Extract raw text from PDF]
    
    Extract --> Canonicalize[Text Canonicalizer<br/>- Remove PDF artifacts cid:X<br/>- Fix mid-word splits<br/>- Fix digit spacing<br/>- Un-glue dates from section numbers]
    
    Canonicalize --> Index[Document Evidence Index<br/>- Segment document<br/>- Extract date/number tokens<br/>- Build coordinate map<br/>- Create searchable index]
    
    Index --> Detect[Form Detector<br/>- Detect form headers Form 21, 22A, etc.<br/>- Extract form versions<br/>- Classify pages by form type]
    
    Detect --> TriggerExtract[Trigger Facts Extractor<br/>Extract trigger facts deterministically]
    
    TriggerExtract --> HeaderExtract[Header Facts Extractor<br/>Extract from Form 21:<br/>- Property address/county/city<br/>- Purchase price, earnest money<br/>- Title company, escrow officer<br/>- Closing date<br/>- Broker/agent info]
    
    HeaderExtract --> Segment[Document Segmenter<br/>Segment into Main PSA vs Addenda]
    
    Segment --> PassA[Pass A: Fact Extraction<br/>Primary Facts Extractor<br/>- Extract date/offset facts<br/>- Extract day counts<br/>- Extract checkboxes<br/>- Extract referenced addenda]
    
    PassA --> Combine[Combine All Facts<br/>header_facts + date_facts + trigger_facts]
    
    Combine --> AttachEvidence[Attach Evidence Anchors<br/>Link facts to evidence snippets<br/>with page/bbox coordinates]
    
    AttachEvidence --> Adjudicate[Fact Adjudicator<br/>Resolve conflicts:<br/>- Filled-in beats default<br/>- Form 21 beats addenda<br/>- Higher confidence wins<br/>- Earlier page wins]
    
    Adjudicate --> TimelineEngine{Contingency Timeline Engine<br/>Hierarchy V2}
    
    TimelineEngine --> ResolveTriggers[Resolve Triggers<br/>For each rule:<br/>- Check trigger type<br/>computed/evidence/user_action<br/>- Resolve dependencies<br/>- Extract trigger dates<br/>- Set trigger_status]
    
    ResolveTriggers --> ComputeDeadlines[Compute Deadlines<br/>For ready triggers:<br/>- Apply offset rules A/B<br/>- Compute deadline dates<br/>- Store computation metadata]
    
    ComputeDeadlines --> MergeTasks[Merge Timeline Tasks<br/>Combine timeline engine tasks<br/>with extracted clauses]
    
    MergeTasks --> ResolveMA[Mutual Acceptance Resolver<br/>Priority:<br/>1. Explicit Mutual Acceptance Date<br/>2. Form 21 Date field<br/>3. Latest signature date<br/>4. Offer expiration date]
    
    ResolveMA --> PassB[Pass B: Deadline Resolution<br/>Date Calculation Service<br/>- Apply offset rules A/B<br/>- Handle business vs calendar days<br/>- Adjust for holidays/weekends]
    
    PassB --> Promote[Promote Facts to Schema<br/>Map canonical facts to legacy schema:<br/>- closeDate, pendDate<br/>- address, county, cityState<br/>- amount, listingPrice<br/>- earnestMoney, etc.]
    
    Promote --> Format[Output Formatter<br/>Format result with:<br/>- Tasks with deadlines<br/>- Trigger evidence metadata<br/>- Confidence scores<br/>- Audit trails]
    
    Format --> End([Final JSON Output<br/>with tasks, forms, dates, evidence])
    
    style Start fill:#e1f5ff
    style End fill:#d4edda
    style PassA fill:#fff3cd
    style PassB fill:#fff3cd
    style TimelineEngine fill:#f8d7da
    style Adjudicate fill:#d1ecf1
```

## Component Interaction Diagram

```mermaid
graph TB
    subgraph "Input Layer"
        PDF[PDF Document]
        Metadata[Metadata<br/>transaction_category, timezone, etc.]
    end
    
    subgraph "Text Processing Layer"
        Extractor[Document Extraction Service]
        Canonicalizer[Text Canonicalizer]
        EvidenceIndex[Document Evidence Index]
        Segmenter[Document Segmenter]
    end
    
    subgraph "Form Detection Layer"
        FormDetector[Form Detector]
        KnowledgePack[State Knowledge Pack<br/>WA form configurations]
    end
    
    subgraph "Fact Extraction Layer (Pass A)"
        HeaderExtractor[Header Facts Extractor]
        TriggerExtractor[Trigger Facts Extractor]
        PrimaryExtractor[Primary Facts Extractor]
        ClauseClassifier[Clause Classifier<br/>AI-powered classification]
    end
    
    subgraph "Evidence Resolution Layer"
        EvidenceResolver[Evidence Resolver]
        AnchorResolver[Evidence Anchor Resolver]
        FactAdjudicator[Fact Adjudicator]
    end
    
    subgraph "Timeline Engine Layer"
        TimelineEngine[Contingency Timeline Engine]
        TriggerDAG[Trigger Dependency DAG]
        UITree[UI Tree Builder]
        ActivationStates[Activation States Manager]
    end
    
    subgraph "Deadline Resolution Layer (Pass B)"
        MutualAcceptance[Mutual Acceptance Resolver]
        DateCalculator[Date Calculation Service]
        DeadlineEngine[Deadline Engine]
    end
    
    subgraph "Output Layer"
        OutputFormatter[Output Formatter]
        ConfidenceTracker[Confidence Tracker]
    end
    
    PDF --> Extractor
    Metadata --> Extractor
    Extractor --> Canonicalizer
    Canonicalizer --> EvidenceIndex
    EvidenceIndex --> Segmenter
    EvidenceIndex --> FormDetector
    FormDetector --> KnowledgePack
    
    EvidenceIndex --> HeaderExtractor
    EvidenceIndex --> TriggerExtractor
    EvidenceIndex --> PrimaryExtractor
    Segmenter --> HeaderExtractor
    Segmenter --> PrimaryExtractor
    FormDetector --> PrimaryExtractor
    KnowledgePack --> PrimaryExtractor
    
    PrimaryExtractor --> ClauseClassifier
    ClauseClassifier --> EvidenceResolver
    
    HeaderExtractor --> EvidenceResolver
    TriggerExtractor --> EvidenceResolver
    PrimaryExtractor --> EvidenceResolver
    
    EvidenceResolver --> AnchorResolver
    AnchorResolver --> FactAdjudicator
    
    FactAdjudicator --> TimelineEngine
    EvidenceIndex --> TimelineEngine
    KnowledgePack --> TimelineEngine
    
    TimelineEngine --> TriggerDAG
    TimelineEngine --> UITree
    TimelineEngine --> ActivationStates
    
    ActivationStates --> MutualAcceptance
    FactAdjudicator --> MutualAcceptance
    MutualAcceptance --> DateCalculator
    TimelineEngine --> DateCalculator
    DateCalculator --> DeadlineEngine
    
    DeadlineEngine --> OutputFormatter
    FactAdjudicator --> OutputFormatter
    TimelineEngine --> OutputFormatter
    ConfidenceTracker --> OutputFormatter
    
    OutputFormatter --> JSON[JSON Response]
    
    style PDF fill:#e1f5ff
    style JSON fill:#d4edda
    style TimelineEngine fill:#f8d7da
    style FactAdjudicator fill:#d1ecf1
    style DateCalculator fill:#fff3cd
```

## Two-Pass Processing Detail

```mermaid
flowchart LR
    subgraph "Pass A: Fact Extraction"
        A1[Extract Absolute Dates<br/>Closing, Offer Expiration, Signatures]
        A2[Extract Day Counts<br/>X days after mutual acceptance]
        A3[Extract Checkboxes<br/>Possession on Closing vs Other]
        A4[Extract Referenced Addenda<br/>List of forms to parse]
        A5[Extract Version Info<br/>Rev. 8/24 for rule pack matching]
        
        A1 --> Facts[Canonical Facts<br/>with evidence anchors]
        A2 --> Facts
        A3 --> Facts
        A4 --> Facts
        A5 --> Facts
    end
    
    Facts --> PassB
    
    subgraph "Pass B: Deadline Resolution"
        B1[Event Graph<br/>Map anchors:<br/>mutual_acceptance_date<br/>closing_date, etc.]
        B2[Rule Application<br/>Apply offset rules A/B/D<br/>from knowledge pack]
        B3[Default Resolution<br/>Use defaults only when<br/>field is truly blank]
        B4[Deterministic Computation<br/>All date math by engine<br/>not AI]
        
        PassB --> B1
        B1 --> B2
        B2 --> B3
        B3 --> B4
        B4 --> Tasks[Tasks with Deadlines]
    end
    
    style Facts fill:#fff3cd
    style Tasks fill:#d4edda
```

## Timeline Engine Hierarchy Flow

```mermaid
flowchart TD
    Start[Contingency Timeline Engine] --> LoadYAML[Load Hierarchy V2 YAML<br/>contingency_timeline_hierarchy_v2.yml]
    
    LoadYAML --> BuildUITree[Build UI Tree<br/>Group rules by ui_group_id<br/>Organize for frontend rendering]
    
    LoadYAML --> BuildDAG[Build Trigger DAG<br/>Map dependencies between rules<br/>depends_on_wbs relationships]
    
    BuildUITree --> InitializeStates[Initialize Activation States<br/>For each rule:<br/>- is_applicable: false<br/>- trigger_status: unknown<br/>- trigger_date: nil<br/>- deadline_date: nil]
    
    BuildDAG --> InitializeStates
    
    InitializeStates --> CheckApplicable[Check Applicable Forms<br/>Match detected forms<br/>with rule form requirements]
    
    CheckApplicable --> ResolveTriggers[Resolve Triggers<br/>For each rule:<br/>- computed: from anchor facts<br/>- evidence: extract from document<br/>- user_action: wait for confirmation]
    
    ResolveTriggers --> SetStatus{Trigger Status}
    
    SetStatus -->|ready| ComputeDeadline[Compute Deadline<br/>Apply offset rules<br/>Calculate date from trigger]
    SetStatus -->|waiting_for_evidence| WaitEvidence[Mark as waiting<br/>Requires user confirmation<br/>or additional evidence]
    SetStatus -->|unknown| Unknown[Mark as unknown<br/>Not yet evaluated]
    
    ComputeDeadline --> StoreMetadata[Store Computation Metadata<br/>- rule: A/B<br/>- days: offset<br/>- trigger_date: source]
    
    WaitEvidence --> StoreMetadata
    Unknown --> StoreMetadata
    
    StoreMetadata --> MergeTasks[Merge with Extracted Clauses<br/>Combine timeline tasks<br/>with fact extraction results]
    
    MergeTasks --> Output[Output Tasks Array<br/>with hierarchy, triggers,<br/>deadlines, and evidence]
    
    style Start fill:#e1f5ff
    style Output fill:#d4edda
    style ComputeDeadline fill:#d4edda
    style WaitEvidence fill:#fff3cd
    style Unknown fill:#f8d7da
```

## Evidence Flow and Adjudication

```mermaid
flowchart TD
    Facts[Extracted Facts<br/>from multiple sources] --> Group[Group by field_key]
    
    Group --> CheckConflicts{Multiple<br/>Candidates?}
    
    CheckConflicts -->|No| Single[Single Fact<br/>Use as-is]
    CheckConflicts -->|Yes| Score[Score Each Candidate<br/>Apply priority rules]
    
    Score --> Rule1[Rule 1: Filled-in beats default<br/>filled_field > default_value]
    Rule1 --> Rule2[Rule 2: Specific beats generic<br/>explicit_label > inferred]
    Rule2 --> Rule3[Rule 3: Form 21 beats addenda<br/>main_form > addendum]
    Rule3 --> Rule4[Rule 4: Higher evidence quality<br/>better source type]
    Rule4 --> Rule5[Rule 5: Earlier page number<br/>first occurrence wins]
    Rule5 --> Rule6[Rule 6: Higher confidence score<br/>0.0-1.0 range]
    
    Rule6 --> Select[Select Winner]
    Select --> StoreConflict[Store Conflict Info<br/>for audit trail]
    StoreConflict --> Winner[Winning Fact<br/>with conflict metadata]
    
    Single --> AttachEvidence[Attach Evidence Anchor<br/>- page number<br/>- bbox coordinates<br/>- text snippet<br/>- confidence score]
    Winner --> AttachEvidence
    
    AttachEvidence --> Output[Adjudicated Facts<br/>Ready for deadline resolution]
    
    style Facts fill:#e1f5ff
    style Output fill:#d4edda
    style CheckConflicts fill:#fff3cd
    style Score fill:#f8d7da
```

## Key Components Summary

### Core Processing Components

1. **DocumentEvidenceIndex**: Builds searchable index of dates, numbers, and text segments with coordinates
2. **FormDetector**: Identifies NWMLS forms (Form 21, 22A, 35, etc.) before extraction
3. **StateKnowledgePack**: Washington-specific form configurations and default rules
4. **HeaderFactsExtractor**: Deterministic extraction of property, price, and party information
5. **PrimaryFactsExtractor**: Extracts date/offset facts using anchor-based patterns
6. **TriggerFactsExtractor**: Extracts trigger events deterministically
7. **FactAdjudicator**: Resolves conflicts between duplicate facts using priority rules
8. **ContingencyTimelineEngine**: Manages hierarchical timeline rules with trigger dependencies
9. **DateCalculationService**: Deterministic date computation with business/calendar day rules
10. **MutualAcceptanceResolver**: Determines mutual acceptance date using priority rules

### Data Flow Principles

- **Evidence-First**: All extractions cite evidence snippets with page/bbox coordinates
- **Deterministic Core**: Rules-based extraction, LLM only as fallback for classification
- **Two-Pass Processing**: Facts (Pass A) → Deadlines (Pass B)
- **Canonical Facts**: Single source of truth for all extracted data
- **Audit Trail**: Full traceability of extraction decisions
- **Confidence Tracking**: Every fact has a confidence score
- **Conflict Detection**: Explicit handling of duplicate/conflicting facts
- **Hierarchical Rules**: Two-graph system (UI tree + trigger dependency DAG)
- **User Collaboration**: Support for user confirmation of unresolved triggers
