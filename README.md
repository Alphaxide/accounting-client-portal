# Ledgerly CMS

Implementation follows [CMS_IMPLEMENTATION_WORKFLOW.md](CMS_IMPLEMENTATION_WORKFLOW.md). The existing accounting portal is now the web workspace in `apps/web`.

Demo mode uses simulated sign-in, role switches, uploads, approvals and integrations. Connected mode supports Supabase sign-in, scoped workspaces, private document uploads, ClamAV scanning, and document review by client owners and assigned firm partners. Start the scan worker to process uploads. [Connected setup](docs/SUPABASE_SETUP.md#document-scan-worker)

## Local development

Use Node.js 22 or newer and pnpm 10.11.0 (the version pinned in `package.json`). From the repository root:

```bash
pnpm install --frozen-lockfile
pnpm dev
```

Open `http://localhost:3000`. Shared UI examples are at `/component-catalogue`.

Demo mode needs no credentials. See [Supabase setup](docs/SUPABASE_SETUP.md) to run connected mode against the Rust API. Web environment examples are in `apps/web/.env.example`.

The [shared deployment guide](docs/SHARED_DEPLOYMENT.md) covers running the connected app, API, scan worker, and queue monitor on a Linux host.

```bash
pnpm typecheck
pnpm test
pnpm build
pnpm start
```

Configuration tests can also run without installing dependencies:

```bash
node --test apps/web/tests/*.test.mjs
```

## Structure

- `apps/web`: Next.js interface, shared components and tests.
- `apps/api`: Rust API for authenticated workspace access and document uploads.
- `supabase`: PostgreSQL migrations and database tests.
- `docs/FOUNDATION.md`: component inventory, delivered scope, validation limits and next work.
- `.github/workflows/checks.yml`: type-check, test and build pipeline.

Supabase provides PostgreSQL, Auth and private Storage. The Rust API verifies workspace access and authorises document uploads. See [Supabase setup](docs/SUPABASE_SETUP.md) for connected mode and [foundation delivery notes](docs/FOUNDATION.md) before configuring an existing deployment for the new web root.

The original v0 project remains [available here](https://v0.app/chat/projects/prj_9Uj4iujGlwQq3qF8lDzxFkJL6EfH); edits must now target the workspace layout.
