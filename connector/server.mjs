import { createServer } from 'node:https'
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs'
import { randomBytes, timingSafeEqual } from 'node:crypto'
import { homedir } from 'node:os'
import { join } from 'node:path'
import { openfeed } from './auth.mjs'
import { check, Failure } from './feed.mjs'
import { vault, generate, publicKey } from './vault.mjs'

import { serveLocal, summaries } from './summary.mjs'

export function handler(feed, origin, pairing, local) {
  const expected = Buffer.from('Bearer ' + pairing)
  let busy = false
  return async (req, res) => {
    res.setHeader('Cache-Control', 'no-store')
    res.setHeader('Referrer-Policy', 'no-referrer')
    res.setHeader('Content-Security-Policy', "default-src 'none'; frame-ancestors 'none'")
    res.setHeader('Content-Type', 'text/plain; charset=utf-8')
    let locked = false
    try {
      const url = new URL(req.url, origin)
      check(req.headers.host === url.host && url.origin === origin, 400)
      const route = req.method + ' ' + url.pathname
      const browser = route === 'GET /callback' || route === 'GET /consent-return'
      if (!browser) {
        const key = Buffer.from(req.headers.authorization ?? '')
        check(!req.headers.origin && key.length === expected.length && timingSafeEqual(key, expected), 401)
      }
      check(!busy, 409)
      busy = locked = true
      if (browser) {
        const location = route === 'GET /callback' ? await feed.callback(url) : await feed.consent(url)
        if (location) res.writeHead(303, { Location: location })
        return res.end(location ? '' : 'Connected. Return to Monthly Ledger and tap Sync All.')
      }
      local?.capture()
      let data
      switch (route) {
        case 'POST /connect': data = await feed.connect(); break
        case 'GET /sync': data = await feed.sync(); local?.capture(data); break
        case 'DELETE /connection': await feed.disconnect(); data = {}; break
        default: throw new Failure(404)
      }
      res.setHeader('Content-Type', 'application/json')
      res.end(JSON.stringify(data))
    } catch (error) {
      res.statusCode = error instanceof Failure ? error.status : 502
      res.end('Request failed. Return to Monthly Ledger.')
    } finally {
      if (locked) busy = false
    }
  }
}

async function main() {
  process.umask(0o077)
  const dir = join(homedir(), '.monthly-ledger')
  const path = join(dir, 'vault.bin')
  if (process.argv[2] === 'init') {
    mkdirSync(dir, { mode: 0o700 })
    const state = await generate()
    const key = randomBytes(32)
    writeFileSync(join(dir, 'master'), key)
    writeFileSync(join(dir, 'pairing'), randomBytes(32).toString('base64url'))
    vault(path, key).save(state)
    console.log(JSON.stringify({ keys: [publicKey(state.keys[0])] }))
    return
  }
  const { LEDGER_ORIGIN: origin, OPENFEED_CLIENT_ID: clientId, OPENFEED_APP_ID: appId,
    LEDGER_BIND: bind = '127.0.0.1', LEDGER_MASTER: master } = process.env
  const url = new URL(origin)
  check(url.protocol === 'https:' && origin === url.origin && clientId?.startsWith('app-') && appId && master)
  const pairing = readFileSync(join(dir, 'pairing'), 'utf8')
  check(/^[\w-]{43}$/.test(pairing))
  const storage = vault(path, readFileSync(master))
  const feed = await openfeed({ clientId, appId, origin }, storage)
  const local = process.argv[2] === "local-mcp" ? summaries() : undefined
  const server = createServer({
    key: readFileSync(join(dir, 'tls.key')), cert: readFileSync(join(dir, 'tls.crt')), minVersion: 'TLSv1.2'
  }, handler(feed, origin, pairing, local))
  server.on('error', () => { console.error('Private HTTPS listener unavailable'); process.exitCode = 1 })
  server.listen(Number(url.port || 443), bind, () => { if (local) serveLocal(local) })
}

if (import.meta.main) main().catch(() => { console.error('Check private connector setup'); process.exitCode = 1 })
