# Backend rebuild for the original Ledgerly UI

The original UI in [app/page.tsx](app/page.tsx) is the reference for this rebuild. Keep its screens, navigation, forms, and layout. Replace the demo data and handlers with authenticated reads and writes. The two sign-in choices, **Accounting team** and **Business client**, describe the portals. The server determines each user's roles and available workspaces from their account.

The first delivery is real sign-in and role-based access through the existing sign-in screen. The first business workflow is an assigned firm partner creating a document request, an authorised client responding with a file, and the partner reviewing the file and completing the request.

## Role accounts

Each person has an individual Supabase Auth account. A workspace membership grants a role in one client or firm organisation. Assignments narrow access to legal entities, sites, or client engagements. Users with multiple memberships can switch among their authorised workspaces using the current workspace control.

| Role | Portal | Access |
| --- | --- | --- |
| Client Owner | Business client | Sees the organisation's documents, requests, and work. Uploads files, responds to requests, and handles client approvals that require a separate reviewer. |
| Client Accountant | Business client | Uploads files, responds to requests, and prepares work within assigned scope. Entity-wide records require an entity-wide assignment. Approval and membership management require the appropriate separate permission. |
| Client Admin / IT | Business client | Manages workspace setup, users, entities, sites, and integration settings. Access to client documents or compliance work requires a separate content role. |
| Firm Partner / Owner | Accounting team | Sees assigned clients under active engagements. Creates document requests, reviews documents, and completes requests within the engagement scope. |
| Firm Admin / IT | Accounting team | Manages firm users, engagement setup, and assignments. Access to client content requires the partner role and a live assignment. |
| Platform Super Admin | Restricted administration | Provisions tenants and platform roles and oversees service health. Client content requires a separate authorised access grant. |

Add a development account for each role, an unassigned firm partner, and a user in a second client organisation. Give each test account a synthetic workspace or assignment matching its role. Store test passwords in local secret configuration.

## Connect the existing screens

| Existing screen or control | Backend work |
| --- | --- |
| Sign in and workspace switcher | Submit the original form to Supabase Auth through server-side session handling. Load active memberships and allowed workspace choices. Clear the session when the user signs out. |
| Firm **Clients** and client details | List the partner's active, assigned engagements. Return the client names, covered entities or sites, and the request and document counts shown by the UI. |
| **Documents**, **My documents**, and upload modal | Read scoped documents and their latest versions. Persist the selected client or entity, category, accounting period, description, and each uploaded file. Return upload, scan, and review state to the existing table and drawer. |
| **Requests**, **Document requests**, and request modal | Store title, client and entity, category, due date, priority, instructions, and the monthly repeat setting. Scope listing and writes to the client or assigned engagement. Persist replies and completion in the existing request workflow. |
| **Tasks & deadlines** and calendar | Read dated tasks and requests. Calculate due-today and overdue from the workspace date. Use the task's own allowed completion action or open the underlying workflow when it has its own approval rules. |
| Firm **Overview**, client **My overview**, and **Reports** | Calculate displayed counts from the same scoped records used by their lists. Use the UI's empty states when there is no data. |
| **Messages**, **Integrations**, and **Admin** | Connect request conversations first. Wire standalone messaging, provider connections, and available administration actions when their corresponding permissions and data are ready. |

## Backend and database

- Use Supabase Auth, PostgreSQL, and private Storage. Reuse the archived Rust API operations and database migrations that already enforce memberships, entity assignments, firm engagements, uploads, scanning, and review. Check each reused operation against the original screen before wiring it up.
- Keep server credentials in the API and keep the authenticated user's identity in the request context. Enforce workspace, role, entity, and engagement scope on the server and at the row or function boundary in PostgreSQL. Apply the same checks to direct API calls and file downloads.
- Retain document IDs and version history. Add the metadata required by the original upload form, including category and description. Keep uploaded files private and issue download access only after the version passes its scan and access checks.
- Extend document requests with the missing title, category, priority, and repeat fields. Keep the existing due date, instructions, request conversation, and completion data. Record monthly recurrence with an idempotent occurrence key so retries cannot create duplicate requests. Enable the repeat action when the recurrence job is verified.
- Keep workflow state separate from deadline labels. For example, a request can be open and overdue at the same time. Record role grants, revocations, request completion, and reviews in the audit trail. Preserve separate approval wherever required.
- Review the linked development database's migration history before applying additive changes. Validate the migration on synthetic fixtures first and retain the archived SQL as a reference.

## Delivery order

1. **Sign-in and role accounts.** Wire the current form and workspace switcher. Provision the separate development accounts and verify the screen and API access for each role.
2. **Documents and requests.** Connect the existing views and forms from creation through upload, scanning, review, and completion. Verify the same request is visible to the permitted firm and client accounts.
3. **Tasks, calendars, and dashboards.** Replace demo figures with stored records after the document and request flows are working. Check that lists, calendars, and counts agree after a status change.
4. **Reports, messages, integrations, and final rollout.** Connect the remaining controls against defined permissions. Add MFA during the final hardening phase.

## Acceptance checks

- The existing sign-in, firm portal, and client portal retain their layout on desktop and narrow screens. Sessions survive reload and sign-out clears access.
- Every test account can open the expected workspace. A user cannot gain a role by changing the portal choice or sending a different workspace ID to the API.
- An accountant outside the assigned entity, an IT-only member, and an unassigned firm partner cannot read restricted document or request data. Suspending the engagement or revoking the membership removes access on the next authorised read.
- A firm partner creates a dated request in the existing modal. The client sees the saved fields, responds, and uploads a synthetic file. The file becomes available to permitted reviewers after scanning. Review and completion persist after reload.
- The request due date appears in the calendar, and list totals and dashboard counts change when the request is completed. Account and workflow changes appear in the audit log.
