# Decisions

## DEC-001 — Migrations are not self-contained

**Date:** 2026-12-11

**Finding:** Migrations 001–011 cannot rebuild the database from empty. They depend on base tables (`public.staff`, `public.clients`, `public.loans`, and others) that were created before the migrations existed and are not in the repo.

**Evidence:** A local rebuild on Postgres 17 with a Supabase shim fails at 001 (`staff`), then at 002 (`clients`/`loans`/`repayments`). Skipping 002 fails at 003, which needs `clients` columns that 002 adds.

**Impact:**
- A new developer cannot set up a working database from the repo.
- CI cannot run migrations from scratch.
- Disaster recovery has no documented path.
- Audit-log before/after values for base tables cannot be verified, because those tables are not defined in version control.

**Proposed fix (in order):**
1. Immediate: export a schema-only dump of the live `public` schema to `docs/live-schema-YYYY-MM-DD.sql`, to unblock local tests.
2. Phase 2: extract `000_baseline.sql` from that dump (`CREATE ... IF NOT EXISTS`, constraints, indexes, RLS), so that 000 → 011 rebuilds from empty. Header records project ref and extraction date.
3. Add a CI job that runs 000 → 011 against an empty database and fails on any error.

**Status:** Blocks local 010/011 tests. Baseline deferred until after 010/011 are applied.

## Storage object audit: deferred (Phase 1.2)

**Decision:** Uploads and deletes in the `collateral-docs` storage bucket are not written to `audit_log` in migration 011. The audit log covers table rows and decision RPCs only.

**Why deferred:** `storage.objects` is managed by Supabase. Row triggers on it need platform-level setup, and the bucket is not yet on the enforced upload path (magic-byte and size checks are Phase 1.4).

**Risk while deferred:** A document can be uploaded or removed without an audit row. Document-level history is partial: `project_documents` rows are audited, but the file bytes are not. An actor who deletes a storage object directly could hide evidence.

**Mitigation until resolved:** Document rows (`project_documents`) are audited via `log_audit_event`. Deleting the evidence reverts the closure checklist item (Phase 2.2), so the gap is visible in the closure record.

**Revisit:** When Phase 1.4 (upload hardening) lands, add an audit row on upload and delete, or a storage trigger if supported.
