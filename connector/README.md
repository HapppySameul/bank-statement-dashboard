# Private Openfeed bridge for Monthly Ledger

Single-owner preview. No hosted service, payment API, background daemon, analytics or database of transactions. The paired iPhone requests a fresh snapshot. Only the server contacts the banking API. Never place this folder or its state under a web server, sync drive or shared account.

## Offline verification

Use Node 24.2+ on a supported release. From this directory run `npm ci --ignore-scripts` and `npm test`. Installation contacts the package registry. Tests inject an in-memory provider with disposable keys and temporary encrypted storage. No Openfeed registration, app secrets, bank credentials, payments or consents are needed.

## Live setup after owner approval

Treat all Openfeed registration and consent as live. Review [terms](https://openfeed.au/terms), [pricing](https://openfeed.au/pricing), [production checklist](https://openfeed.au/resources/path-to-production) and [developer instructions](https://openfeed.au/llms-full.txt) before proceeding. Verify private app eligibility and any charges personally.

1. On a dedicated, encrypted, access-controlled Mac or server install dependencies as above. Use a private VPN with a stable hostname, e.g. `ledger.example.internal`, reachable from both the iPhone and Safari. Provision a trusted HTTPS certificate for that hostname. Restrict inbound traffic to the owner’s devices. Never open a public port or enable request/debug logs. Run only one instance under a dedicated unprivileged OS account.
2. Run `node server.mjs init` once. This creates `~/.monthly-ledger` with two independent PS256 keys inside an AES-256-GCM vault, an initial master key and a pairing secret. Only the public app JWKS prints. Move the binary `master` immediately to a separate protected secrets volume, readable only by the service user (0600). Never back up the key with the vault. Put the certificate chain in `~/.monthly-ledger/tls.crt` and protected private key in `~/.monthly-ledger/tls.key` (0600). Keep state outside Git.
3. Personally register a private app in the [developer portal](https://openfeed.au/developers) using `private_key_jwt`, the printed inline JWKS and only `openfeed-au:data:banking:read`. Use the HTTPS origin below with trailing slash for post-logout. OAuth callback is `/callback` via authenticated PAR. Disclosure returns to `/consent-return`. Verify both private redirects are accepted. Distinguish the bare app UUID from the OAuth client ID.
4. Substitute the private interface address, exact HTTPS origin without trailing slash, key path and registration identifiers below. Default binding is loopback. No secrets belong on the command line.

```sh
export LEDGER_BIND=10.0.0.10
export LEDGER_ORIGIN=https://ledger.example.internal:8443
export LEDGER_MASTER=/private/secrets/monthly-ledger/master
export OPENFEED_CLIENT_ID=app-REPLACE
export OPENFEED_APP_ID=REPLACE
node server.mjs
```

5. Enter the exact origin and 43-character value from the private `pairing` file directly in Monthly Ledger. Treat it as full read access. Never send it via chat or URLs. Tap Connect Bank, sign in on Openfeed and personally select eligible AUD accounts and approve sharing. Check institution and account coverage individually. Return to the app and tap Sync All. Future Connect requests amend an existing grant. This implementation requires a refresh token and a confirmed disclosure grant. No token, consent or account coverage has been verified live.
6. Disconnect requests refresh-token revocation before erasing local connector session state. Retry if it fails. Also revoke the disclosure grant in Openfeed and separately end any unwanted bank CDR arrangements. This connector has no grant management scopes. Rotate a lost pairing key by stopping the service, replacing `pairing` with a fresh 32-byte base64url secret (no newline, 0600), and pairing again.

## Data boundaries

[OpenAPI contract](https://openfeed.au/openapi.yaml). The paired client uses POST /connect, GET /sync and DELETE /connection over HTTPS with bearer pairing. Only GET callbacks are unpaired. OAuth uses discovery, PAR, S256 PKCE, state, signed ID token and nonce verification, PS256 DPoP and a separate app assertion key. Only signing keys, subject, grant ID and refresh token persist inside the vault. Sessions serialize. HTTP 409 means retry after the current operation, 401 means check pairing or reconnect, 402 means check credits, 403 means check disclosure, 429 means wait and 502 means upstream or data validation failed.

For matching, the connector returns the bank name, an opaque stable ID and only the last four digits of a recognized masked number. It omits provider display names and the full mask. An absent or unrecognized mask leaves the account in review. Update both the connector and app together.

Sync requests the last 90 Sydney calendar days inclusive, following offsets on both collections. The window is requested coverage, never proof of completeness. Banking transactions may lag by about four hours while current balances can be cached for about 15 minutes. Missing current balance blocks reconciliation of that account. Retry later and compare against the official statement. Non-AUD accounts return only metadata with no transactions or balance. Missing essential transaction data, conflicting currencies, duplicate IDs and invalid pages conservatively stop a snapshot. Use statement fallback for older history, unresolved gaps or unsupported accounts. This bridge cannot verify whether a specific ING, HSBC, BOQ/myBOQ or CBA product supplies complete data.

## Optional local MCP

Only with a trusted, offline local client, run the same configured connector as `node server.mjs local-mcp` instead of the normal service. Use its standard input and output for MCP (2025-06-18). Do not run two instances against one vault. There is no HTTP MCP route. Never attach to a hosted AI client or send the summary to third parties.

After an iPhone sync, the sole tool `feed_summary` takes no arguments. It reads the latest in-memory provider snapshot totals for AUD accounts with a balance. Counts and gross credits/debits in cents include transfers and refunds, even for accounts the iPhone subsequently holds for review. These are provisional provider totals, separate from the reconciled ledger. No descriptions, account names, transaction IDs or individual balances are returned. The tool cannot initiate a fetch or payment. The summary clears on the next authenticated operation or process exit.
