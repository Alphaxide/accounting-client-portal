import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { createRequire } from 'node:module'
import { createServer } from 'node:net'
import { after, before, test } from 'node:test'
import { setTimeout as delay } from 'node:timers/promises'
import { chromium } from 'playwright'

const require = createRequire(import.meta.url)
const workspace = { id: '20000000-0000-4000-8000-000000000001', name: 'Test Business', kind: 'client', roles: ['client_owner'] }
const entity = { id: '30000000-0000-4000-8000-000000000001', name: 'Test Entity' }
const defaultBranding = { name: 'Ledgerly', logo: null, support_email: null, support_phone: null, revision: 0 }
const request = {
  id: '40000000-0000-4000-8000-000000000001',
  title: 'April statements', client_name: workspace.name, entity_id: entity.id, entity_name: entity.name,
  firm_name: 'Test Firm', file_format: 'pdf', priority: 'medium', repeat_monthly: false, instructions: 'Send the statements.',
  due_on: null, created_at: '2030-04-01T00:00:00Z', completed_at: null, comments: [], files: [],
}

let browser
let server
let origin

before(async () => {
  if (process.env.PORTAL_TEST_ORIGIN) {
    origin = new URL(process.env.PORTAL_TEST_ORIGIN).origin
    browser = await chromium.launch()
    return
  }
  const socket = createServer().listen(0, '127.0.0.1')
  await once(socket, 'listening')
  const { port } = socket.address()
  await new Promise((resolve, reject) => socket.close((error) => error ? reject(error) : resolve()))
  origin = `http://127.0.0.1:${port}`
  server = spawn(process.execPath, [require.resolve('next/dist/bin/next'), 'start', '--hostname', '127.0.0.1', '--port', String(port)], {
    env: {
      ...process.env,
      NEXT_TELEMETRY_DISABLED: '1',
      SUPABASE_URL: 'http://127.0.0.1:1',
      SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_browser_fixture',
      LEDGERLY_API_BASE_URL: 'http://127.0.0.1:1/api/v1',
    },
    stdio: ['ignore', 'inherit', 'inherit'],
  })
  const deadline = Date.now() + 90_000
  while (Date.now() < deadline && server.exitCode === null) {
    const ready = await fetch(origin, { signal: AbortSignal.timeout(2_000) }).then((response) => response.ok, () => false)
    if (ready) {
      browser = await chromium.launch()
      return
    }
    await delay(250)
  }
  throw new Error('The production server could not start. Run pnpm build before pnpm test:e2e.')
})

after(async () => {
  await browser?.close()
  if (server && server.exitCode === null && server.signalCode === null) {
    const exited = once(server, 'exit')
    server.kill()
    await exited
  }
})

async function openPortal(t, {
  role = 'client_owner', uploadEntities = [entity], platformAdmin = false, engagements = [], workItems = [], scopedRecords = {},
  documentTypes = [], referenceTypes = [], documentTypeSettings = [],
} = {}) {
  const page = await browser.newPage()
  if (process.env.PORTAL_TEST_ORIGIN) {
    page.setDefaultNavigationTimeout(120_000)
    page.setDefaultTimeout(120_000)
  }
  t.after(() => page.close())
  const seen = { registrations: [], transfers: [], confirmations: [], storageSettings: [], adminReads: 0, auditReads: 0, documentChanges: [] }
  const root = 'workspaces/' + workspace.id
  const accountWorkspace = { ...workspace, kind: role.startsWith('firm_') ? 'firm' : 'client', roles: [role] }
  const fixtures = new Map([
    ['session', { email: 'owner@example.test', fullName: 'Test Owner', publishableKey: 'sb_publishable_browser_fixture' }],
    ['workspaces', { workspaces: platformAdmin ? [] : [accountWorkspace] }],
    ['access-admin/status', platformAdmin],
    ['access-admin', { organisations: [], memberships: [], audit: [] }],
    ['platform-branding', defaultBranding],
    ['document-type-settings', documentTypeSettings],
    [root, { ...accountWorkspace, entities: [entity], engagements }],
    [root + '/documents', { items: [], has_more: false }],
    [root + '/documents/requests', { requests: [structuredClone(request)], entities: [] }],
    [root + '/documents/types', documentTypes],
    [root + '/document-operations', { reference_types: referenceTypes, groups: [], schedules: [] }],
    [root + '/documents/upload-entities', uploadEntities],
    [root + '/work', {
      today: '2030-04-01', month: '2030-04', items: workItems, total: workItems.length, days: {},
      counts: { active: workItems.length, completed: 0, overdue: 0, today: 0, upcoming: workItems.length, unscheduled: 0 },
    }],
  ])
  for (const engagement of engagements) {
    const path = root + '/engagements/' + engagement.id
    const records = scopedRecords[engagement.id]
    fixtures.set(path + '/documents', { items: records?.documents ?? [], has_more: false })
    fixtures.set(path + '/documents/requests', { requests: records?.requests ?? [], entities: records?.requestRecipients ?? [] })
    fixtures.set(path + '/conversations', records?.conversations ?? [])
  }
  await page.route('**/api/portal/**', async (route) => {
    const path = new URL(route.request().url()).pathname.slice('/api/portal/'.length)
    if (path === root + '/documents/uploads') {
      const upload = route.request().postDataJSON()
      seen.registrations.push(upload)
      return route.fulfill({ json: { version_id: upload.request_id, upload_url: origin + '/fixture-storage/' + upload.request_id } })
    }
    if (path.startsWith(root + '/documents/uploads/') && path.endsWith('/complete')) {
      const version = path.split('/').at(-2)
      seen.confirmations.push(version)
      const upload = seen.registrations.find((item) => item.request_id === version)
      const linked = fixtures.get(root + '/documents/requests').requests.find((item) => item.id === upload.linked_request_id)
      if (linked) linked.files.push({ id: version, filename: upload.filename })
      return route.fulfill({ json: {} })
    }
    if (path === 'access-admin') seen.adminReads++
    if (path === 'document-type-settings' && route.request().method() === 'POST') {
      const { type_id, enabled } = route.request().postDataJSON()
      const type = documentTypeSettings.find((item) => item.id === type_id)
      type.is_active = enabled
      return route.fulfill({ json: { id: type_id, is_active: enabled } })
    }
    if (path === root + '/document-operations' && route.request().method() === 'POST') {
      const change = route.request().postDataJSON()
      seen.documentChanges.push(change)
      const data = fixtures.get(path)
      const { input, operation } = change
      if (operation === 'save_group') {
        const files = scopedRecords[input.engagement_id].documents.filter((document) => input.version_ids.includes(document.version_id))
        data.groups.push({ ...input, files, can_edit: true, revision: 0 })
      }
      if (operation === 'create_schedule') {
        data.schedules.push({ ...input, can_manage: true, paused: false, entity_name: entity.name, next_due_on: input.first_due_on,
          types: documentTypes.filter((item) => input.type_ids.includes(item.id)).map((item) => item.name) })
      }
      if (operation === 'pause_schedule' || operation === 'resume_schedule') {
        data.schedules.find((item) => item.id === input.id).paused = operation === 'pause_schedule'
      }
      return route.fulfill({ json: { id: input.id } })
    }
    if (path.endsWith('/delivery') || path.includes('/audit-archive')) seen.auditReads++
    if (path.endsWith('/document-storage')) seen.storageSettings.push(path)
    if (fixtures.has(path)) return route.fulfill({ json: fixtures.get(path) })
    return route.fulfill({ status: 404, json: { error: 'Unexpected fixture request' } })
  })
  await page.route('**/fixture-storage/*', (route) => {
    seen.transfers.push(route.request().postDataBuffer())
    return route.fulfill({ status: 200, body: '' })
  })
  return { page, seen }
}

test('an emailed password link waits for matching passwords before submitting', async (t) => {
  const page = await browser.newPage()
  t.after(() => page.close())
  const changes = []
  await page.route('**/api/portal/reset-password', async (route) => {
    changes.push(route.request().postDataJSON())
    await route.fulfill({ json: {} })
  })
  const tokenHash = 'a'.repeat(64)
  await page.goto(origin + '/change-password#token_hash=' + tokenHash + '&type=recovery')
  await page.getByLabel('New password', { exact: true }).fill('A new test password')
  assert.equal(new URL(page.url()).hash, '')
  assert.equal(changes.length, 0)
  await page.getByLabel('Confirm password').fill('A different test password')
  await page.getByRole('button', { name: 'Save password' }).click()
  await page.getByText('The passwords must match.').waitFor()
  assert.equal(changes.length, 0)
  await page.getByLabel('Confirm password').fill('A new test password')
  await page.getByRole('button', { name: 'Save password' }).click()
  await page.getByText('Password saved. Sign in with your new password.').waitFor()
  assert.deepEqual(changes, [{ token_hash: tokenHash, type: 'recovery', password: 'A new test password', confirmation: 'A new test password' }])
})

test('an old integrations link opens the workspace without exposing storage settings', async (t) => {
  const { page, seen } = await openPortal(t)
  await page.goto(origin + '/?view=integrations&workspace=' + workspace.id)
  await page.getByRole('heading', { name: workspace.name }).waitFor()
  assert.equal(new URL(page.url()).searchParams.get('view'), 'overview')
  assert.equal(await page.getByRole('button', { name: /connected apps|integrations/i }).count(), 0)
  assert.deepEqual(seen.storageSettings, [])
})

test('mobile navigation has four shortcuts and keeps tasks in the side menu', async (t) => {
  const { page } = await openPortal(t)
  await page.setViewportSize({ width: 390, height: 844 })
  await page.goto(origin)

  const shortcuts = page.getByRole('navigation', { name: 'Mobile shortcuts' })
  await shortcuts.waitFor()
  assert.deepEqual(await shortcuts.getByRole('button').allTextContents(), ['Overview', 'Documents', 'Requests', 'Messages'])
  const requests = shortcuts.getByRole('button', { name: 'Requests' })
  await requests.click()
  await page.getByRole('heading', { name: 'Document requests', exact: true }).first().waitFor()
  assert.equal(await requests.getAttribute('aria-current'), 'page')

  await page.getByRole('button', { name: 'Open navigation' }).click()
  const sideMenu = page.getByRole('navigation', { name: 'Primary navigation' })
  await sideMenu.getByRole('button', { name: 'Tasks & deadlines' }).click()
  await page.getByRole('heading', { name: 'Tasks & deadlines', exact: true }).first().waitFor()

  await page.setViewportSize({ width: 1280, height: 800 })
  await shortcuts.waitFor({ state: 'hidden' })
  await sideMenu.waitFor()
})

test('the documents page explains why an unassigned client accountant cannot upload', async (t) => {
  const { page } = await openPortal(t, { role: 'client_accountant', uploadEntities: [] })
  await page.goto(origin + '/?view=documents&workspace=' + workspace.id)
  await page.getByText(/ask your Ledgerly administrator for an entity-wide assignment/i).waitFor()
  assert.equal(await page.getByRole('button', { name: /^Upload( documents)?$/ }).count(), 0)
})

test('an assigned client accountant can upload after correcting a rejected batch', async (t) => {
  const { page, seen } = await openPortal(t, { role: 'client_accountant' })
  await page.goto(origin + '/?view=requests&workspace=' + workspace.id)
  await page.getByText(request.title, { exact: true }).click()
  await page.getByRole('button', { name: 'Upload response' }).click()

  const dialog = page.getByRole('dialog')
  const picker = dialog.getByLabel('Choose files')
  const submit = dialog.getByRole('button', { name: 'Upload & submit' })
  const valid = { name: 'statement.pdf', mimeType: 'application/pdf', buffer: Buffer.from('%PDF-1.4\nTest statement\n%%EOF') }
  await picker.setInputFiles([valid, { ...valid, name: 'empty.pdf', buffer: Buffer.alloc(0) }])
  await submit.click()
  await dialog.getByRole('alert').filter({ hasText: /empty\.pdf/ }).waitFor()
  assert.equal(await picker.isEnabled(), true)
  assert.equal(await dialog.getByLabel('Description').isEnabled(), true)
  assert.deepEqual(seen.registrations, [])

  await picker.setInputFiles(valid)
  await submit.click()
  await page.getByText('Upload complete.', { exact: true }).waitFor()
  await page.getByRole('button', { name: /April statements.*In progress/ }).waitFor()
  assert.equal(await dialog.count(), 0)
  assert.equal(seen.registrations.length, 1)
  assert.equal(seen.registrations[0].linked_request_id, request.id)
  assert.deepEqual(seen.transfers, [valid.buffer])
  assert.deepEqual(seen.confirmations, [seen.registrations[0].request_id])
})

test('a firm accountant can accept an in-progress document in one click', async (t) => {
  const engagement = { id: '50000000-0000-4000-8000-000000000001', client_id: workspace.id, client_name: workspace.name,
    service_scope: 'Audit', can_review_documents: true, entities: [entity] }
  const document = { document_id: request.id, version_id: '60000000-0000-4000-8000-000000000001', version_number: 1, is_current: true,
    filename: 'statement.pdf', uploaded_at: '2030-04-01T00:00:00Z', scan_status: 'clean', decision: null, can_review: false, can_approve: true,
    entity_id: entity.id, entity_name: entity.name, period_start: '2030-03-01', period_end: '2030-03-31' }
  const { page } = await openPortal(t, { role: 'firm_partner_owner', engagements: [engagement], scopedRecords: { [engagement.id]: { documents: [document] } } })
  const base = '**/api/portal/workspaces/' + workspace.id + '/engagements/' + engagement.id + '/documents/'
  await page.route(base + document.document_id + '/timeline', (route) => route.fulfill({ json: { versions: [], edits: [], comments: [] } }))
  await page.route(base + document.version_id + '/review', (route) => {
    assert.deepEqual(route.request().postDataJSON(), { decision: 'approved', reason: null })
    Object.assign(document, { decision: 'approved', can_approve: false })
    return route.fulfill({ json: true })
  })
  await page.goto(origin + '/?view=documents&workspace=' + workspace.id + '&engagement=' + engagement.id)
  await page.getByRole('button', { name: /^statement\.pdf\b/ }).click()
  const drawer = page.getByRole('dialog')
  await drawer.getByText('In progress', { exact: true }).waitFor()
  await drawer.getByRole('button', { name: 'Accept document' }).click()
  await drawer.getByText('Approved', { exact: true }).waitFor()
  assert.equal(await drawer.getByRole('button', { name: 'Accept document' }).count(), 0)
})

test('the shared chat updates automatically and posts to the same group', async (t) => {
  const { page } = await openPortal(t)
  page.setDefaultTimeout(15_000)
  const path = '**/api/portal/workspaces/' + workspace.id + '/conversations'
  const roster = [
    { id: 'director', side: 'client', name: 'Director One', mine: true },
    { id: 'finance', side: 'client', name: 'Finance One', mine: false },
    { id: 'auditor', side: 'firm', name: 'Auditor One', mine: false },
  ]
  const messages = [{ id: 'first', author_side: 'client', author_name: 'Finance One', message: 'The statements are ready.', created_at: request.created_at }]
  await page.route(path, (route) => route.fulfill({ json: [{ id: request.id, client_name: workspace.name, firm_name: request.firm_name,
    entity_name: entity.name, entity_id: entity.id, service_scope: 'Audit', participants: roster }] }))
  await page.route(path + '/' + request.id + '/read', (route) => route.fulfill({ json: true }))
  await page.route(path + '/' + request.id, (route) => {
    if (route.request().method() === 'POST') {
      const input = route.request().postDataJSON()
      messages.push({ id: input.message_id, author_side: 'client', mine: true, message: input.message, created_at: request.created_at })
      return route.fulfill({ json: true })
    }
    return route.fulfill({ json: { items: messages, has_more: false } })
  })
  await page.goto(origin + '/?view=messages&workspace=' + workspace.id)
  await page.getByText('Accounting & Finance Team', { exact: true }).waitFor()
  await page.getByText('3 participants', { exact: true }).click()
  await page.getByRole('listitem').filter({ hasText: 'Auditor One' }).waitFor()
  const chat = page.getByRole('log', { name: 'Group messages' })
  await chat.getByText('The statements are ready.').waitFor()
  messages.push({ id: 'second', author_side: 'firm', author_name: 'Auditor One', message: 'We have started the audit.', created_at: request.created_at })
  await chat.getByText('We have started the audit.').waitFor({ timeout: 15_000 })
  await page.getByRole('textbox', { name: 'Write a message' }).fill('Thanks, everyone.')
  await page.getByRole('button', { name: 'Send message' }).click()
  await chat.getByText('Thanks, everyone.').waitFor()
})


for (const role of ['client_admin_it', 'firm_admin_it']) {
  test(role + ' has no tax, assigned actions or platform admin navigation', async (t) => {
    const { page, seen } = await openPortal(t, { role })
    for (const view of ['tax', 'actions', 'admin']) {
      await page.goto(origin + '/?view=' + view + '&workspace=' + workspace.id)
      await page.locator('h1').filter({ hasText: workspace.name }).waitFor()
      assert.equal(new URL(page.url()).searchParams.get('view'), 'overview')
      assert.equal(await page.getByRole('button', { name: /tax filings|assigned actions|admin settings/i }).count(), 0)
      assert.equal(await page.getByRole('link', { name: 'Admin dashboard' }).count(), 0)
    }

    for (const path of ['/admin', '/admin/settings']) {
      await page.goto(origin + path)
      await page.getByText('This account does not have platform administrator access.').waitFor()
    }
    assert.equal(seen.adminReads, 0)
  })
}

test('firm audit links and work rows are hidden while document reports stay available', async (t) => {
  const engagement = {
    id: '50000000-0000-4000-8000-000000000001', client_id: workspace.id, client_name: 'Reports Client',
    service_scope: 'Accounting services', can_review_documents: true, entities: [entity],
  }
  const kinds = [['audit', 'Year-end review'], ['audit_procedure', 'Inspect sample'], ['objective', 'Collect payroll']]
  const workItems = kinds.map(([kind, title], index) => ({
    id: engagement.id.slice(0, -1) + (index + 2), kind, title, client_name: engagement.client_name,
    due_on: '2030-04-20', state: 'upcoming', action_label: 'Open', engagement_id: engagement.id, paye: false,
  }))
  const { page, seen } = await openPortal(t, { role: 'firm_partner_owner', engagements: [engagement], workItems })

  await page.goto(origin + '/?view=audits&workspace=' + workspace.id + '&engagement=' + engagement.id + '&record=' + workItems[0].id)
  await page.locator('h1').filter({ hasText: workspace.name }).waitFor()
  assert.equal(new URL(page.url()).searchParams.get('view'), 'overview')
  assert.equal(new URL(page.url()).searchParams.has('record'), false)
  assert.equal(await page.getByRole('button', { name: 'Audits', exact: true }).count(), 0)

  await page.getByRole('button', { name: /open business workspace/i }).click()
  await page.getByRole('button', { name: /collect payroll/i }).waitFor()
  assert.equal(await page.getByRole('button', { name: /year-end review|inspect sample/i }).count(), 0)

  await page.getByRole('button', { name: 'Reports', exact: true }).click()
  await page.getByRole('heading', { name: 'Document activity' }).waitFor()
  assert.equal(await page.getByRole('heading', { name: 'Engagement delivery' }).count(), 0)

  await page.goto(origin + '/?view=reports&workspace=' + workspace.id)
  await page.getByRole('heading', { name: 'Business reports' }).waitFor()
  assert.equal(await page.getByRole('heading', { name: 'Signed audit archive' }).count(), 0)
  assert.equal(seen.auditReads, 0)
})

test('firm sections show scope-specific stats and Clients hides the Workspaces button', async (t) => {
  const accounting = {
    id: '50000000-0000-4000-8000-000000000001', client_id: workspace.id, client_name: 'Scope Client',
    service_scope: 'Accounting services', can_review_documents: true, entities: [entity],
  }
  const payroll = { ...accounting, id: '50000000-0000-4000-8000-000000000002', service_scope: 'Payroll support', can_review_documents: false }
  const documents = [
    { document_id: 'file1', is_current: true, scan_status: 'clean', can_review: true, decision: null, uploaded_at: '2030-04-01' },
    { document_id: 'file2', is_current: true, scan_status: 'clean', can_review: false, decision: 'approved', uploaded_at: '2030-04-01' },
  ]
  const requests = [{ ...request, due_on: '2030-03-31', repeat_monthly: true, comments: [{ author_side: 'client', message: 'Ready to send.' }] }]
  const { page } = await openPortal(t, {
    role: 'firm_partner_owner', engagements: [accounting, payroll], scopedRecords: { [accounting.id]: { documents, requests } },
  })
  await page.goto(origin + '/?view=clients&workspace=' + workspace.id)
  const nav = page.getByRole('navigation', { name: 'Primary navigation' })
  const clients = page.getByRole('region', { name: 'Businesses summary' })
  await clients.getByText('Assigned clients', { exact: true }).waitFor()
  assert.equal(await nav.getByRole('button', { name: 'Workspaces', exact: true }).count(), 0)
  assert.equal(await page.getByText(entity.name, { exact: true }).count(), 0)
  assert.equal(await clients.getByText('1', { exact: true }).count(), 1)
  assert.equal(await clients.getByText('2', { exact: true }).count(), 2)

  await nav.getByRole('button', { name: 'Overview', exact: true }).click()
  await page.getByRole('heading', { name: accounting.client_name }).first().waitFor()
  assert.equal(await page.getByText(entity.name, { exact: true }).count(), 0)
  await nav.getByRole('button', { name: 'Workspaces', exact: true }).click()
  const scopes = page.getByRole('region', { name: 'Business workspaces summary' })
  await scopes.getByText('Scopes with document review', { exact: true }).waitFor()
  assert.equal(await scopes.getByText('1', { exact: true }).count(), 1)
  assert.equal(await scopes.getByText('Legal entities in scope', { exact: true }).count(), 0)

  const sections = [
    ['Documents', 'Business documents summary', 'Awaiting review', '1'],
    ['Requests', 'Business requests summary', 'Overdue requests', '1'],
    ['Tasks & deadlines', 'Business tasks summary', 'Pending tasks', '0'],
    ['Reports', 'Business reports summary', 'Approval rate', '100%'],
    ['Messages', 'Business messages summary', 'Client replies', '1'],
  ]
  for (const [button, region, label, value] of sections) {
    await nav.getByRole('button', { name: new RegExp('^' + button + '(?:\\s*\\d+)?$') }).click()
    const summary = page.getByRole('region', { name: region })
    await summary.getByText(label, { exact: true }).waitFor()
    await summary.getByText(value, { exact: true }).first().waitFor()
    assert.equal(await summary.getByText('Assigned clients', { exact: true }).count(), 0)
  }
})

test('firm filters reference files, saves a filing group, and schedules individual document types', async (t) => {
  const engagement = {
    id: '50000000-0000-4000-8000-000000000001', client_id: workspace.id, client_name: 'Filing Client',
    service_scope: 'Quarterly compliance', can_review_documents: true, entities: [entity],
  }
  const referenceTypes = [
    { id: '60000000-0000-4000-8000-000000000001', name: 'VAT Return', section: 'Tax and KRA', metadata: 'period' },
    { id: '60000000-0000-4000-8000-000000000002', name: 'NSSF Contribution Schedule', section: 'Payroll deductions', metadata: 'period' },
  ]
  const documents = referenceTypes.map((type, index) => ({
    document_id: '70000000-0000-4000-8000-00000000000' + (index + 1),
    version_id: '71000000-0000-4000-8000-00000000000' + (index + 1), version_number: 1, is_current: true,
    scan_status: 'clean', decision: null, can_review: true, category: type.name, document_type_id: type.id,
    entity_id: entity.id, entity_name: entity.name, filename: ['vat-q1.pdf', 'nssf-q1.pdf'][index],
    period_start: '2030-01-01', period_end: '2030-03-31', uploaded_at: '2030-04-01T00:00:00Z', size_bytes: 140,
  }))
  const { page, seen } = await openPortal(t, {
    role: 'firm_partner_owner', engagements: [engagement], referenceTypes, documentTypes: referenceTypes,
    scopedRecords: { [engagement.id]: { documents, requestRecipients: [entity] } },
  })
  const route = '/?workspace=' + workspace.id
  await page.goto(origin + route + '&view=clients')
  await page.getByRole('button', { name: /nssf-q1\.pdf/i }).waitFor()
  await page.getByLabel('Compliance area').selectOption('Tax and KRA')
  await page.getByLabel('Reference document type').selectOption(referenceTypes[0].id)
  await page.getByRole('button', { name: /vat-q1\.pdf/i }).waitFor()
  assert.equal(await page.getByRole('button', { name: /nssf-q1\.pdf/i }).count(), 0)

  await page.goto(origin + route + '&view=documents&engagement=' + engagement.id)
  await page.getByRole('button', { name: 'New file group' }).click()
  await page.getByLabel('Group name').fill('Q1 tax filings to KRA')
  await page.getByRole('checkbox', { name: 'vat-q1.pdf', exact: true }).check()
  await page.getByRole('checkbox', { name: 'nssf-q1.pdf', exact: true }).check()
  await page.getByRole('button', { name: 'Save group' }).click()
  await page.getByRole('button', { name: 'Edit group' }).waitFor()
  assert.deepEqual(seen.documentChanges[0].input.version_ids, documents.map((item) => item.version_id))

  await page.goto(origin + route + '&view=tasks')
  await page.getByRole('button', { name: 'New schedule' }).click()
  await page.getByLabel('Schedule name').fill('Quarterly records')
  await page.getByLabel('First due date').fill('2030-04-20')
  await page.getByLabel('Frequency').selectOption('3')
  await page.getByLabel('Client instructions').fill('Send the matching record for this period.')
  for (const type of referenceTypes) await page.getByRole('checkbox', { name: type.name, exact: true }).check()
  await page.getByRole('button', { name: 'Save schedule' }).click()
  await page.getByRole('button', { name: 'Pause', exact: true }).click()
  await page.getByRole('button', { name: 'Resume', exact: true }).waitFor()
  assert.deepEqual(seen.documentChanges[1].input.type_ids, referenceTypes.map((item) => item.id))
  assert.equal(seen.documentChanges[1].input.cadence_months, '3')
  assert.equal(seen.documentChanges[2].operation, 'pause_schedule')
})

test('the platform administrator can open the dashboard and settings', async (t) => {
  const { page, seen } = await openPortal(t, {
    platformAdmin: true,
    documentTypeSettings: [{ id: 'vat-return', name: 'VAT Return', reference_section: 'Tax and KRA', is_active: true }],
  })
  await page.goto(origin + '/admin')
  await page.getByRole('heading', { name: 'Admin dashboard' }).waitFor()
  await page.getByRole('heading', { name: 'Create a partner' }).waitFor()
  const settings = page.getByRole('link', { name: 'Admin settings' })
  await settings.click()
  await page.getByRole('heading', { name: 'Admin settings' }).waitFor()
  await page.getByRole('heading', { name: 'Access management' }).waitFor()
  await page.getByRole('heading', { name: 'User management' }).waitFor()
  await page.getByRole('button', { name: 'Deactivate VAT Return' }).click()
  await page.getByRole('button', { name: 'Activate VAT Return', exact: true }).click()
  await page.getByRole('button', { name: 'Deactivate VAT Return' }).waitFor()
  assert.ok(seen.adminReads >= 2)
})

test('an administrator can add an organization user and get a setup link without email', async (t) => {
  const { page } = await openPortal(t, { platformAdmin: true })
  const setupUrl = 'https://example.com/change-password#token_hash=' + 'b'.repeat(64) + '&type=recovery'
  let change
  const organisations = [{ id: workspace.id, kind: 'client', name: workspace.name }]
  await page.route('**/api/portal/access-admin', async (route) => {
    if (route.request().method() === 'POST') {
      change = route.request().postDataJSON()
      return route.fulfill({ json: { setup_delivery: 'link', setup_url: setupUrl } })
    }
    return route.fulfill({ json: { organisations, memberships: [], audit: [] } })
  })
  await page.goto(origin + '/admin/settings')
  await page.getByRole('heading', { name: 'Access management' }).waitFor()
  await page.getByLabel('Work email').fill('new@example.test')
  await page.locator('select[name="organisation_id"]').selectOption(workspace.id)
  await page.locator('select[name="role"]').selectOption('client_accountant')
  await page.getByRole('button', { name: 'Add user', exact: true }).click()
  await page.getByRole('heading', { name: 'Password setup link' }).waitFor()
  assert.equal(await page.getByRole('textbox', { name: 'Password setup link' }).inputValue(), setupUrl)
  assert.deepEqual(change, { operation: 'add_user', input: {
    email: 'new@example.test', organisation_id: workspace.id, role: 'client_accountant', email_setup_link: false,
  } })
})

test('a platform administrator can save, reload, and remove branding', async (t) => {
  const { page } = await openPortal(t, { platformAdmin: true })
  const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGMQWcHwHwADTAG8a7dw4AAAAABJRU5ErkJggg=='
  let branding = defaultBranding
  await page.route('**/api/portal/platform-branding', (route) => {
    if (route.request().method() === 'PUT') {
      const input = route.request().postDataJSON()
      assert.equal(input.revision, branding.revision)
      branding = { ...input, revision: branding.revision + 1 }
    }
    return route.fulfill({ json: branding })
  })

  await page.goto(origin + '/admin/settings')
  await page.getByLabel('Platform name').fill('Example Advisory')
  await page.getByLabel('Support email').fill('support@example.test')
  await page.getByLabel('Support phone').fill('+254 700 123 456')
  await page.getByLabel('Platform logo').setInputFiles({ name: 'logo.png', mimeType: 'image/png', buffer: Buffer.from(png, 'base64') })
  await page.getByRole('button', { name: 'Save branding' }).click()
  await page.getByText('Platform branding saved.').waitFor()
  assert.deepEqual(branding, {
    name: 'Example Advisory', logo: 'data:image/png;base64,' + png,
    support_email: 'support@example.test', support_phone: '+254 700 123 456', revision: 1,
  })

  await page.reload()
  await page.getByRole('button', { name: 'Remove logo' }).click()
  assert.equal(await page.getByLabel('Platform name').inputValue(), 'Example Advisory')
  assert.equal(await page.getByLabel('Support email').inputValue(), 'support@example.test')
  assert.equal(await page.getByLabel('Support phone').inputValue(), '+254 700 123 456')
  await page.getByRole('button', { name: 'Save branding' }).click()
  await page.getByText('Platform branding saved.').waitFor()
  assert.equal(branding.logo, null)
})
