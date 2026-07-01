# Evidence-Based Processing Feature Flag

## Overview

The evidence-based processing architecture is the **default** AI processing system. It separates deterministic fact extraction from AI-driven classification, providing better accuracy, auditability, and extensibility.

## Default Behavior

**Evidence-based processing is ENABLED by default** for all environments unless explicitly disabled.

## Disabling the Feature

### Option 1: Environment Variable (Global Disable)

Set the environment variable to disable for all users:

```bash
DISABLE_EVIDENCE_BASED_PROCESSING=true
```

This will disable the new architecture for all document analysis requests globally. Use this if you need to roll back to legacy processing.

### Option 2: Per-Request Flag

Pass the flag in the API request metadata to disable for a specific request:

```javascript
// Frontend TypeScript
const metadata = {
  transaction_category: "PSA",
  listing_type: "residential",
  use_evidence_based_processing: false  // Disable new architecture (use legacy)
}

await DocumentAnalysisService.analyzeDocument(fileId, metadata)
```

```ruby
# Backend API
POST /file/:id/analyze
{
  "transaction_category": "PSA",
  "listing_type": "residential",
  "use_evidence_based_processing": false
}
```

### Option 3: Enable for Specific Requests (if globally disabled)

If the environment variable disables it globally, you can still enable it per-request:

```javascript
const metadata = {
  use_evidence_based_processing: true  // Override global disable
}
```

## Architecture Comparison

### Legacy Processing (Legacy)
- Multi-pass AI extraction
- Less deterministic
- Harder to debug
- Less extensible
- **Use only if you need to roll back**

### Evidence-Based Processing (Default)
- Two-pass extraction (facts → deadlines)
- Deterministic fact extraction
- Evidence index with citations
- State-aware knowledge packs
- Better audit trail
- More extensible for new states/forms
- **This is the default and recommended system**

## Migration Status

✅ **Phase 3 Complete**: Evidence-based processing is now the default
- All new requests use evidence-based processing
- Legacy processing available via `DISABLE_EVIDENCE_BASED_PROCESSING=true` or per-request flag
- Next: Phase 4 - Remove legacy processing (future)

## Monitoring

The evidence-based architecture logs:
- `"Using evidence-based processing architecture"` when enabled (default)
- `"Evidence-based processing completed"` on success
- Detailed debug logs for fact extraction and deadline resolution

Check logs for these messages to verify which architecture is being used.

## Rollback

If issues occur with evidence-based processing, you can:

1. **Quick rollback (per-request)**:
   ```javascript
   const metadata = { use_evidence_based_processing: false }
   ```

2. **Global rollback (environment variable)**:
   ```bash
   DISABLE_EVIDENCE_BASED_PROCESSING=true
   ```

3. The system will automatically fall back to legacy processing when disabled.

