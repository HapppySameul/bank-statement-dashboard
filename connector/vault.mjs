import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto'
import { readFileSync, writeFileSync, renameSync } from 'node:fs'
import * as oidc from 'openid-client'

export function vault(path, key) {
  return {
    save(state) {
      const iv = randomBytes(12)
      const cipher = createCipheriv('aes-256-gcm', key, iv)
      const encrypted = Buffer.concat([iv, cipher.update(JSON.stringify(state)), cipher.final(), cipher.getAuthTag()])
      const tmp = path + '.' + crypto.randomUUID()
      writeFileSync(tmp, encrypted, { mode: 0o600, flag: 'wx', flush: true })
      renameSync(tmp, path)
    },
    load() {
      const bytes = readFileSync(path)
      const cipher = createDecipheriv('aes-256-gcm', key, bytes.subarray(0, 12))
      cipher.setAuthTag(bytes.subarray(-16))
      return JSON.parse(Buffer.concat([cipher.update(bytes.subarray(12, -16)), cipher.final()]))
    }
  }
}

export async function generate() {
  const keys = []
  for (const kid of ['app', 'proof']) {
    const pair = await oidc.randomDPoPKeyPair('PS256', { extractable: true })
    keys.push({ ...await crypto.subtle.exportKey('jwk', pair.privateKey), kid })
  }
  return { keys }
}

export function publicKey({ n, e, kid }) {
  return { kty: 'RSA', n, e, kid, alg: 'PS256', use: 'sig' }
}

export function importKey(jwk, usage) {
  return crypto.subtle.importKey('jwk', jwk, { name: 'RSA-PSS', hash: 'SHA-256' }, usage === 'verify', [usage])
}
