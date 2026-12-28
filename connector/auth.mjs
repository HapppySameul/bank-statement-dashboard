import * as oidc from 'openid-client'
import { check, Failure, resource, snapshot } from './feed.mjs'
import { importKey, publicKey } from './vault.mjs'

const issuer = 'https://auth.openfeed.au'
const scope = 'openid offline_access openfeed-au:data:banking:read'

export async function openfeed({ clientId, appId, origin }, storage, transport = fetch) {
  const state = storage.load()
  const [app, proof] = state.keys
  const auth = oidc.PrivateKeyJwt({ key: await importKey(app, 'sign'), kid: app.kid })
  const config = await oidc.discovery(new URL(issuer), clientId,
    { id_token_signed_response_alg: 'PS256' }, auth,
    { [oidc.customFetch]: transport, execute: [oidc.enableNonRepudiationChecks] })
  const options = { DPoP: oidc.getDPoPHandle(config, {
    privateKey: await importKey(proof, 'sign'),
    publicKey: await importKey(publicKey(proof), 'verify')
  }) }
  let pending, consentUntil, access, expires
  function accept(tokens, initial = false) {
    check(tokens.token_type.toLowerCase() === 'dpop')
    const refresh = tokens.refresh_token ?? (!initial && state.refresh)
    const subject = tokens.claims()?.sub ?? (!initial && state.subject)
    check(subject && refresh && (!state.subject || state.subject === subject), 401)
    const grant = tokens.authorization_details?.[0]?.grant_id
    storage.save({ keys: state.keys, refresh, subject, grant })
    Object.assign(state, { refresh, subject, grant })
    access = tokens.access_token
    expires = Date.now() + ((tokens.expires_in ?? 0) - 60) * 1000
  }

  async function renew() {
    check(state.refresh, 401)
    try {
      accept(await oidc.refreshTokenGrant(config, state.refresh, { resource }, options))
    } catch (error) {
      if (error.error === 'invalid_grant') throw new Failure(401)
      throw error
    }
  }

  async function get(url, retry = true) {
    check(state.refresh, 401)
    check(state.grant, 403)
    if (!access || Date.now() >= expires) await renew()
    check(state.grant, 403)
    let response
    try {
      response = await oidc.fetchProtectedResource(config, access, url, 'GET', null,
        new Headers({ accept: 'application/json' }), options)
    } catch (error) {
      if (error instanceof oidc.WWWAuthenticateChallengeError) response = error.response
      else if (url.pathname.endsWith('/balance') && ['TimeoutError', 'TypeError'].includes(error.name)) return null
      else throw error
    }
    if (response.status === 401 && retry) {
      await renew()
      return get(url, false)
    }
    if (response.status === 403) {
      const body = await response.text()
      if (!body && retry) return get(url, false)
      if (!body) throw new Failure()
      const { code } = JSON.parse(body)
      if (code === 'balance_unavailable' && url.pathname.endsWith('/balance')) return null
      if (code === 'disclosure_grant_required') {
        access = undefined
        delete state.grant
        storage.save(state)
      }
      throw new Failure(403)
    }
    if (url.pathname.endsWith('/balance') && response.status >= 500) return null
    check(response.ok, [401, 402, 429].includes(response.status) ? response.status : 502)
    return response.json()
  }

  return {
    async connect() {
      const pkceCodeVerifier = oidc.randomPKCECodeVerifier()
      const expectedState = oidc.randomState(), expectedNonce = oidc.randomNonce()
      const url = await oidc.buildAuthorizationUrlWithPAR(config, {
        scope, resource, response_type: 'code', redirect_uri: origin + '/callback',
        state: expectedState, nonce: expectedNonce, prompt: 'consent',
        code_challenge_method: 'S256', code_challenge: await oidc.calculatePKCECodeChallenge(pkceCodeVerifier),
        ...(state.grant ? { grant_management_action: 'replace', grant_id: state.grant }
          : { grant_management_action: 'create' })
      }, options)
      pending = { checks: { pkceCodeVerifier, expectedNonce, expectedState, idTokenExpected: true },
        until: Date.now() + 600000 }
      return { url: url.href }
    },
    async callback(url) {
      check(pending && pending.until > Date.now()
        && url.searchParams.get('state') === pending.checks.expectedState, 400)
      const { checks } = pending
      pending = undefined
      accept(await oidc.authorizationCodeGrant(config, url, checks, { resource }, options), true)
      if (!state.grant) {
        consentUntil = Date.now() + 600000
        const consent = new URL('https://app.openfeed.au/grants/disclosure')
        consent.search = new URLSearchParams({ appId, redirectUri: origin + '/consent-return' })
        return consent.href
      }
    },
    async consent(url) {
      check(Date.now() < consentUntil && url.searchParams.get('consented') === 'true', 403)
      consentUntil = undefined
      await renew()
      check(state.grant && state.grant === url.searchParams.get('grantId'), 403)
    },
    async disconnect() {
      pending = consentUntil = access = undefined
      if (state.refresh) await oidc.tokenRevocation(config, state.refresh, { token_type_hint: 'refresh_token' })
      storage.save({ keys: state.keys })
      delete state.grant
      delete state.refresh
      delete state.subject
    },
    sync: () => snapshot(get)
  }
}
