# Foundation delivery

This is the first implementation increment from `CMS_IMPLEMENTATION_WORKFLOW.md`, Phase 1. It does not complete Phase 1 or introduce production compliance functionality.

## Delivered

- pnpm workspace with the existing Next.js app in `apps/web`; root development commands forward to it.
- Existing demo isolated in `apps/web/components/demo/workspace.tsx`. Its data, actions and navigation remain in memory.
- Shared `StatusBadge`, `PriorityBadge` and `MiniStat` components extracted with their original markup and classes.
- Shared resource states for loading, empty, error, offline and permission-denied views. Loading and error states are connected to Next.js route boundaries; offline/permission states are catalogue examples, not network/access enforcement.
- Component catalogue at `/component-catalogue` as the initial lightweight alternative to Storybook.
- Strict TypeScript build checking enabled; configuration no longer ignores errors.
- Public environment validation with explicit refusal to run the demo as a connected app.
- Node configuration tests and GitHub Actions for type checking, tests and production build.

## Component and workflow inventory

| Existing pattern | Location after move | Next work |
| --- | --- | --- |
| Login, firm/client switching, sidebar/header | `components/demo/workspace.tsx` | Replace demo role state with OIDC memberships in Phase 2 |
| Firm overview, clients, client overview | Same demo module | Extract feature modules before connecting aggregates |
| Documents table, filtering and selection | Same demo module | Typed evidence queries and loading/empty states |
| Document drawer, comments, approval/rejection | Same demo module | Accessible focus management; server-confirmed transitions |
| Upload and request modals | Same demo module | Typed forms, focus trapping, real upload sessions |
| Tasks/deadlines and calendar | Same demo module | Instance list/calendar backed by approved rules |
| Reports, integrations and administration | Same demo module | Replace sample actions during their respective phases |
| Status/priority badges and summary cards | `components/workspace/summary.tsx` | Explicit domain status mapping when domain types exist |
| Button variants | `components/ui/button.tsx` | Adopt incrementally without changing existing styling |
| Loading/error/empty/offline/denied states | `components/workspace/resource-state.tsx` | Connect each data-driven screen as APIs land |
| Theme, font, spacing, border and radius baseline | `app/globals.css` and existing classes | Extract remaining repeated values; export mobile tokens later |

The original interface uses Arial/Helvetica, green actions, neutral cards, rounded borders and responsive grid/sidebar layouts. Existing styles are preserved. The catalogue is not evidence that every demo component is accessible or production-ready.

## Verification

Configuration tests pass locally using `node --test apps/web/tests/*.test.mjs`. Dependency installation could not reach registry.npmjs.org (EAI_AGAIN), so TypeScript, production build and browser checks have not been verified in this environment. CI is configured to run the first two after installation. Do not treat the mechanical move as a verified visual-regression check.

## Next implementation increments

1. Install locked dependencies and resolve any type/build findings; verify the existing login, firm/client views and responsive layout in a browser.
2. Complete Phase 1: formatter/linter baseline, component extraction and accessibility, versioned OpenAPI generation, Rust workspace and local PostgreSQL migrations/services.
3. Use the selected Supabase PostgreSQL, Auth and private Storage services. Record project region, environment layout, notification provider and pilot owners; these details remain open. See `SUPABASE_SETUP.md`.
4. Implement Phase 2 identities, exact roles from the implementation plan, tenant/engagement guards and transactional audit logging before exposing any real organisation data.
5. Prepare the obligations workbook for adviser review. No statutory dates or applicability interpretations have been invented in this increment.

## Deployment migration

The web project root is now `apps/web`. Existing hosting settings pointing at the repository root must be changed to `apps/web` (with workspace-root dependency installation), or configured to run the root `pnpm build` command with output under `apps/web/.next`. No hosting settings, deployments, commits or pushes were performed here.
