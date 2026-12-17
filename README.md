# Brokerage OS

Backend for a commercial retail brokerage operating system (CRM, property intelligence, listings,
requirements and matching, deals and commissions, enrichment, communications, workflows, AI layer),
built on Supabase (PostgreSQL, Auth, RLS, Storage, Edge Functions).

- Architecture and implementation checklist (single source of truth):
  https://claude.ai/artifact/4sijY9jJ1HxQDGF1g13Lkt
- Supabase project ref: `noulmvjazjvcdtpktlzi` (development, synthetic data only)
- Market: the five New York City boroughs (one `markets` row per borough, neighbourhoods as `submarkets`)

## Layout

| Path | Contents |
|---|---|
| `supabase/migrations/` | Versioned, ordered SQL migrations (applied in filename order) |
| `supabase/rollback/` | Down script per migration |
| `supabase/pending/` | Written but not yet applied (needs the owner to confirm the Supabase prompt) |
| `supabase/tests/` | pgTAP tests (`supabase test db`) |
| `web/` | React web app (sign in, dashboard, pipeline, listings, properties, requirements, contacts, companies), deployed to GitHub Pages |
| `scripts/mcp_test_wrap.py` | Wraps a pgTAP file for one-shot execution through the Supabase MCP `execute_sql` tool |

## Status

| Phase | Scope | Status |
|---|---|---|
| 0 | Foundation: orgs, roles, RLS helpers, audit, shared records, storage | Applied; 46/46 tests pass |
| 1 | CRM, property inventory, listings, link tables, views, search RPCs, NYC demo seed | Applied; 54/54 tests pass (Phase 0 suite still 46/46) |
| 2 | Requirements, deals, terms, LOIs, milestones, commissions, splits, payments, pipeline views | Applied (0016-0018); 50/50 tests pass (Phase 0 46/46, Phase 1 54/54) |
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

## Demo data

`private.seed_demo_data(org_id, owner_user_id, agent_user_id)` fills an empty organization with fictional
NYC retail records (6 properties, 15 spaces, 5 listings, 11 companies, 12 contacts, 8 leads). Names are invented,
emails use `@example.test`, phones use 555-01xx. Only the database owner / service_role can run it, and it refuses
to run in an organization with live outbound mode or existing properties. The Phase 1 tests call it inside a rollback.

`private.seed_demo_pipeline(org_id, owner_user_id, agent_user_id)` runs after it and adds 4 tenant requirements,
6 deals across the pipeline, terms and an LOI, milestones, expenses, and 2 commissions (one split 60/40, one half paid).

A persistent demo org, "Demo Brokerage (synthetic)", holds both seeds so the data can be browsed in the Supabase
Table Editor. Its users `demo.owner@example.test` and `demo.agent@example.test` can sign in to the web app ("Try the demo" uses the owner); the shared demo password is in `web/src/config.ts`. Tests therefore
scope every lookup to their own test org and never assume an empty database.

## Rolling back

Run the `supabase/rollback/NNNN_down.sql` files in reverse order, newest first. The down scripts drop tables and
are only safe while the database holds synthetic data.
The 0006-0018 down scripts have not been dry-run against the project yet (destructive SQL needs the owner's confirmation).
