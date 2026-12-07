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

Uploaded documents are available to permitted workspace members as soon as the
portal confirms the stored file. Confirmation checks storage metadata.
Downloads use short-lived signed links to private storage.

Configure the hosted Auth Site URL, delivery settings, and the invitation
and recovery templates in `supabase/templates` for the deployed portal.
The templates link recipients to the portal's code entry form.

Private Supabase Storage is the default. External storage settings are
temporarily hidden from the portal.

### Document request notifications

Ledgerly emails clients when their firm creates a document request, asks for
changes to an upload, replies on the request, or marks it complete. Monthly
requests use the same flow. The firm member who created a request receives
emails for client replies and uploads. Open requests still waiting for files
get one reminder the day before the due date, using Nairobi time. The emails
link to the portal and leave request details and attachments there.

Apply the request email migrations to the environment's Supabase database.
Set these variables on the Rust API, using its secret configuration in
production or `apps/api/.env.local` for local development:

```dotenv
RESEND_API_KEY=
RESEND_EMAIL=your-resend-account@example.com
PORTAL_PUBLIC_URL=http://127.0.0.1:3000
```

The default sender is `Ledgerly <onboarding@resend.dev>`. In this mode the
worker only claims jobs addressed to `RESEND_EMAIL`, which must be the email
address on the Resend account. For production, set `RESEND_FROM_EMAIL` to an
address on a verified Resend domain and set `PORTAL_PUBLIC_URL` to the portal
URL recipients can reach.

Load the local environment file into the Rust process when starting it. The
worker uses the existing server-only `SUPABASE_UPLOAD_SECRET_KEY` for queue
access. It retries temporary delivery failures using a stable Resend
idempotency key. The database retains outcomes for 30 days. Supabase Auth
continues to handle invitations and password recovery.

### Verification

```bash
cargo test --locked --manifest-path apps/api/Cargo.toml
npx tsc --noEmit
supabase test db
```

Run the browser regression suite against a production build. The tests start
the app locally and use fixture responses for the portal API and storage.

```bash
pnpm exec playwright install chromium
pnpm build
pnpm test:e2e
```

### Staging and production rollout

Use a separate Supabase staging database and configure the matching Auth
invitation and recovery URLs. Give the staging web app the staging API URL.
Run the API with the staging Supabase configuration. Supply environment values
through the deployment platform's secrets configuration.

1. Preview the pending migrations against the intended staging database. Apply
   the migrations, then deploy the API and web app from the same revision.
2. In `/admin`, onboard a test client and open the invitation in a separate
   browser session. Create a blank license-renewal workspace, add a managed
   document type, and send a request. Upload a test file, then link and approve
   it from the assigned firm account.
3. Give a partner request permission only and verify that the partner can send
   a request. Verify that a separate approval-only assignment can approve a
   clean file and complete a workspace. Upload a replacement and verify that
   the completed workspace still lists the exact file version it used.
4. Once staging passes, preview the migration against the confirmed production
   database. Apply it before deploying the API and web app, then check admin
   sign-in and document listing.

## Learn More

To learn more, take a look at the following resources:

- [Next.js Documentation](https://nextjs.org/docs) - learn about Next.js features and API.
- [Learn Next.js](https://nextjs.org/learn) - an interactive Next.js tutorial.
- [v0 Documentation](https://v0.app/docs) - learn about v0 and how to use it.

### Audit work and shared tax filings

Deploy the delivery migrations before releasing the matching API, web portal,
or connected mobile build. Use synthetic firm and client accounts to review
the complete handoff in staging.

- **Audits** records acceptance, independence, the plan, procedures, trial
  balance import, findings, and separate final sign-off. Upload the source CSV
  before importing it and approve the final report before sign-off.
- **Tax filings** uses one shared filing register per client entity. Existing
  client PAYE periods remain available in their original workflow and appear
  in the firm's register. New PAYE, VAT, withholding, and income-tax periods
  can be opened individually or generated from an approved entity schedule.
  Filing takes place in iTax. Record the acknowledgement and the payment
  receipt as separate steps in Ledgerly.
- **Messages** can link an exact file version or assign an action. **Tasks &
  deadlines** includes those actions, audit work, objective deadlines, and
  tax filings.

### Audit record retention and recovery

At sign-off the reviewer enters the retention date the firm has approved for
that engagement. The portal records a signed snapshot and evidence index in
**Reports → Signed audit archive**. An assigned firm member can retrieve the
snapshot and the original report and evidence versions after engagement close.
Revoking the firm membership or engagement assignment removes that access.
The recorded date provides a review point. File disposal requires a separate
authorized process.

Include both PostgreSQL and private Storage in the environment's backup and
restore plan. Restoring database rows alone does not restore document bytes.
Test recovery on a separate environment and confirm that a signed report and
its historical evidence can be opened and that an unassigned account cannot
retrieve them. Retain the original object keys and validate stored metadata and
version identity as part of the recovery check.
