# Supabase integration plan

The selected hosted project is [Accounting-Compliance](https://supabase.com/dashboard/project/xmkuvtdwdepppvizottj) in the accounting organisation, region `eu-central-1`. Its project reference is `xmkuvtdwdepppvizottj`. Accounting-Compliance is the development target. UAT and production environment assignments are open. To link another checkout to the selected project, run `supabase link --project-ref xmkuvtdwdepppvizottj` from the repository root.

## Responsibilities

- **Supabase PostgreSQL:** organisations, users/memberships, firm engagements, obligation rules/instances, workflow/evidence metadata and audit records. Version schema changes in migrations, with transaction and isolation tests.
- **Supabase Auth:** user identity, sign-in, recovery, MFA and session lifecycle. The Rust API validates tokens and resolves current membership, portal and engagement scope. A successful sign-in alone grants no tenant access.
- **Supabase Storage:** private evidence buckets. Upload/download authorisation must follow tenant and evidence permissions, with short-lived access and a quarantine/verification process before evidence can satisfy closure requirements.
- **Rust API:** the shared versioned web/mobile interface for compliance data and commands, including maker-checker separation, evidence gating, reconciliation and audit writes.
- **Workers:** the Rust document scan worker claims jobs from PostgreSQL and streams files to a local ClamAV daemon. Worker hosting and the scheduling, reminders and exports workers remain open.

## Access boundary

Browser/mobile clients use Supabase Auth for identity and the Rust API for compliance operations. Tenant context sent by a client is a request, never proof of access. Database row-level security and storage policies must deny unauthorised access through Supabase's exposed APIs as well as the Rust API. Privileged database connections must enforce tenant restrictions explicitly and cannot rely on policies they bypass.

The web server and the Rust API use the publishable key for Supabase Auth and authorised Data API requests. Secret/service-role keys and database credentials remain server-only. Do not use a service-role key in the browser or allow arbitrary tenant IDs to reach privileged queries. Firm access requires active engagements and assignments; platform administration is not blanket evidence access.

## Local database

Run these commands from the repository root with the Supabase CLI and Docker running:

```bash
supabase start
supabase test db
```

The first migration creates organisations and memberships linked to Supabase Auth. Authenticated users can list their own active roles and corresponding workspaces. Workspace creation and membership changes need a trusted provisioning path. The tests cover tenant isolation, revocation, role constraints and read-only access.

The entity-scope migration adds legal entities, sites and client accountant assignments. Client owners and Client Admin / IT users can read entity and site setup metadata within their own organisation. Client accountants only see assigned entities and sites. An entity-wide assignment covers that entity's sites. A site-only assignment includes the parent entity's metadata for workspace navigation. Revoking an assignment or its accountant membership takes effect on the next read. Direct writes require a trusted provisioning path. Platform access and compliance-record permissions are still pending.

The firm engagement migration adds firm-to-client engagements, entity and site scopes, and partner assignments. An assigned Firm Partner / Owner can read the covered client workspace and its entity/site metadata during the approved engagement period. Suspension, expiry and assignment or membership revocation remove that access on the next read. Firm Admin / IT can read their firm's engagement metadata. Engagement approvals and assignments require a trusted provisioning path.

GitHub Actions runs the database suites on a fresh local Supabase stack. See the [Supabase database testing guide](https://supabase.com/docs/guides/local-development/testing/overview) for how the CLI runs pgTAP tests.

## Schema coverage against the MVP

| MVP screen or workflow | Database coverage |
| --- | --- |
| Client and firm portals, workspace switcher, firm client portfolio | Supabase Auth, tenant roles, client entity and site assignments, and active firm engagement scope. Connected workspace pages show the scoped structure. Portfolio health and counts still use demo data. |
| Administration and activity | Isolated Platform Super Admin membership requires an AAL2 session to resolve. Provisioning changes on the tenant, entity, membership and engagement tables record before/after state in the internal append-only audit log. Platform portal, provisioning endpoints, exceptional tenant access, and product authentication audit events are pending. |
| Obligation library and regulatory changes | Connected workspaces can read published rule versions. Active Platform Super Admins can import the PAYE pilot draft, edit and submit their own rules, and review or publish another author's rule. Bulk register import is pending. |
| Documents, uploads, review queue, requests and messages | Connected client workspaces can upload, browse and replace independent documents, see scan status, download clean versions and record a review. Assigned firm partners can browse, download and review versions through an explicitly enabled engagement scope. That scope also lets partners request documents, exchange comments with the client, and complete requests. |
| Tasks, deadlines, checklists and notifications | The client PAYE pilot opens monthly periods under a published rule and supports evidence linking, reconciliation, approval, filing records and audited closure. General scheduling, assignments, payment tracking and reminders are pending. |
| Reports, dashboards and connected apps | Authorised aggregates, audit-pack exports and integration connections and sync still depend on persisted compliance records. |

The catalogue stores due-date, applicability, and evidence configuration with each version so that review and publication freeze the complete rule together. The JSON fields preserve configuration data. The rule engine and approved source register are still needed before generating any statutory deadline, and the migration contains no regulatory seed data.

## Where uploaded documents live

Application uploads belong in the private `compliance-evidence` bucket in Accounting-Compliance. For independent document uploads, PostgreSQL generates a stable document ID and a new version ID for each upload.

```text
compliance-evidence/<organisation-id>/<document-id>/<version-id>
```

The original filename stays in the version metadata, and the legal entity and reporting period stay on the document record. The bucket accepts PDF, Word, Excel, CSV, JPEG and PNG, with a configured upload limit of 50 MiB.

Obligation evidence created through the earlier obligation workflow uses `<organisation-id>/<legal-entity-id>/<obligation-instance-id>/<evidence-version-id>` inside the same bucket.

Direct bucket access is blocked. Rust verifies the caller and uses the database to check the selected client workspace and entity before signing a single upload key. The browser sends the file directly to Storage, and Rust confirms the stored object's size and declared type. The upload receipt queues the version for scanning. Each download request rechecks the caller’s access and the Storage object identity against the clean verdict. Its signed link expires after 60 seconds. [Supabase private buckets](https://supabase.com/docs/guides/storage/buckets/fundamentals)

Keep architecture notes, setup instructions and reviewed register templates in the repository's `docs/` directory. Client files such as payroll records and receipts belong in private Storage. Use synthetic files for development verification.

## PAYE pilot source

The [PAYE review row](paye-pilot-review.csv) captures the monthly computation and return-filing entry and its source evidence from the obligations register. The register lists PAYE payment separately. The draft leaves the statutory due-date rule, applicability, effective date and named assignees for adviser review. Publish the filing rule after these fields and the evidence standard are reviewed. The database verification uses synthetic rules that are rolled back.

### Obligation library and pilot import

The obligation catalogue and edit timestamp migrations are applied in Accounting-Compliance development. In a connected workspace, **Obligation library** shows published rule versions and their source references. An active Platform Super Admin can select **Import PAYE pilot draft** to create an audited draft from the checked-in pilot row. Repeating the import returns the same version. The author enters the adviser-confirmed effective date, risk, due-date and applicability configuration, and evidence requirements before submitting for review.

A second active Platform Super Admin reviews the submitted version. They can publish it or return it to the author with a note. Once published, the version is immutable and visible to workspace members. During this phase, catalogue changes use the active role and existing password sign-in. MFA is scheduled for the final phase.

### File-first PAYE pilot

The PAYE period workflow migration is applied in Accounting-Compliance development. A real period requires a published, adviser-confirmed rule.

Begin in **Documents → Upload document** in a connected client workspace. Choose a legal entity, the reporting dates and a file. Ledgerly returns a document ID after confirming private storage. Find the file in **Uploaded files** by filename, document ID or overlapping reporting period. Refresh the page to get the current scan status. Client owners and entity-wide assigned client accountants can browse and download clean versions. A client owner who did not upload the version can approve it or reject it with a reason. The database records the decision and audit entry together.

Use **Replace file** on the latest uploaded version to submit a correction. The replacement keeps the document ID, legal entity and reporting period. It receives a new private storage key, a fresh scan and its own review. Earlier uploaded versions and their decisions remain visible in the document history. An interrupted transfer leaves the last confirmed version current. Version numbers can skip when an upload is abandoned.

The Rust upload API uses the private registration functions to reserve each version and its storage key. A retry with the same request ID and metadata reuses the registration. If the file reached Storage before an interruption, the retry can confirm it without sending the bytes again. If two replacements target the same version, the first to confirm becomes current and the other must start again from the current version. Confirmation records the replacement in the audit log.

Open **PAYE periods** in the client workspace. Choose the legal entity and reporting month, and confirm the published applicability rule. Ledgerly pins the monthly rule version effective on the first day of that month. A second attempt opens the existing period. For the pilot, the adviser-approved due-date configuration uses integer fields `month_offset` (1–12 months after the reporting month) and `day` (1–28), with an optional `source` field. Other due-date configurations require rule-engine support before opening a period.

The preparer links the latest clean, client-approved file version for each requirement. Its entity and reporting dates must match the period exactly. The preparer records the payroll PAYE and return PAYE totals after resolving any differences, then submits for review. A separate Client Owner approves or returns the period. An approved period lets the preparer record the actual filing date and external reference and link requirements marked with `"phase":"filing"`. A separate Client Owner closes the period after filing, reconciliation, and all required evidence are verified. The retained filing reference records an external filing. The PAYE payment rule is a separate register item.

### Firm document review

Apply `20261128001300_firm_document_review.sql` and its preceding migrations before deploying the firm review routes. Through the trusted provisioning path, set `allows_document_review` on the approved engagement's entity-wide scope and assign an active Firm Partner / Owner to that scope. The partner opens **Review documents** from the engagement in the firm workspace. Engagement suspension or expiry, assignment revocation, or membership revocation removes access on the next request.

Partners can download clean versions and approve or reject versions uploaded by another user. A rejection requires a reason. Each decision is recorded per engagement and file version alongside an audit entry. Client owners continue to record their own review in the client workspace.

### Document requests and comments

Apply `20261128001400_document_requests.sql` before rolling out the request controls. An assigned firm partner opens **Review documents** in the engagement, selects a legal entity, and enters what they need. A client owner or an accountant assigned to the whole entity can find the request in the client's **Documents** page and reply. They submit files through the existing **Upload document** form. The firm partner marks the request complete when it is resolved. Both sides can read the completed thread. Comments are shared within the request's client and engagement scope.

### Dashboard, tasks, and calendar

Apply `20261128002200_workspace_work.sql` before deploying the connected workspace views. Open a client or firm workspace and choose **Dashboard**, **Tasks**, or **Calendar**. The dashboard shows outstanding and completed work. The task list filters by status and type and links back to the connected workflows. The calendar shows dated records by month and opens a daily list when a deadline is selected. Overdue and due-today counts use the Africa/Nairobi date.

Client Owners see their organisation's obligations and requests. Client Accountants see work for legal entities where they hold an entity-wide assignment. Firm partners see document requests for their assigned, active engagements with document review enabled. A partner can set an optional due date when creating a request. Existing requests without dates appear under **No due date**. Work is updated by completing the underlying request or obligation workflow.

## Connected web development

1. Get the publishable key from the Accounting-Compliance project's Connect dialog. Use the same Supabase URL and key for the Rust API and the web server.
2. Export `SUPABASE_URL=https://xmkuvtdwdepppvizottj.supabase.co` and set `SUPABASE_PUBLISHABLE_KEY` to the project's publishable key. Run `cargo run --locked --manifest-path apps/api/Cargo.toml` from the repo root. The default listener is `127.0.0.1:8080`.
3. Copy `apps/web/.env.example` to `apps/web/.env.local` and set `NEXT_PUBLIC_APP_MODE=connected`, the Supabase settings, and `LEDGERLY_API_BASE_URL=http://127.0.0.1:8080/api/v1`. Run `pnpm dev` from the repo root.
4. Sign in using a provisioned Supabase Auth account. Select a client workspace to see its legal entities and sites in your scope, or a firm workspace to see your assigned active engagements and covered client structure.

For the document workflow, set `SUPABASE_UPLOAD_SECRET_KEY` in the Rust API process environment to the project's server-side secret key. Keep that key in server-side secret configuration. The Next.js app and browser use the publishable key. A client owner or an accountant with an active, entity-wide assignment can upload from the client's Documents page.

Set `NEXT_PUBLIC_APP_MODE=connected` and the connected web environment variables before building a connected deployment. A build created in demo mode serves the demo routes.

The web server stores access and refresh tokens in HTTP-only cookies. Workspace requests rotate the refresh token when the access cookie expires. An expired refresh session redirects to sign-in. Rust verifies each access token through Supabase Auth and uses that token for reads under RLS. `GET /api/v1/workspaces` lists direct active client and firm memberships. `GET /api/v1/workspaces/{id}` returns the workspace, roles, entities with sites, and assigned engagements with their own entity and site lists. An unknown workspace or one without a direct active membership returns 404. Selecting a firm workspace grants access only through assignments under that firm. `GET /healthz` returns 204 when the API process is available.

### Access administration and recovery

Apply `20261128001800_access_administration.sql` before deploying the administration page. Provision the initial Platform Super Admin in `public.platform_memberships` using the ID of an existing Supabase Auth account and a trusted database operator. The administrator signs in through the normal sign-in page and opens **Access administration** from the workspace picker. The portal supports workspace setup, invitations, membership grants and revocations, accountant assignments, and firm engagement approval, suspension and termination. The page shows recent audit entries.

The Rust API uses `SUPABASE_UPLOAD_SECRET_KEY` to dispatch invitations after checking the administrator's role. Configure Supabase Auth with the web deployment's Site URL and the invitation and recovery templates in `supabase/templates`. On local Supabase, the templates in `supabase/config.toml` send codes to the local mail inbox. Configure hosted SMTP for invitation and recovery email delivery. Invitees use their code to set a password and can sign in once a workspace role is granted. Existing users start from **Forgot your password?**.

Platform administration uses the active platform role and password sign-in during the pilot. MFA remains in the final phase.

## Document scan worker

Run ClamAV with current signatures, refreshed by `freshclam`. Bind the daemon to loopback on the worker host. Configure its stream and file limits to handle the 50 MiB upload limit and enable alerts for encrypted content and scan limits. For example, include these settings in the daemon configuration. [ClamAV daemon configuration](https://docs.clamav.net/manual/Usage/Configuration.html)

```text
TCPAddr 127.0.0.1
TCPSocket 3310
StreamMaxLength 50M
MaxFileSize 50M
MaxScanSize 200M
AlertExceedsMax yes
AlertEncrypted yes
```

In a separate process on the same host as the daemon, provide the same Supabase variables as the API. Set `LEDGERLY_CLAMD_ADDRESS` if the daemon uses another loopback address, then run the worker.

```bash
cargo run --locked --manifest-path apps/api/Cargo.toml -- --scan-worker
```

`--scan-once` attempts one available job. A confirmed upload stays restricted until the worker reports a complete clean scan. Failed attempts and abandoned jobs become eligible again after five minutes. Detections stay blocked. For continuous scanning, use the shared deployment units and the `--scan-status` monitor. [Shared deployment setup](SHARED_DEPLOYMENT.md)

## Next steps

1. Host the API and scan worker with a managed signature refresh and monitor failed scans and queue age.
2. Confirm and publish the actual PAYE filing rule with adviser input, then run the first real reporting period through the pilot workflow.
3. Verify Google Drive, Google Cloud Storage and OneDrive using isolated development destinations before enabling them for clients. [Document storage setup](DOCUMENT_STORAGE.md)
4. Configure and verify invitation and password recovery mail in the shared environment. Add MFA in the final phase.
5. Define UAT and production project assignments. The implementation workflow tracks the remaining notifications, reporting, integrations, mobile and rollout work.
