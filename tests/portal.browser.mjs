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

async function openPortal(t) {
  const page = await browser.newPage()
  t.after(() => page.close())
  const seen = { registrations: [], transfers: [], confirmations: [], storageSettings: [], delivery: [] }
  const root = 'workspaces/' + workspace.id
  const fixtures = new Map([
    ['session', { email: 'owner@example.test', fullName: 'Test Owner', publishableKey: 'sb_publishable_browser_fixture' }],
    ['workspaces', { workspaces: [workspace] }],
    ['access-admin/status', false],
    [root, { ...workspace, entities: [entity], engagements: [] }],
    [root + '/documents', { items: [], has_more: false }],
    [root + '/documents/requests', { requests: [request], entities: [] }],
    [root + '/documents/types', []],
    [root + '/delivery', { entities: [entity], audits: [], tax: [], legacy_paye: [], schedules: [], actions: [], schedule_entities: [] }],
    [root + '/documents/upload-entities', [entity]],
    [root + '/work', {
      today: '2030-04-01', month: '2030-04', items: [], total: 0, days: {},
      counts: { active: 0, completed: 0, overdue: 0, today: 0, upcoming: 0, unscheduled: 0 },
    }],
  ])
  await page.route('**/api/portal/**', async (route) => {
    const path = new URL(route.request().url()).pathname.slice('/api/portal/'.length)
    if (path === root + '/documents/uploads') {
      const upload = route.request().postDataJSON()
      seen.registrations.push(upload)
      return route.fulfill({ json: { version_id: upload.request_id, upload_url: origin + '/fixture-storage/' + upload.request_id } })
    }
    if (path.startsWith(root + '/documents/uploads/') && path.endsWith('/complete')) {
      seen.confirmations.push(path.split('/').at(-2))
      return route.fulfill({ json: {} })
    }
    if (path === root + '/delivery' && route.request().method() === 'POST') {
      const change = route.request().postDataJSON()
      seen.delivery.push(change)
      fixtures.get(path).tax.push({
        ...change.input, entity_name: entity.name, owner: 'Test Owner', status: 'preparing', revision: 0, mine: true,
        can_review: false, amount_due: null, is_nil: false, reconciliation: null, review_note: null,
      })
      return route.fulfill({ json: { id: change.input.id } })
    }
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

test('an old integrations link opens the workspace without exposing storage settings', async (t) => {
  const { page, seen } = await openPortal(t)
  await page.goto(origin + '/?view=integrations&workspace=' + workspace.id)
  await page.getByRole('heading', { name: workspace.name }).waitFor()
  assert.equal(new URL(page.url()).searchParams.get('view'), 'overview')
  assert.equal(await page.getByRole('button', { name: /connected apps|integrations/i }).count(), 0)
  assert.deepEqual(seen.storageSettings, [])
})

test('a rejected file keeps the form editable and sends no part of the batch', async (t) => {
  const { page, seen } = await openPortal(t)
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
  assert.equal(await dialog.count(), 0)
  assert.equal(seen.registrations.length, 1)
  assert.equal(seen.registrations[0].linked_request_id, request.id)
  assert.deepEqual(seen.transfers, [valid.buffer])
  assert.deepEqual(seen.confirmations, [seen.registrations[0].request_id])
})


test('a client opens a shared tax period through the connected web workflow', async (t) => {
  const { page, seen } = await openPortal(t)
  await page.goto(origin + '/?view=tax&workspace=' + workspace.id)
  await page.getByRole('heading', { name: 'Open a tax period' }).waitFor()
  await page.getByLabel('Tax type').selectOption('VAT')
  await page.getByLabel('Period start').fill('2030-04-01')
  await page.getByLabel('Period end').fill('2030-04-30')
  await page.getByLabel('Filing deadline').fill('2030-05-20')
  await page.getByRole('button', { name: 'Open period' }).click()
  await page.getByRole('heading', { name: 'VAT · Test Entity' }).waitFor()
  assert.equal(seen.delivery.length, 1)
  assert.equal(seen.delivery[0].operation, 'tax_create')
  assert.equal(seen.delivery[0].input.entity_id, entity.id)
  assert.equal(seen.delivery[0].input.period_end, '2030-04-30')
  await page.getByRole('button', { name: 'Submit return for review' }).waitFor()
})
