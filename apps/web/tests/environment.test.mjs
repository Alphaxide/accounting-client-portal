import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readConnectedEnvironment, readWebEnvironment } from '../lib/environment.mjs'

test('demo starts without provider credentials', () => {
  assert.deepEqual(readWebEnvironment({}), { mode: 'demo', apiBaseUrl: undefined })
})
test('normalizes an HTTPS API prefix and allows local development HTTP', () => {
  assert.equal(readWebEnvironment({ NEXT_PUBLIC_API_BASE_URL: 'https://api.example.com/api/v1/' }).apiBaseUrl, 'https://api.example.com/api/v1')
  assert.equal(readWebEnvironment({ NEXT_PUBLIC_API_BASE_URL: 'http://localhost:8080/api/v1' }).apiBaseUrl, 'http://localhost:8080/api/v1')
})
test('rejects invalid or unsafe public configuration', () => {
  for (const url of ['not-a-url', 'ftp://example.com', 'http://example.com', 'https://user:secret@example.com', 'https://example.com?token=secret', 'https://example.com/#token']) {
    assert.throws(() => readWebEnvironment({ NEXT_PUBLIC_API_BASE_URL: url }))
  }
  assert.throws(() => readWebEnvironment({ NEXT_PUBLIC_APP_MODE: 'unknown' }))
})
test('connected mode requires server endpoints and a publishable key', () => {
  assert.equal(readWebEnvironment({ NEXT_PUBLIC_APP_MODE: 'connected' }).mode, 'connected')
  const config = {
    SUPABASE_URL: 'https://project.supabase.co/',
    SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_test',
    LEDGERLY_API_BASE_URL: 'http://127.0.0.1:8080/api/v1/',
  }
  assert.deepEqual(readConnectedEnvironment(config), {
    supabaseUrl: 'https://project.supabase.co',
    publishableKey: 'sb_publishable_test',
    apiBaseUrl: 'http://127.0.0.1:8080/api/v1',
  })
  assert.throws(() => readConnectedEnvironment({ ...config, SUPABASE_URL: '' }))
  assert.throws(() => readConnectedEnvironment({ ...config, SUPABASE_URL: 'https://project.supabase.co/auth' }))
  assert.throws(() => readConnectedEnvironment({ ...config, SUPABASE_PUBLISHABLE_KEY: 'sb_secret_test' }))
  assert.throws(() => readConnectedEnvironment({ ...config, LEDGERLY_API_BASE_URL: 'http://api.example.com' }))
})
