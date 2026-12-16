# Brokerage OS

Backend for a commercial retail brokerage operating system (CRM, property intelligence, listings,
requirements and matching, deals and commissions, enrichment, communications, workflows, AI layer),
built on Supabase (PostgreSQL, Auth, RLS, Storage, Edge Functions).

- Architecture and implementation checklist (single source of truth):
  https://claude.ai/artifact/4sijY9jJ1HxQDGF1g13Lkt
- Supabase project ref: `noulmvjazjvcdtpktlzi` (development, synthetic data only)

## Layout

| Path | Contents |
|---|---|
| `supabase/migrations/` | Versioned, ordered SQL migrations (applied in filename order) |
| `supabase/rollback/` | Down script per migration |
| `supabase/tests/` | pgTAP tests (`supabase test db`) |
| `scripts/mcp_test_wrap.py` | Wraps a pgTAP file for one-shot execution through the Supabase MCP `execute_sql` tool |

## Status

| Phase | Scope | Status |
|---|---|---|
| 0 | Foundation: orgs, roles, RLS helpers, audit, shared records, storage | Applied; 46/46 tests pass |
| 1 | CRM, property inventory, listings | Not started |
| 2 | Requirements, deals, commissions, dashboards | Not started |
| 3 | Enrichment, provenance, market intelligence | Not started |
| 4 | Matching engine | Not started |
| 5 | Communications and campaigns (sandbox) | Not started |
| 6 | Workflow engine | Not started |
| 7 | AI and API capability registry | Not started |

## Rules

- No paid integrations, live outreach or external communications without the owner's approval.
- `org_settings.outbound_mode` defaults to `disabled`; only an owner can set `live`.
- Development uses synthetic data only. Never delete or overwrite production data.
- Every table: `org_id`, RLS enabled, explicit grants (this project does not auto-grant to `authenticated`).
