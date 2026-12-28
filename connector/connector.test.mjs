import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { randomBytes } from 'node:crypto'
import { snapshot, Failure, resource } from './feed.mjs'
import { openfeed } from './auth.mjs'
import { vault, generate, importKey, publicKey } from './vault.mjs'
import { handler } from './server.mjs'

const account = { accountId: 'demo=', providerName: 'Test Bank', providerId: 'test', displayName: 'Example', maskedNumber: 'XXXX0099' }
const transaction = { accountId: 'demo=', transactionId: 't', status: 'POSTED', amount: '-3.1200',
  description: 'Test', postedDateTime: '2026-06-01T16:00:00Z', currency: 'AUD' }
function page(data, offset = 0, next) {
  return { version: 'V1', meta: { offset }, links: { self: '?offset=' + offset, next }, data }
}

test('paginates accounts and transactions, preserves raw padding and decimal precision', async () => {
  async function get(url) {
    const offset = Number(url.searchParams.get('offset'))
    if (url.pathname.endsWith('/accounts')) return offset ? page([], 1) : page([account], 0, '?offset=1')
    if (url.pathname.endsWith('/balance')) return { version: 'V1',
      data: { accountId: 'demo=', currency: 'AUD', currentBalance: '20.00', availableBalance: '0' } }
    assert.equal(url.pathname, '/v1/banking/accounts/demo=/transactions')
    assert.equal(url.searchParams.get('newestDate'), '2026-06-03')
    return offset ? page([transaction], 1) : page([{ ...transaction, status: 'PENDING' }], 0, '?offset=1')
  }
  const now = new Date('2026-06-03T00:00Z')
  const first = await snapshot(get, now)
  assert.deepEqual(first, await snapshot(get, now))
  assert.equal(first.accounts[0].lastFour, '0099')
  assert.doesNotMatch(JSON.stringify(first), /XXXX|Example/)
  for (const maskedNumber of [null, '12345678', 'XXXX123', 'XXXX12AB']) {
    const held = await snapshot(url => url.pathname.endsWith('/accounts')
      ? page([{ ...account, maskedNumber }]) : get(url), now)
    assert.equal(held.accounts[0].lastFour, undefined)
  }
  assert.equal(first.accounts[0].closingMinor, 2000)
  assert.deepEqual(first.accounts[0].transactions, [
    { id: 't', amountMinor: -312, description: 'Test', status: 'POSTED', date: '2026-06-02' }])
  const mixed = await snapshot(url => {
    if (url.pathname.endsWith('/accounts')) return page([{ ...account, accountId: 'foreign' }, account])
    if (url.pathname.endsWith('/foreign/balance')) return { version: 'V1',
      data: { accountId: 'foreign', currency: 'JPY', currentBalance: '600' } }
    return get(url)
  }, now)
  assert.equal(mixed.accounts[0].currency, 'JPY')
  assert.deepEqual(mixed.accounts[0].transactions, [])
  assert.equal(mixed.accounts[0].closingMinor, undefined)
  assert.deepEqual(mixed.accounts[1], first.accounts[0])
  const unavailable = await snapshot(url => url.pathname.endsWith('/balance') ? null : get(url), now)
  assert.equal(unavailable.accounts[0].closingMinor, undefined)
  for (const override of [{ amount: '3.129' }, { accountId: 'other' }, { currency: 'USD' }, { status: null }]) {
    await assert.rejects(snapshot(url => url.pathname.endsWith('/transactions')
      ? page([{ ...transaction, ...override }]) : get(url), now), Failure)
  }
  for (const next of ['?offset=0', 'https://other.example/?offset=1']) {
    await assert.rejects(snapshot(() => page([account], 0, next)), Failure)
  }
})

const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url')
const decode = (jwt, index = 1) => JSON.parse(Buffer.from(jwt.split('.')[index], 'base64url'))

test('OIDC discovery, PAR, signed ID token, nonce challenge, disclosure, rotation and revoke', async t => {
  const dir = mkdtempSync(tmpdir() + '/ledger-test-')
  t.after(() => rmSync(dir, { recursive: true }))
  const file = dir + '/state'
  const storage = vault(file, randomBytes(32))
  storage.save(await generate())
  const [key] = (await generate()).keys
  const issuer = 'https://auth.openfeed.au'
  const config = { origin: 'https://test.example', clientId: 'app-test', appId: 'test' }
  let par, challenged = false, refreshed = 0, revoked = false, apiStatus = 200
  async function transport(input, init) {
    const url = new URL(input)
    const body = new URLSearchParams(init.body)
    const proof = new Headers(init.headers).get('dpop')
    if (proof) {
      assert.equal(decode(proof, 0).alg, 'PS256')
      assert.equal(decode(proof).htu, url.origin + url.pathname)
    }
    if (init.method === 'POST') {
      assert.equal(decode(body.get('client_assertion')).aud, issuer)
      if (url.pathname !== '/revoke') assert.equal(body.get('resource'), resource)
    }
    switch (url.pathname) {
      case '/.well-known/openid-configuration': return Response.json({
        issuer, authorization_endpoint: issuer + '/auth', token_endpoint: issuer + '/token',
        pushed_authorization_request_endpoint: issuer + '/request', jwks_uri: issuer + '/jwks',
        revocation_endpoint: issuer + '/revoke', id_token_signing_alg_values_supported: ['PS256'] })
      case '/request':
        par = body
        assert.equal(par.get('scope'), 'openid offline_access openfeed-au:data:banking:read')
        assert.equal(par.get('code_challenge_method'), 'S256')
        return Response.json({ request_uri: 'urn:example', expires_in: 60 }, { status: 201 })
      case '/jwks': return Response.json({ keys: [publicKey(key)] })
      case '/token': {
        if (!challenged) {
          challenged = true
          return Response.json({ error: 'use_dpop_nonce' }, { status: 400, headers: { 'DPoP-Nonce': 'challenge' } })
        }
        const tokens = { access_token: 'mock', token_type: 'DPoP', expires_in: 3600 }
        if (body.get('grant_type') === 'refresh_token') {
          assert.equal(body.get('refresh_token'), 'synthetic-refresh-' + refreshed++)
          return Response.json({ ...tokens, refresh_token: 'synthetic-refresh-' + refreshed,
            authorization_details: [{ grant_id: 'granted' }] })
        }
        assert.equal(decode(proof).nonce, 'challenge')
        const iat = Math.floor(Date.now() / 1000)
        const payload = encode({ alg: 'PS256', kid: key.kid }) + '.' + encode({
          sub: 'sample', aud: config.clientId, iss: issuer, nonce: par.get('nonce'), iat, exp: iat + 120 })
        const signature = await crypto.subtle.sign({ name: 'RSA-PSS', saltLength: 32 },
          await importKey(key, 'sign'), Buffer.from(payload))
        return Response.json({ ...tokens, refresh_token: 'synthetic-refresh-0',
          id_token: payload + '.' + Buffer.from(signature).toString('base64url') })
      }
      case '/v1/banking/accounts':
        assert.ok(decode(proof).ath)
        if (apiStatus === 401) {
          apiStatus = 200
          return new Response('', { status: 401, headers: { 'WWW-Authenticate': 'DPoP error="invalid_token"' } })
        }
        return Response.json(apiStatus === 403 ? { code: 'disclosure_grant_required' } : page([]),
          { status: apiStatus })
      case '/revoke':
        assert.equal(body.get('token'), 'synthetic-refresh-3')
        revoked = true
        return new Response('', { status: 200 })
      default: assert.fail('Unexpected request')
    }
  }
  let feed = await openfeed(config, storage, transport)
  const { url } = await feed.connect()
  assert.equal(new URL(url).searchParams.get('request_uri'), 'urn:example')
  const callback = new URL(config.origin + '/callback?code=mock')
  await assert.rejects(feed.callback(callback), Failure)
  callback.searchParams.set('state', par.get('state'))
  assert.equal(new URL(await feed.callback(callback)).searchParams.get('appId'), 'test')
  await assert.rejects(feed.sync(), { status: 403 })
  await feed.consent(new URL(config.origin + '/consent-return?consented=true&grantId=granted'))
  assert.deepEqual(await feed.sync(), { accounts: [] })
  assert.equal(readFileSync(file).includes('synthetic-refresh'), false)
  feed = await openfeed(config, storage, transport)
  assert.deepEqual(await feed.sync(), { accounts: [] })
  apiStatus = 401
  assert.deepEqual(await feed.sync(), { accounts: [] })
  apiStatus = 402
  await assert.rejects(feed.sync(), { status: 402 })
  apiStatus = 403
  await assert.rejects(feed.sync(), { status: 403 })
  assert.equal(storage.load().grant, undefined)
  await feed.disconnect()
  assert.ok(revoked)
  assert.equal(storage.load().refresh, undefined)
  await assert.rejects(feed.sync(), { status: 401 })
})

test('bridge requires pairing, blocks browser origins and sanitizes failures', async () => {
  const serve = handler({ async sync() { throw Error('sensitive') } }, 'https://test.example', 'pair')
  for (const [headers, expected] of [[{}, 401], [{ authorization: 'Bearer pair', origin: 'x' }, 401],
    [{ authorization: 'Bearer pair' }, 502]]) {
    const res = { setHeader() {}, end(body) { assert.ok(!body.includes('sensitive')) } }
    await serve({ method: 'GET', url: '/sync', headers: { host: 'test.example', ...headers } }, res)
    assert.equal(res.statusCode, expected)
  }
})

test('local MCP permits summary only and omits account and row fields', async () => {
  const { summaries } = await import('./summary.mjs')
  const local = summaries()
  const call = (name, args = {}) => local.request({ jsonrpc: '2.0', id: 1, method: 'tools/call',
    params: { name, arguments: args } })
  local.capture({ accounts: [{ name: 'private', currency: 'AUD', closingMinor: 555, transactions: [
    { status: 'POSTED', description: 'private', amountMinor: -125 },
    { status: 'PENDING', amountMinor: 999 }, { status: 'POSTED', amountMinor: 15 }
  ] }] })
  const text = call('feed_summary').result.content[0].text
  assert.doesNotMatch(text, /private|555|999/)
  assert.equal(JSON.parse(text).debitCents, '125')
  assert.equal(JSON.parse(text).creditCents, '15')
  assert.ok(call('pay').error)
  assert.ok(call('feed_summary', { raw: true }).error)
  local.capture()
  assert.match(call('feed_summary').result.content[0].text, /No snapshot/)
})
