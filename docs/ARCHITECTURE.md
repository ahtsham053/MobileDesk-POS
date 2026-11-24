# Phase 1 architecture
React + TypeScript strict + Vite, Tailwind, accessible Radix-based controls, React Router, TanStack Query, React Hook Form + Zod. Supabase Auth, PostgreSQL functions, RLS, private schema, Storage, Deno Edge Function.

## Tables
- public.roles: fixed primary key Owner/Cashier/Technician.
- public.permissions: unique permission key.
- public.role_permissions: unique role/permission pair with foreign keys and FK index.
- public.staff: PK/FK to auth.users; unique validated username, role FK, active flag; last-Owner protection serialized by advisory lock.
- public.settings: singleton CHECK, bounded tax rate and inactivity timeout.
- private.audit_events: immutable append-only, actor FK, timestamp.
- private.doc_counters: type/year composite PK, transactionally incremented.
- private.idempotency_keys: UUID PK, user FK, function/request hash/stored result.

No browser writes to these tables. Settings and role grants use permission-checked RPCs; staff writes use the privileged Edge Function. Every exposed table has live authorization in SELECT policies. Private internals are not executable by browser users except the two read-only RLS helpers.

## Posting design for Phase 2
Each posting RPC validates live authorization, claims an idempotency key, locks affected records in consistent order, validates money and stock, writes the complete transaction, audit and response, and commits atomically. Financial posting has not been substituted with UI logic.

## Folder structure
src/components: accessible shared controls
src/lib: Supabase connection, login mapping, errors
src/App.tsx: authentication, shell, Phase 1 screens
supabase/migrations: ordered database schema and policies
supabase/functions: privileged staff administration
supabase/tests: transactional pgTAP tests
scripts: Docker-free database tooling
supabase/seed.sql: local-only fixture credentials
