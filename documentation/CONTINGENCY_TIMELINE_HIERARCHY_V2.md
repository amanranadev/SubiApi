# Contingency Timeline Hierarchy V2 Engine

## Overview

The Contingency Timeline Hierarchy V2 engine implements a two-graph system for managing PSA timeline rules:

1. **UI Tree** - For rendering, collapsing/expanding in the frontend
2. **Trigger Dependency DAG** - For deciding when tasks are activated and created

## Architecture

### Two-Graph System

#### UI Tree
- Uses: `ui_group_id`, `ui_parent_wbs`, `ui_level`, `hierarchy_level`, `wbs`
- Purpose: Organize rules for UI rendering (collapsible groups, hierarchical display)
- Structure: Groups rules by `ui_group_id`, maintains parent-child relationships via `ui_parent_wbs`

#### Trigger Dependency DAG
- Uses: `depends_on_wbs`, `trigger_meta.type`
- Purpose: Determine when a rule is "activated" and when to create tasks
- Rule: **Never use UI parent as automatic trigger dependency unless `depends_on_wbs` explicitly says so**

### Activation State

Each rule tracks:

```ruby
{
  is_applicable: boolean,           # Form exists in deal
  trigger_status: string,             # unknown | waiting_for_evidence | ready
  trigger_date: Date | nil,           # If trigger_status == ready
  deadline_date: Date | nil,          # If trigger_date exists + days rules exist
  trigger_evidence: Hash | nil,       # Evidence location (page/bbox/text) + normalized event date
  deadline_computation: Hash | nil     # Rule, days, business-day handling
}
```

### Trigger Resolution

#### Trigger Types

1. **`computed`** - Trigger is usually ready once anchor facts exist (e.g., mutual acceptance)
2. **`evidence`** - Trigger is `waiting_for_evidence` until evidence is found (or user confirms date)
3. **`user_action`** - Similar to evidence, requires user confirmation or evidence

#### Resolution Algorithm

For each rule in dependency/topological order:

1. **Determine anchor**
   - If `depends_on_wbs` exists:
     - If dependency rule's `trigger_status != ready` → this rule is not activatable yet
     - Skip to next rule

2. **Resolve trigger**
   - `computed` → derive from known facts (mutual acceptance, closing date, etc.)
   - `evidence`/`user_action` → try to find event date in evidence (notice delivered/received/etc.)

3. **If trigger resolved**
   - Compute `deadline_date`
   - Create dated task (if policy allows)

4. **If trigger unresolved**
   - Do NOT create dated task
   - Optionally create "waiting for trigger evidence" task/card

### Task Creation Policy

The engine respects `task_policy.create_task_when`:

#### `"always"`
- Create the task as soon as rule is applicable and you can compute its trigger anchor
- Example: "Deliver Earnest Money" - creates task immediately when mutual acceptance is known

#### `"only_if_evidenced"`
- Do NOT create the dated deadline task until trigger evidence exists
- Optionally create a "waiting for trigger" task/card (undated)
- Example: "Seller cure period after Right to Terminate Notice" - only creates task after evidence of the notice is found

This prevents bogus downstream tasks from being scheduled too early.

### Evidence Storage

For each rule, the engine stores:

- **`trigger_evidence`** - Page/bbox/text + normalized event date if present
- **`deadline_computation`** - Rule, days, business-day handling
- **`deadline_date`** - Computed deadline

This separation allows the frontend to:
- Highlight the trigger evidence in the PDF viewer
- Show the computed due date next to it
- Display evidence locations separately from deadline calculations

## Usage

### Basic Integration

The engine is automatically integrated into `EvidenceBasedProcessor`:

```ruby
processor = EvidenceBasedProcessor.new(use_hierarchy_v2: true)
result = processor.process(text_content, metadata: metadata)
```

### Manual Usage

```ruby
engine = ContingencyTimelineEngine.new

# Mark which forms are applicable
engine.applicable_forms(detected_forms)

# Resolve triggers from anchor facts and evidence
engine.resolve_triggers(anchor_facts, evidence_index: evidence_index)

# Compute deadlines
engine.compute_deadlines(timezone: "America/Los_Angeles")

# Get tasks for a UI group
tasks = engine.get_tasks_for_ui_group("21_residential_psa")

# Get all tasks organized by form
tasks_by_form = engine.get_all_tasks_by_form
```

### Accessing Activation States

```ruby
engine.activation_states.each do |wbs, state|
  if state[:is_applicable]
    puts "Rule #{wbs}: #{state[:trigger_status]}"
    puts "  Trigger: #{state[:trigger_date]}"
    puts "  Deadline: #{state[:deadline_date]}"
    puts "  Evidence: #{state[:trigger_evidence]}"
  end
end
```

## YAML Structure

The `contingency_timeline_hierarchy_v2.yml` file contains rules with:

- **UI fields**: `ui_group_id`, `ui_parent_wbs`, `ui_level`, `hierarchy_level`
- **Dependency fields**: `depends_on_wbs`, `trigger_meta.type`
- **Task policy**: `task_policy.create_task_when`, `task_policy.owner_hint`, `task_policy.priority`
- **Timeline fields**: `default_days`, `fixed_days`, `computation_rule`, `trigger`

## Key Differences from V1

1. **Two-graph separation** - UI structure independent from trigger dependencies
2. **Activation states** - Explicit tracking of trigger resolution status
3. **Evidence-based task creation** - Tasks only created when evidence exists (for `only_if_evidenced` policies)
4. **Separate evidence storage** - Trigger evidence stored separately from deadline computation
5. **Dependency resolution** - Topological ordering ensures dependencies are resolved before dependents

## Frontend Integration

The frontend should:

1. **Render UI tree** using `ui_group_id`, `ui_parent_wbs`, `ui_level` for collapsible groups
2. **Display trigger evidence** by highlighting locations in PDF viewer using `trigger_evidence.page` and `trigger_evidence.bbox`
3. **Show waiting tasks** for rules with `waiting_for_trigger: true` (undated, informational)
4. **Respect task creation policy** - only show dated tasks when `should_create_task?` returns true

## Example: FIRPTA Right to Terminate

```yaml
- form: 21 Residential PSA
  section: ¶23 FIRPTA Right to Terminate
  event: Seller cure period after Right to Terminate Notice
  trigger: After Buyer's Right to Terminate Notice
  depends_on_wbs: '2'  # Depends on FIRPTA delivery rule
  trigger_meta:
    type: evidence
    source_text: After Buyer's Right to Terminate Notice
  task_policy:
    create_task_when: only_if_evidenced
    owner_hint: seller
```

This rule:
- Only activates after rule '2' (FIRPTA delivery) has `trigger_status == ready`
- Waits for evidence of "Buyer's Right to Terminate Notice"
- Only creates a dated task when evidence is found
- Otherwise creates an undated "waiting for trigger" task


