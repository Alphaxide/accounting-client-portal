# Compliance Management System Implementation Workflow

## 1. Purpose

This document defines how the existing Ledgerly accounting client portal demo will become a production Compliance Management System (CMS) for web and mobile.

The current demo is the foundation for:

- visual theme, typography, colours, spacing, cards, tables, drawers and modals;
- firm, client and administrator navigation patterns;
- document review and client-request experiences;
- dashboard, task, notification and integration concepts;
- responsive behaviour and the overall tone of the product.

The implementation will preserve these patterns while replacing hard-coded demo data and simulated actions with authenticated, persistent and auditable services.

## 2. Product principles

1. **Preserve the familiar interface.** Improve the demo incrementally instead of redesigning it from scratch.
2. **API-first delivery.** The web app and mobile app use the same versioned backend API.
3. **Compliance by design.** Every important action is permission-checked, time-stamped and auditable.
4. **Evidence before closure.** An obligation cannot be closed until its required evidence is uploaded and verified.
5. **Configuration over hard-coding.** Frequencies, due-date rules, applicability, reminders and workflows are stored as versioned configuration.
6. **Multi-entity from the start.** Data must support organisations, legal entities, branches and sites without later redesign.
7. **Safe phased rollout.** Tax and payroll obligations are delivered first, followed by the remaining compliance areas.
8. **Three explicit access experiences.** Client organisations, accounting firms and the platform operator have separate portals, permissions and data boundaries.

## 3. Access model and portals

The platform has three access experiences. They use the same Rust API and PostgreSQL database, but every request is restricted by portal context, organisation membership, role and assigned scope.

### 3.1 Client organisation portal

This is the client-side workspace for one legal organisation and its related entities/sites.

| Role | Main responsibilities | Important restrictions |
|---|---|---|
| Client Owner | Executive oversight, risk dashboard, final approvals, escalations, audit packs and user/access oversight | Cannot approve work they personally prepared when maker-checker separation applies |
| Client Accountant | Prepare compliance work, perform reconciliations, upload evidence, submit filings/payments and respond to accounting-firm review | Only assigned entities, sites and obligations; cannot grant platform access |
| Client Admin / IT | Initial setup, identity/SSO, users, roles, entities, sites, integrations, notification settings and technical support | No automatic right to view sensitive payroll, ownership or tax evidence; content access requires a separate compliance role |

A person may hold more than one role, but sensitive permissions are additive only when explicitly granted. Separation-of-duties rules still apply even when a user has several roles.

### 3.2 Accounting firm portal

This workspace is for the external accounting/compliance firm serving one or more client organisations.

The accounting-firm portal has only two roles:

- **Firm Partner / Owner:** client portfolio oversight, compliance preparation, document requests, reconciliations, evidence review, communication, risk, escalations and all firm-side approvals.
- **Firm Admin / IT:** firm setup, users, client engagements, assignments, SSO and approved integrations. This role does not automatically receive access to sensitive client evidence or compliance work; that requires the Partner / Owner role and an active engagement.

Additional firm titles such as manager, reviewer, accountant or preparer are not separate system roles. If the firm later needs more staff roles, they must be introduced through a formally approved permission-model change rather than informal access grants.

The firm can access a client only through an active, approved engagement. Each engagement records the client, firm, service scope, permitted entities/sites, compliance areas, start/end dates and granted roles. Ending or suspending the engagement immediately removes firm access without deleting the client's records.

### 3.3 Overall platform administration portal

This portal operates the SaaS platform across tenants. It is separate from client and accounting-firm workspaces.

The platform administration portal has one role only:

- **Platform Super Admin:** tenant lifecycle, platform configuration, service health, queues, storage, incidents, access reviews, security events and tightly controlled break-glass administration.

There are no separate Platform Operations, Support or Security/Auditor roles in the initial permission model.

The Platform Super Admin does **not** receive routine access to client evidence, payroll, tax records or beneficial-ownership data. Any exceptional access must be time-limited, reason-based, visible to the tenant, read-only where possible and fully audited. Impersonation must never be silent.

### 3.4 Portal and tenant resolution

After authentication, the user selects an authorised portal and workspace. The API issues or validates a context containing:

- `portal_type`: `client`, `firm` or `platform`;
- `actor_user_id` and active membership;
- client organisation or accounting-firm identifier;
- permitted legal entities, sites and compliance areas;
- effective roles and permissions;
- engagement identifier when a firm is acting for a client;
- exceptional-access grant when the Platform Super Admin has approved tenant access.

Every query and command is scoped again on the Rust backend. The web or Flutter application must never be trusted to enforce tenant isolation by itself.

## 4. Recommended target architecture

```text
Web app (Next.js)                       Mobile app (Flutter)
         |                                      |
         +------------- HTTPS / JSON API -------+
                                |
                         Backend API (Rust)
                                |
       +------------------------+-------------------------+
       |                        |                         |
 PostgreSQL database      Object/file storage      Job queue + workers
 (business records)       (compliance evidence)    (rules, reminders,
                                                    exports and sync)
       |                        |                         |
       +------------------------+-------------------------+
                                |
           Email, SMS, accounting, payroll and storage integrations
```

### Proposed technology choices

| Layer | Recommended technology | Reason |
|---|---|---|
| Web | Existing Next.js 16, React 19, TypeScript and Tailwind CSS | Keeps the current demo and avoids a rewrite |
| Mobile | Flutter with Dart | One production codebase for Android and iOS with a consistent, responsive interface |
| Backend | Rust with Axum, Tokio and a versioned REST API | Strong type safety, predictable performance, concurrency and reliable background processing |
| Database | Supabase PostgreSQL with SQLx | Relational integrity, compile-time checked queries, migrations and transactions |
| Authentication | Supabase Auth with MFA | Secure sessions, password recovery and future enterprise SSO |
| File storage | Supabase Storage with private buckets | Encrypted evidence, signed downloads and file versioning |
| Background work | Redis with Rust workers (for example, Apalis) | Recurring obligations, reminders, escalations, exports and integration sync |
| Notifications | Provider adapters for email, SMS and in-app notifications | Delivery can change without changing compliance workflows |
| Observability | Structured logs, error tracking, metrics and audit-event monitoring | Operational visibility and incident response |

Supabase is the selected provider for PostgreSQL, authentication and private evidence storage (confirmed 2026-11-27). The Rust API remains responsible for tenant-scoped compliance commands, workflow guards and audit transactions. Region, environments, notification providers and queue hosting remain to be selected. Keep provider-specific code behind adapters. See `docs/SUPABASE_SETUP.md` for the integration boundary and setup backlog.

## 5. Repository structure

Move toward a monorepo while keeping the current web app operational during the transition:

```text
accounting-client-portal/
├── apps/
│   ├── web/                 # Existing Next.js interface
│   ├── api/                 # Rust API and worker binaries
│   └── mobile/              # Flutter application
├── packages/
│   ├── ui/                  # Shared design tokens and reusable web patterns
│   ├── api-contract/        # OpenAPI specification and generated clients
│   ├── web-client/          # Generated TypeScript API client
│   ├── config/              # ESLint, TypeScript and test configuration
│   └── design-tokens/       # Theme values exported for Flutter
├── crates/
│   ├── domain/              # Pure compliance rules and domain types
│   ├── application/         # Use cases and transaction boundaries
│   ├── infrastructure/      # PostgreSQL, storage, queue and providers
│   └── api-server/          # Axum transport and OpenAPI generation
├── database/
│   ├── migrations/
│   ├── seed/
│   └── imports/
├── infrastructure/          # Deployment and environment definitions
└── docs/                    # Architecture, API and operating guides
```

The initial restructuring must be mechanical and must not change the appearance or behaviour of the existing demo.

## 6. Core domain model

The database should be designed before feature screens are connected. All business tables should use UUID primary keys, created/updated timestamps and organisation scoping.

### Tenancy and access

- `organisations`: customer account or accounting firm.
- `legal_entities`: registered companies belonging to an organisation.
- `sites`: branches, premises or operational locations.
- `users`: authenticated people.
- `memberships`: user access to an organisation and assigned roles.
- `roles`, `permissions`, `role_permissions`: role-based access control.
- `delegations`: temporary backup ownership and approval delegation.
- `accounting_firms` and `firm_memberships`: accounting-firm tenants and their users.
- `client_engagements`: approved firm-to-client relationship, service scope and validity dates.
- `engagement_assignments`: firm users assigned to client entities, sites and compliance areas.
- `platform_memberships`: isolated membership restricted to the Platform Super Admin role.
- `exceptional_access_grants`: time-limited and audited exceptional tenant access used only by the Platform Super Admin.

### Compliance configuration

- `compliance_areas`: tax, payroll, company secretarial, data protection, OSH and other areas.
- `obligations`: master obligation definitions and human-readable identifiers.
- `obligation_versions`: effective-dated rules and regulatory change history.
- `evidence_requirements`: mandatory evidence types and validation rules.
- `due_date_rules`: recurrence, statutory date calculation and holiday handling.
- `applicability_rules`: conditions based on entity, site, registration and thresholds.
- `workflow_definitions`: allowed states, transitions and required roles.
- `reminder_policies`: reminder and escalation offsets.

### Operational records

- `obligation_instances`: generated work for an entity, site and period.
- `assignments`: owner, backup, reviewer and approver.
- `workflow_transitions`: complete history of status changes.
- `evidence`: file metadata, version, checksum, uploader and verification state.
- `reconciliations`: PAYE, VAT, WHT and WHVAT difference checks.
- `tasks`: supporting actions linked to an obligation instance.
- `comments`: user conversations with internal/client visibility.
- `notifications` and `notification_deliveries`: in-app and external delivery history.
- `audit_logs`: immutable before/after records for sensitive changes.
- `rule_changes`: approved regulatory changes and their effective dates.
- `integration_connections` and `sync_events`: external system state and history.

### Key constraints

- A preparer cannot approve their own obligation instance.
- Closure is rejected when mandatory verified evidence is missing.
- Waiver or non-applicability requires a reason and approval.
- Published obligation versions are immutable; changes create a new version.
- Evidence files are private and only accessed using short-lived signed URLs.
- All organisation-owned records include an `organisation_id` boundary.
- Firm access requires both a valid firm membership and an active, in-scope client engagement.
- The Platform Super Admin does not bypass tenant controls; exceptional tenant access requires a valid exceptional-access grant.
- Critical state changes are transactional and also write an audit event.

## 7. Main production workflow

```text
Define obligation
      ↓
Approve and publish rule version
      ↓
Evaluate entity/site applicability
      ↓
Generate obligation instance and due date
      ↓
Assign owner, reviewer and approver
      ↓
Send scheduled reminders
      ↓
Prepare work → attach evidence → submit
      ↓
Reviewer verifies evidence / requests correction
      ↓
Approver approves → filing/payment recorded
      ↓
System checks mandatory evidence and reconciliation
      ↓
Close instance and retain complete audit history
      ↓
Dashboard, report and audit-pack output
```

Default instance states:

```text
Not started → In progress → Submitted → Evidence verified → Approved
→ Filed/Paid (when applicable) → Closed
```

Exception states include `Overdue`, `Changes requested`, `Waived` and `Not applicable`. Permissions and transition guards must be enforced by the backend, not only by buttons in the UI.

## 8. Delivery workflow by phase

### Phase 0 — Mobilisation and decisions (Week 1)

**Activities**

- Confirm product owner, compliance owners and technical owner.
- Approve the initial scope: PAYE, VAT, WHT/WHVAT and payroll deductions.
- Confirm the Supabase project region and environment layout, API/worker hosting and notification channels. Authentication and storage will use Supabase.
- Review the supplied obligations register with tax/legal advisers.
- Define environments: local, development, test/UAT and production.
- Record architecture decisions and establish the delivery backlog.

**Exit criteria**

- Named owners and approved pilot scope.
- Agreed stack and deployment model.
- Source obligations ready for data preparation.

### Phase 1 — Foundation and design system (Weeks 2–3)

**Frontend**

- Inventory every component and workflow in the current demo.
- Extract colours, typography, spacing, badges, buttons, tables, modals and drawers into reusable components.
- Add Storybook or an equivalent component catalogue.
- Add loading, empty, error, offline and permission-denied states.
- Keep the existing responsive desktop and mobile web experience.

**Platform**

- Create the monorepo layout and an OpenAPI contract that generates TypeScript and Dart clients.
- Set up linting, formatting, unit tests and continuous integration.
- Remove `ignoreBuildErrors` so type errors fail builds.
- Configure environment validation and secret management.
- Establish database migrations and local development services.

**Exit criteria**

- Existing demo still renders with no visual regression.
- Automated checks run for every change.
- Reusable design-system baseline is documented.

### Phase 2 — Identity, tenancy and administration (Weeks 4–5)

**Backend and database**

- Implement organisations, entities, sites, users, memberships and roles.
- Implement accounting firms, client engagements, engagement assignments and platform memberships.
- Integrate Supabase Auth, MFA and secure session handling; validate access tokens and resolve active memberships on the Rust API.
- Add tenant guards and permission checks to every API route.
- Add portal-context switching and time-limited exceptional-access grants.
- Create immutable audit logging for authentication and administration events.

**Frontend**

- Replace demo login with real sign-in, recovery and MFA screens.
- Connect portal/workspace/entity switching to actual memberships and engagements.
- Implement administration screens for users, roles, entities and sites using the current theme.
- Provide distinct client, accounting-firm and platform-admin navigation shells while retaining shared design components.

**Mobile**

- Create the Flutter application, secure token storage and generated Dart API client.
- Implement sign-in, MFA and organisation selection.

**Exit criteria**

- A user only sees authorised organisations and entities.
- Firm users can only access clients covered by active engagements and assignments.
- The Platform Super Admin cannot open tenant content without an approved, expiring exceptional-access grant.
- Access tests prove tenant isolation.
- Administration changes appear in the audit log.

### Phase 3 — Obligation library and register import (Weeks 6–8)

**Backend and database**

- Implement compliance areas, obligations, versions, evidence requirements and ownership roles.
- Implement draft → review → publish change control.
- Build import validation, duplicate detection and error reporting.
- Convert the supplied obligations PDF/register into a reviewed CSV or workbook before import.
- Assign stable identifiers such as `TAX-PAYE-001`.

**Frontend**

- Add obligation library, obligation detail and version-history screens.
- Add editors for risk, frequency, triggers, evidence and ownership.
- Add a guided bulk-import workflow with preview and validation results.

**Exit criteria**

- Pilot obligations are imported, reviewed and published.
- Published versions cannot be edited in place.
- Every change is attributable to a user.

### Phase 4 — Rules, scheduling and obligation instances (Weeks 9–11)

**Backend**

- Implement recurrence rules for monthly, quarterly, annual and instalment obligations.
- Implement event-triggered and expiry-triggered obligations.
- Implement applicability evaluation by entity and site attributes.
- Implement due-date rules, weekends and configured public holidays.
- Run generation and reminder work through idempotent background jobs.

**Frontend**

- Convert demo tasks/deadlines into obligation-instance lists and calendars.
- Add filters for entity, area, owner, status, period and risk.
- Add instance details showing rule source, calculated due date and assignment.

**Mobile**

- Add “My obligations,” due/overdue lists and instance details.
- Add push-notification registration and deep links.

**Exit criteria**

- Approved rules generate exactly one correct instance for each applicable entity/period.
- Re-running a job does not create duplicates.
- Date calculations pass adviser-approved test cases.

### Phase 5 — Workflow, evidence and reconciliation (Weeks 12–14)

**Backend**

- Implement role-restricted maker-checker transitions.
- Implement evidence requirements, upload sessions, checksums, file versions and verification.
- Add malware scanning and file-type/size validation.
- Enforce evidence gating and separation of duties at API and database transaction level.
- Add reconciliation records and a “differences resolved” requirement.

**Web**

- Adapt the existing document drawer, upload modal and approve/reject interactions.
- Display real evidence, workflow history, comments and permissions.
- Add prepare, submit, verify, approve, file/pay and close actions.
- Clearly explain why a blocked transition cannot proceed.

**Mobile**

- Capture or select evidence, upload in the background and retry failed uploads.
- Allow comments, submission and role-authorised review actions.
- Support limited offline drafts; final transitions always require server confirmation.

**Exit criteria**

- Users cannot bypass workflow or evidence requirements through the API.
- Uploaded evidence can be traced to its uploader, version and obligation.
- Maker-checker and reconciliation scenarios pass end-to-end tests.

### Phase 6 — Notifications, escalations and dashboards (Weeks 15–16)

**Backend**

- Implement configurable T-10, T-3, T-0 and overdue policies.
- Add in-app, email and optional SMS/push delivery adapters.
- Record delivery attempts, failures, retries and read state.
- Compute dashboard data by entity, area, owner, risk and status.

**Web and mobile**

- Connect the demo notification panel to real notification data.
- Replace hard-coded dashboard cards and charts with API aggregates.
- Add licence/permit expiry and high-risk overdue views.
- Deep-link notifications to the affected obligation instance.

**Exit criteria**

- Reminder and escalation scenarios are deterministic and testable.
- Dashboard totals reconcile with underlying instances.
- Users can control permitted notification preferences.

### Phase 7 — Reports, audit packs and integrations (Weeks 17–18)

**Backend**

- Generate signed CSV/PDF/ZIP exports asynchronously.
- Build audit packs containing obligation details, evidence manifest, workflow history and audit events.
- Implement the first approved accounting, payroll or document-storage connector.
- Encrypt integration credentials and make sync jobs observable and retryable.

**Frontend**

- Connect the Reports screen to export jobs and download history.
- Replace demo integration cards with actual connection and health states.
- Add integration mapping, sync history and error-resolution screens.

**Exit criteria**

- A user can generate and download a complete pilot-period audit pack.
- Integration failures are visible and recoverable without duplicate records.

### Phase 8 — Hardening, migration and UAT (Weeks 19–20)

- Run unit, integration, contract, end-to-end, accessibility and mobile-device tests.
- Test tenant isolation, permissions, file access, injection, rate limits and session security.
- Perform load tests for 50,000 obligation instances and target dashboard/search response times.
- Test backup restoration, queue recovery and storage recovery.
- Import pilot history and reconcile source counts, dates, owners and evidence.
- Conduct role-based UAT using real PAYE, VAT and payroll scenarios.
- Fix all release-blocking defects and obtain business acceptance.

**Exit criteria**

- Signed UAT acceptance.
- No open critical/high security defects.
- Verified backup restore and rollback procedure.
- Migration reconciliation signed by the data owner.

### Phase 9 — Pilot, production rollout and expansion (Weeks 21–24)

- Release to a small group of entities and compliance owners.
- Run hypercare with daily issue review and visible service metrics.
- Compare system deadlines and outputs against adviser-validated expectations.
- Expand from tax/payroll into company secretarial, data protection, county, OSH, environmental and other areas.
- Retrospect after each compliance-area rollout and update rules/training.

**Exit criteria**

- Stable pilot with agreed adoption and deadline-completion measures.
- Support ownership and service levels transferred to operations.
- Prioritised roadmap for remaining compliance areas.

## 9. API implementation workflow

For each feature, use the same vertical-slice process:

1. Write the user story and role/permission matrix.
2. Define request, response and error schemas in Rust and publish them through OpenAPI.
3. Write the database migration and rollback notes.
4. Implement domain rules independently from HTTP controllers.
5. Implement the API endpoint with authentication, tenant scope and validation.
6. Write audit events and background jobs where required.
7. Generate or update the TypeScript web client and Dart mobile client from OpenAPI.
8. Connect the web UI while preserving the demo interaction pattern.
9. Connect the corresponding mobile screen when it is in mobile scope.
10. Add unit, integration, contract and end-to-end tests.
11. Add telemetry, documentation and an acceptance checklist.

Suggested API groups:

```text
/api/v1/auth
/api/v1/organisations
/api/v1/accounting-firms
/api/v1/engagements
/api/v1/entities
/api/v1/sites
/api/v1/users
/api/v1/roles
/api/v1/obligations
/api/v1/obligation-instances
/api/v1/evidence
/api/v1/workflows
/api/v1/reconciliations
/api/v1/notifications
/api/v1/reports
/api/v1/integrations
/api/v1/audit-logs
/api/v1/platform/tenants
/api/v1/platform/exceptional-access
```

## 10. Web frontend workflow

- Break the current single-page implementation into routes, feature modules and reusable components.
- Keep server state in a query/cache layer; reserve local React state for temporary UI state.
- Use typed forms and shared validation schemas.
- Apply optimistic updates only to safe, reversible actions.
- Require server confirmation for approvals, closure and other compliance transitions.
- Provide skeleton, empty, error and retry states for every data-driven screen.
- Check permission claims for presentation, but rely on the API for enforcement.
- Meet WCAG 2.2 AA targets for keyboard access, focus, contrast and accessible status messages.

Initial route map:

```text
/login
/select-portal
/dashboard
/obligations
/obligations/[id]
/instances
/instances/[id]
/calendar
/evidence
/reports
/integrations
/admin/organisations
/admin/entities
/admin/sites
/admin/users
/admin/roles
/admin/rules
/admin/audit-log
/firm/clients
/firm/engagements
/platform/tenants
/platform/service-health
/platform/exceptional-access
```

The three portal shells should use route groups such as `/client/*`, `/firm/*` and `/platform/*`. Platform administration is web-first and is not part of the Flutter MVP.

## 11. Mobile application scope

The first mobile release should focus on frequent work, not reproduce every administration screen.

### Mobile MVP

- Secure login, MFA and biometric re-entry.
- Client/firm portal and workspace selection for authorised users.
- My obligations: upcoming, due today and overdue.
- Obligation detail, checklist and workflow history.
- Camera/file evidence upload with progress and retry.
- Submit for review, verify or approve when authorised.
- Comments and mentions.
- Push notifications and deep links.
- Basic dashboard and calendar.
- Secure logout and remote session revocation.

### Later mobile scope

- Offline evidence drafts and queued uploads.
- QR/barcode association with sites or assets.
- Rich dashboards and audit-pack access.
- Selected administrative functions.

Sensitive files should not be left in public device storage. Local cached data must be minimal, encrypted and cleared on logout or session revocation.

## 12. Security, privacy and audit requirements

- MFA for privileged roles and configurable MFA for all users.
- Least-privilege role-based access with organisation, entity and site scope.
- Active-engagement checks whenever an accounting firm accesses a client tenant.
- A single Platform Super Admin role with just-in-time, approved exceptional access instead of permanent tenant-data access.
- TLS in transit and managed encryption at rest.
- Short-lived access tokens, secure refresh handling and session revocation.
- Private evidence storage using short-lived signed URLs.
- File malware scanning, MIME verification, size limits and checksums.
- Append-only audit events for authentication, permissions, rules, evidence and workflows.
- Redaction of secrets and sensitive personal data from application logs.
- Configurable data retention and legal-hold support.
- Backup, point-in-time recovery and regularly tested restoration.
- Rate limiting and protection against common web/API attacks.
- Data-processing and retention decisions aligned with Kenya's Data Protection Act, with legal review.

## 13. Testing strategy

| Test level | Main responsibility |
|---|---|
| Unit | Due-date calculations, applicability, permissions, transition guards and evidence gating |
| Database | Constraints, migrations, tenant scoping and transactional audit writes |
| API integration | Authentication, validation, persistence, jobs, storage and error behaviour |
| Contract | Web/mobile clients remain compatible with versioned API schemas |
| Component | Forms, tables, drawers, loading/error states and accessibility |
| End-to-end | Real user journeys from generated obligation to verified closure |
| Security | Client/firm/platform isolation, engagement expiry, exceptional-access expiry, role escalation, file access, sessions, rate limits and audit integrity |
| Performance | Dashboard, search, import, generation and export targets |
| Mobile | Android/iOS devices, upload interruption, push links and secure storage |
| UAT | Adviser-approved compliance scenarios using representative entities |

No compliance rule is production-ready until it has positive, negative and boundary-date tests approved by the responsible subject-matter owner.

## 14. Deployment workflow

```text
Developer change
    ↓
Lint + type-check + unit tests
    ↓
Build web, API and mobile packages
    ↓
Database migration tested on an isolated database
    ↓
Deploy to development
    ↓
Integration, contract and end-to-end tests
    ↓
Deploy to UAT with anonymised/approved data
    ↓
Business approval and release notes
    ↓
Production backup and migration
    ↓
Progressive production rollout
    ↓
Health checks, metrics and rollback decision window
```

Database migrations must be backward-compatible during deployment. Destructive schema changes require an expand–migrate–contract sequence and a tested recovery plan.

## 15. Definition of done

A feature is complete only when:

- acceptance criteria and role permissions are approved;
- behaviour is verified for client, firm and platform contexts where applicable;
- database migration and API contract are reviewed;
- web and/or mobile states are complete and consistent with the Ledgerly theme;
- backend enforcement cannot be bypassed by calling the API directly;
- audit events and operational telemetry exist;
- tests pass at the appropriate levels;
- loading, error, empty and permission-denied states work;
- accessibility and responsive behaviour are checked;
- documentation and release notes are updated;
- product/compliance owners accept the result in UAT.

## 16. PDF requirements traceability

The supplied implementation-plan PDF is a controlling requirements source. The following matrix confirms where every listed functional requirement is delivered. A requirement is not complete merely because a screen exists; its database model, Rust enforcement, web experience, Flutter experience where applicable, audit events and tests must also be complete.

| PDF ID | Requirement | Delivery location | Verification |
|---|---|---|---|
| FR-01 | Versioned obligation library with area, type, frequency, trigger, due-date rule, owner, risk and evidence requirements | Phases 3 and 5 | Create, publish and retrieve an immutable version with all fields and audit history |
| FR-02 | Generate instances by entity, site and period for recurring obligations | Phase 4 | Adviser-approved monthly, quarterly, annual and instalment test cases; idempotency test |
| FR-03 | Event-triggered obligations | Phase 4 | Share allotment, charge, taxable transfer, work permit and licence-expiry scenarios |
| FR-04 | Applicability rules by entity and site attributes | Phases 3 and 4 | Positive, negative and threshold-boundary tests for each rule |
| FR-05 | Maker-checker workflow through preparation, review, approval, filing, payment, evidence and closure | Phase 5 | End-to-end role tests and separation-of-duties tests |
| FR-06 | Block closure until mandatory evidence is attached and verified | Phase 5 | API, transaction and UI bypass tests |
| FR-07 | T-10, T-3, T-0 reminders and overdue escalation | Phase 6 | Clock-controlled worker and delivery/retry tests |
| FR-08 | PAYE, VAT, WHT and WHVAT reconciliation with differences resolved | Phase 5 | Reconciliation cannot finish while unresolved differences remain |
| FR-09 | Dashboards by area, entity, owner, status and risk, including licence expiry | Phase 6 | Aggregate totals reconcile to source instances and meet performance targets |
| FR-10 | Period audit-pack export containing obligations, history and evidence | Phase 7 | Generated pack is complete, authorised, reproducible and checksum-verifiable |
| FR-11 | Versioned regulatory-change log applied to future instances | Phases 3, 4 and 5 | Effective-date tests prove past instances stay unchanged and future instances use the new rule |
| FR-12 | Bulk import of the register, permits, certificates and expiry dates | Phases 3 and 8 | Import preview, validation, rejection report, duplicate handling and source/target reconciliation |

### Non-functional requirements from the PDF

| Requirement | Planned control and acceptance target |
|---|---|
| Availability | Production architecture targets at least 99.5% business-hours availability |
| Recovery | Tested recovery-time objective of 4 hours and recovery-point objective of 24 hours or better |
| Performance | Dashboard under 3 seconds at 50,000 instances; search under 2 seconds |
| Security | RBAC, MFA/SSO readiness, encryption in transit/at rest and immutable audit records |
| Privacy | Data minimisation, access logging, field restrictions, retention/deletion schedules and Kenya Data Protection Act review |
| Usability | Role-based home screens, mobile-responsive web and a standard closure journey of no more than five user steps |
| Scalability | Multiple organisations, legal entities, branches and sites without schema redesign |
| Auditability | Every status, evidence and rule change is time-stamped and attributable to an authenticated user |
| Retention | Configurable evidence retention, initially supporting the stated seven-year tax-record expectation pending legal confirmation |

The PDF's integration requirements are also included: accounting/ERP, payroll/HRIS, email/calendar/messaging, identity providers and document storage. Government portals such as iTax, eTIMS and BRS remain evidence-reference workflows unless supported official APIs are available and approved.

The remaining plan requirements are covered in the delivery workflow: structured migration and reconciliation, risk-based QA, security testing, controlled environments, rollback, four-week hypercare, support severity targets, role-specific training, governance and measurable adoption/deadline outcomes.

## 17. Obligations-register coverage

The obligations PDF will become seed/import data for the obligation library, not hard-coded frontend content. The import and validation work must cover every supplied area, including:

- PAYE computations, filings, payments, P9 certificates and reconciliations;
- VAT filings, payments and accounts/eTIMS reconciliations;
- corporate income tax, instalments, balance tax, turnover tax, rental income tax and capital gains tax;
- WHT, WHVAT, withholding rental income tax and related reconciliations;
- transfer pricing, country-by-country reporting, minimum top-up tax and excise obligations;
- SHA/SHIF, NSSF, NITA and Affordable Housing Levy deductions and remittances;
- BRS annual returns, beneficial ownership, share/capital changes, charges and CR12 records;
- books and records, financial statements and management-letter remediation;
- ODPC registration, privacy notices, lawful basis and consent controls;
- banking covenants, contracts and insurance renewals;
- employment returns, work permits and passes;
- county permits, fire/public-health approvals, food-handler certificates, liquor licences, rates, rent, leases, planning, occupation and property-transfer obligations;
- workplace registration, OSH/fire audits, WIBA, accident reporting, training, plant examinations, medical surveillance, PPE, risk assessments and first aid;
- environmental impact assessments, audits, waste, effluent, water abstraction, emissions/noise, producer responsibility, hazardous materials and incident notification;
- the source register's supporting records, permits, certificates, expiry dates and minimum evidence schedules.

Before production import, compliance-area owners must fill the source gaps identified in the PDFs: stable identifiers, statutory due-date rules, formal applicability conditions, named owner/backup/reviewer, minimum evidence schedules and richer details for county, OSH and environmental obligations. Tax and legal advisers must approve rules; software developers must not invent legal dates or interpretations.

Each imported row must be traceable to its source document, import batch, reviewer and published rule version. Coverage will be measured with a reconciliation report showing source count, imported count, rejected rows, duplicates, missing fields and signed resolutions.

## 18. Immediate next actions

1. Approve the recommended architecture and pilot compliance areas.
2. Convert the obligations register into a structured import workbook.
3. Validate identifiers, owners, evidence standards, applicability and statutory due-date rules.
4. Create the monorepo and component inventory without changing the current UI.
5. Build identity, organisation/entity scoping and the initial database migrations.
6. Implement the obligation library before connecting dashboard and task screens.
7. Deliver one end-to-end PAYE workflow as the technical and product reference slice.
8. Use that slice to validate web, API, database, jobs, evidence, audit and mobile architecture before scaling to all obligations.

The first end-to-end slice starts with a file in the existing Documents area. A user uploads a PAYE payroll file or filing acknowledgement for a legal entity and reporting period. Ledgerly stores it privately, scans it, and records a separate review decision. An uploaded file can be linked to an obligation generated by a published rule when one applies. The obligation workflow can then use the verified file as evidence and record closure and its audit history.

## 19. Implementation progress — 2026-11-27

Phase 1 has started. The existing web demo has moved to `apps/web`, with shared summary components, a component catalogue, route loading/error states, public environment validation, configuration tests and a CI check pipeline. TypeScript build-error suppression has been removed.

This is a foundation increment, not completion of Phase 1. Dependency installation was blocked by registry DNS resolution, so type/build/browser verification is pending. Supabase has been selected for PostgreSQL, Auth and private Storage. Production authentication, full tenant enforcement, further migrations, Rust API, OpenAPI clients and Flutter remain outstanding. See `docs/FOUNDATION.md` for the inventory, verification limits, deployment-root change and next increments.

The first Supabase migration now defines client and firm organisations, Auth-linked memberships and read policies for workspace selection. Database tests cover revoked memberships and cross-tenant isolation. Platform roles, firm engagements and entity-level permissions remain separate slices.

The Accounting-Compliance Supabase project (`xmkuvtdwdepppvizottj`, `eu-central-1`) is the selected hosted target. The next Phase 2 migration adds legal entities, sites and client accountant assignments, with role-scoped reads and tests for isolation and revocation. Client owners and Client Admin / IT can see their own organisation's entity and site setup metadata. Firm engagement access, platform memberships, audited administration and the Rust authentication layer are pending.

Both database suites passed on PostgreSQL 17 in temporary schemas using the selected project's Auth identity function. The test transactions rolled back, and both migrations are pending in the hosted migration history. The local Supabase stack run was blocked by Docker socket permissions. The database CI job is configured to run both suites on a fresh stack.

The workspace identity, client entity scope and firm engagement migrations are deployed to Accounting-Compliance as the development target. All 50 database assertions passed against the deployed schema in rolled-back test transactions. Firm partners can read assigned client structure during an approved active engagement. Firm Admin / IT can read their firm's engagement metadata.

Connected web mode now uses Supabase email/password sign-in and a Rust endpoint to list the user's active client and firm workspaces. Workspace selection shows the current roles. Development setup is in `docs/SUPABASE_SETUP.md`. Portal data, MFA, account recovery, refresh sessions, audited provisioning and platform access are pending.

The initial Rust API tests, web configuration tests and a cached-dependency type check passed. The verification below covers the subsequent workspace and schema changes.

The MVP review found that the hosted development schema initially covered identity and tenant structure. Demo documents, requests, tasks, reports, and integrations still use sample data. See the [schema coverage matrix](docs/SUPABASE_SETUP.md#schema-coverage-against-the-mvp) for the remaining database and service dependencies.

Three more migrations were applied to Accounting-Compliance (development). Connected workspace pages now load authorised entity and site metadata through the Rust API and separate firm engagement scope from other access the same user may hold. The database also has isolated, MFA-gated platform memberships and an internal append-only audit log for provisioning changes.

The first obligation-library migration stores versioned rules, evidence requirements, and source references. Each publication requires review by someone other than the author, preserves published content, and records the transition in the audit log. Reviewed register data, authorised library APIs and screens, and the PAYE instance and evidence workflow are pending.

All 84 database assertions passed against the deployed schema in transactions that rolled back their fixtures. Four Rust tests and the web type check and configuration tests passed with locked dependencies. A browser smoke test with a local Supabase fixture covered sign-in, both workspace types, access denial, and sign-out. The hosted development project has no Auth users, workspaces, published rules or storage buckets, so browser sign-in with a hosted account is pending.

The demo portfolio and document review drawer passed a browser smoke test. The locked Next.js production build passed with Webpack in demo mode. Turbopack could not open the build worker's local socket in this environment.

Live browser sign-in and sign-out against Accounting-Compliance passed using a disposable Auth account. The same user saw only the separately assigned site in each client and firm workspace, and the Rust API denied access to the unrelated workspace. The test account and workspace fixtures were removed.

The private evidence bucket and periodic obligation/evidence migrations are deployed in Accounting-Compliance. A hosted Storage check verified a signed upload and download, denied unsigned access, and removed the disposable file. All 105 database assertions passed against the deployed schema in rolled-back transactions. The database pins the effective published rule, prevents duplicate periods, enforces separate approval and rejects closure until the latest required evidence is verified.

The [PAYE filing review row](docs/paye-pilot-review.csv) is traceable to the supplied obligations register. Statutory due-date and applicability rules, named assignees and the evidence standard require review before publication. Rust workflow and evidence transfer endpoints, the scanning worker and the portal upload/review controls are pending.

PAYE document intake starts in the existing Documents area. The independent document migration creates a stable document ID, a separate ID for each upload version and a private storage key without requiring an obligation. The Documents UI still needs scoped Rust endpoints to register and transfer files. See the [file-first PAYE pilot](docs/SUPABASE_SETUP.md#file-first-paye-pilot).

The independent document migration is deployed on Accounting-Compliance development. All 120 database assertions passed against the deployed schema in rolled-back transactions.

Connected client workspaces now have a Documents upload form. The Rust API verifies the user and entity scope, registers the document and version, signs a private Storage upload and confirms the stored size and content type. An interrupted upload can reuse the same registration. The upload migration is applied in Accounting-Compliance development, where all 137 database assertions passed in rolled-back transactions. Scanning, document browsing and review remain pending.

A connected production build passed with Webpack. The Rust tests, web configuration test and TypeScript check passed. A Chromium test signed in to Accounting-Compliance development and uploaded a synthetic CSV through the Documents page. The receipt matched the document ID in PostgreSQL, the stored object used the generated document and version IDs, and a public download request was denied.

The next increment adds a Rust scan worker, filtered document browsing, downloads for clean versions and audited review. PostgreSQL leases scan jobs and checks that each clean verdict applies to the current Storage object version. In the client portal, a separate Client Owner can approve a clean file or reject it with a reason. Entity-wide assigned client accountants can browse and download clean files. [Worker setup and document access](docs/SUPABASE_SETUP.md#document-scan-worker)

The scan and review migration is applied in Accounting-Compliance development. All 159 database assertions, six Rust tests, the web configuration test and the connected build passed. A Chromium test with ClamAV verified that a pending file had no download control, a clean file could be downloaded byte for byte, and a synthetic test signature stayed blocked. A separate owner approved the clean file and the database recorded the audit entry. The browser also verified document ID filtering. Continuous worker hosting remains pending.

The client Documents page supports replacement uploads. Each confirmed replacement retains the document ID and reporting period, enters the scan queue and records an audit event. All 173 database assertions passed on local PostgreSQL with Supabase Auth and Storage fixtures. The replacement migration must be applied before deploying this increment to a connected environment.

Assigned firm partners can browse, download and review independent client documents under an approved engagement with document review explicitly enabled for an entity-wide scope. Firm decisions are recorded per engagement and version with an audit entry. Apply the firm review migration before deploying this increment to a connected environment. [Firm review setup](docs/SUPABASE_SETUP.md#firm-document-review)

All 190 database assertions passed on local PostgreSQL with synthetic Supabase Auth and Storage fixtures. Both the replacement and firm review migrations are applied in Accounting-Compliance development. All 17 firm review assertions passed against that database in a rolled-back transaction. The checks cover scope enforcement, clean-scan requirements, review retries, audit records and access after suspension. The six Rust tests, web configuration test, TypeScript check and connected Webpack production build passed.

A Chromium smoke test used the connected web app and Rust API with Accounting-Compliance development. An assigned partner signed in, opened the engagement's documents, downloaded a synthetic CSV byte for byte, and approved it. One audit entry recorded the approval. Suspending the engagement removed access to the page and blocked new download requests. The disposable accounts, workspace records and file were removed. Append-only audit entries remain.

Assigned partners can create and complete document requests from the engagement's document page. Client owners and entity-wide assigned accountants can see the requests in their workspace, and both sides can comment until completion. Request creation, comments, and completion are audited. The requests migration is applied on Accounting-Compliance development. [Document request setup](docs/SUPABASE_SETUP.md#document-requests-and-comments)

All 208 database assertions passed locally. The Rust tests, web configuration test, TypeScript check and connected production build passed. All 18 document request assertions also passed against Accounting-Compliance development in a rolled-back transaction. Chromium verified a firm request, a client reply, and firm completion against the hosted development database. Each action recorded a single audit entry. The synthetic accounts and records were removed, and the audit entries remain.

The obligation library displays published rule versions to signed-in workspace members. Active Platform Super Admins can import the PAYE pilot source row as a draft. The author fills in adviser-confirmed rule fields and submits it. A separate administrator can return it with a note or publish it. Publication is audited and the published version is immutable. The catalogue migration is applied in Accounting-Compliance development. Catalogue changes use the active role and current password sign-in until MFA is added in the final phase. [Library and pilot import setup](docs/SUPABASE_SETUP.md#obligation-library-and-pilot-import)

All 237 database assertions passed on local PostgreSQL, including the stale-edit check. All 29 catalogue assertions passed against Accounting-Compliance development in a rolled-back transaction. The six Rust tests, web configuration test, TypeScript check and connected production build passed. A local Chromium test imported and edited a synthetic PAYE draft, returned it to the author, resubmitted it, and published it as a separate reviewer. A workspace member could then read the published version. The actual PAYE rule is awaiting adviser confirmation.

Client workspaces now support monthly PAYE reporting periods. Each period uses the published rule effective for its reporting month. The preparer links approved files, reconciles payroll and return totals, and submits it to a separate Client Owner. Once approved, the preparer records the external filing and links any filing evidence. A separate Client Owner can close the period when all requirements are met. The migration is applied in Accounting-Compliance development. [PAYE pilot setup](docs/SUPABASE_SETUP.md#file-first-paye-pilot)

All 266 local database checks and 29 PAYE workflow checks on Accounting-Compliance development passed. The hosted checks ran in a rolled-back transaction. The Rust tests, TypeScript check and connected production build passed. Chromium took a synthetic period from creation through linked evidence, reconciliation, separate approval, filing and audited closure using the connected web app, Rust API and local PostgreSQL.

The Access Administration portal lets Platform Super Admins invite users, create workspaces, grant and revoke roles, scope accountant assignments, and manage firm engagements. It shows recent audit entries. The connected app also supports invitation acceptance, password recovery and session refresh. The migration is applied in Accounting-Compliance development. All 292 local database assertions and 26 hosted access checks passed. The hosted checks ran in a rolled-back transaction and aligned the fixture's approval timestamp with the Management API's statement clock. [Access administration setup](docs/SUPABASE_SETUP.md#access-administration-and-recovery)

The connected Webpack production build, TypeScript check, web configuration test, and six Rust tests passed. Chromium verified admin access, role grants, scoped partner access and suspension, invitation acceptance, password reset, and refresh token rotation using synthetic Auth and local PostgreSQL. Hosted email delivery still needs verification.

Shared deployment now has systemd units for the connected web app, Rust API, scan worker, and a per-minute monitor. The monitor reports confirmed uploads awaiting a scan, failed attempts awaiting retry, and the oldest queued upload's age. It also checks ClamAV reachability. [Shared deployment setup](docs/SHARED_DEPLOYMENT.md)

The queue metrics migration is applied in Accounting-Compliance development and tested under the service role. All 298 local database assertions and six Rust tests passed, and the optimized API build succeeded. The systemd units passed static validation, and a loopback test verified the monitor's exit codes for queue failures, overdue uploads, and unavailable services.

Client Owners and Client Admin / IT can choose an approved document destination for new versions. The API has connectors for Google Drive, Google Cloud Storage and OneDrive. The worker hashes the bytes sent to ClamAV, copies clean files to the selected destination and verifies each copy. Existing client and firm download permissions still apply, and the private Supabase copy provides a fallback. Each external destination belongs to one workspace. [Document storage setup](docs/DOCUMENT_STORAGE.md)

Both storage migrations are applied in Accounting-Compliance development. The connected production build, eight Rust tests, 320 local database checks, and 22 hosted storage checks passed. Chromium verified selection, checksum recording, destination retention, the restricted accountant view, and the byte-for-byte private fallback with synthetic fixtures. Live provider checks still require approved test destinations and credentials.

Connected client and firm workspaces now have a dashboard, a filterable task list, and a monthly deadline calendar. Client views use scoped obligation and document request records. Firm views show the workload for authorised engagements. Assigned partners can give new document requests a deadline. Tasks link back to the request or PAYE workflow for action. [Connected work views](docs/SUPABASE_SETUP.md#dashboard-tasks-and-calendar)

## 20. Remaining delivery work

1. **Start the shared deployment.** Install the web app, Rust API, scan worker and monitor on the designated Linux host. Verify HTTPS access, signature refresh, and a synthetic upload and download on that host.
2. **Run the real PAYE pilot.** Have an adviser confirm the filing rule and evidence requirements, then review and publish the rule and take a real reporting period through the pilot workflow.
3. **Verify hosted Auth email.** Configure the shared deployment's Auth Site URL, invitation and recovery templates, and SMTP. Verify delivery using an authorised test inbox.
4. **Verify and enable external document storage.** Provision isolated test destinations for Google Drive, Google Cloud Storage and OneDrive. Complete upload, retry, tenant-isolation and recovery checks for each provider before enabling client connections.
5. **Extend compliance operations.** Add reminders and escalations, reports, audit packs and the first approved accounting or payroll integration.
6. **Deliver Flutter and prepare rollout.** Connect the mobile sign-in and evidence flow, add MFA in the final phase, test role permissions and recovery, define UAT and production environments, run user acceptance testing and pilot the release before expanding.

### Selectable storage design

| Destination | Configuration target |
| --- | --- |
| Supabase Storage | Ledgerly’s private bucket, the default available today |
| Google Drive | An approved folder in an organisation’s Google Workspace shared drive. [Drive shared drive support](https://developers.google.com/workspace/drive/api/guides/enable-shareddrives) |
| Google Cloud Storage | An approved private bucket with uniform IAM access. Store the object generation with each file reference. [Bucket access](https://cloud.google.com/storage/docs/uniform-bucket-level-access), [object versioning](https://cloud.google.com/storage/docs/object-versioning) |
| Microsoft OneDrive | An approved OneDrive for Business drive and folder connected through Microsoft Graph. [Microsoft Graph files](https://learn.microsoft.com/graph/api/resources/onedrive?view=graph-rest-1.0) |

- Keep document IDs, version IDs, reporting periods, scan verdicts and reviews in PostgreSQL. Staging stays in private Supabase Storage. After a clean scan, a background job transfers the exact bytes to the configured destination and verifies the checksum before storing the provider reference and marking the transfer complete.
- Store each version’s provider, connection, remote ID and remote version. A change to the default applies to future versions. Moving existing versions requires a verified migration that preserves the document ID, version and audit history.
- Use server-side provider credentials, restrict authorised folders or buckets, and check inherited access before enabling a connection. Downloads still pass through Ledgerly’s tenant and scan checks. A transfer that fails stays visible for retry, and repeated attempts reuse the same destination record.
