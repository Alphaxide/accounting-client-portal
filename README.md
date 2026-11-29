# accounting-client-portal

This is a [Next.js](https://nextjs.org) project bootstrapped with [v0](https://v0.app).

## Built with v0

This repository is linked to a [v0](https://v0.app) project. You can continue developing by visiting the link below -- start new chats to make changes, and v0 will push commits directly to this repo. Every merge to `main` will automatically deploy.

[Continue working on v0 →](https://v0.app/chat/projects/prj_9Uj4iujGlwQq3qF8lDzxFkJL6EfH)

## Getting Started

First, run the development server:

```bash
npm run dev
# or
yarn dev
# or
pnpm dev
```

Open [http://localhost:3000](http://localhost:3000) with your browser to see the result.

You can start editing the page by modifying `app/page.tsx`. The page auto-updates as you edit the file.

## Run the connected portal

Copy `.env.example` to `.env.local` and fill in the existing project's
Supabase URL and publishable key. The web server calls the Rust API at
`LEDGERLY_API_BASE_URL`. The browser uses the same-origin web server for
authentication and API calls. Authentication tokens are stored in HTTP-only
cookies.

Set `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, and
`SUPABASE_UPLOAD_SECRET_KEY` in the Rust API process environment. Keep the
secret key in backend secret configuration. The API listens on
`127.0.0.1:8080` unless `API_BIND_ADDRESS` is set.

```bash
cargo run --locked --manifest-path apps/api/Cargo.toml
npm run dev
```

The database migration history is in `supabase/migrations`. The recurring
request migration installs a daily pg_cron job. Workspace membership and
assignments determine which portal screens and records an account can access.
The sign-in selector chooses the preferred portal among the account's
authorised workspaces.

### Document uploads and email

Run the scanner as a separate backend process with the same Supabase
environment and a reachable ClamAV daemon. Set `LEDGERLY_CLAMD_ADDRESS` to
the daemon address. Files remain private and downloads require a verified
clean scan.

```bash
cargo run --locked --manifest-path apps/api/Cargo.toml -- --scan-worker
```

Configure the hosted Auth Site URL, delivery settings, and the invitation
and recovery templates in `supabase/templates` for the deployed portal.
The templates link recipients to the portal's code entry form.

The storage settings screen selects provisioned destinations. Google Drive,
Google Cloud Storage, and Microsoft OneDrive use the Rust worker's configured
provider credentials. The other provider cards identify integrations that
require implementation. Private Supabase Storage is the default.

### Verification

```bash
cargo test --locked --manifest-path apps/api/Cargo.toml
npx tsc --noEmit
supabase test db
```

### Staging and production rollout

Use a separate Supabase staging database and configure the matching Auth
invitation and recovery URLs. Give the staging web app the staging API URL.
Run the API and scan worker with the same staging Supabase configuration and
connect the worker to ClamAV. Supply environment values through the deployment
platform's secrets configuration.

1. Preview the pending migrations against the intended staging database. Apply
   the migrations, then deploy the API, scan worker, and web app from the same
   revision.
2. In `/admin`, onboard a test client and open the invitation in a separate
   browser session. Create a blank license-renewal workspace, add a managed
   document type, and send a request. Upload a test file, wait for the scan, then
   link and approve the file from the assigned firm account.
3. Give a partner request permission only and verify that the partner can send
   a request. Verify that a separate approval-only assignment can approve a
   clean file and complete a workspace. Upload a replacement and verify that
   the completed workspace still lists the exact file version it used.
4. Once staging passes, preview the migration against the confirmed production
   database. Apply it before deploying the API and web app, then check admin
   sign-in, document listing, and the scanner queue.

## Learn More

To learn more, take a look at the following resources:

- [Next.js Documentation](https://nextjs.org/docs) - learn about Next.js features and API.
- [Learn Next.js](https://nextjs.org/learn) - an interactive Next.js tutorial.
- [v0 Documentation](https://v0.app/docs) - learn about v0 and how to use it.
