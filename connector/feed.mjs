import { createHash } from 'node:crypto'

export const resource = 'https://api.openfeed.au'
export class Failure extends Error {
  constructor(status = 502) { super('Feed unavailable'); this.status = status }
}

export function check(ok, status) {
  if (!ok) throw new Failure(status)
}

function field(value) {
  check(typeof value === 'string' && value.trim().length > 0)
  return value
}

function cents(value) {
  const parts = /^(-?)(\d+)(?:\.(\d{1,2})0*)?$/.exec(field(value))
  check(parts)
  const n = Number(parts[1] + parts[2] + (parts[3] ?? '').padEnd(2, '0'))
  check(Number.isSafeInteger(n))
  return n
}

function day(date) {
  check(Number.isFinite(date.getTime()))
  return date.toLocaleDateString('sv-SE', { timeZone: 'Australia/Sydney' })
}

async function pages(get, path, filters = {}) {
  const rows = []
  for (let offset = 0; offset < 100000;) {
    const url = new URL('/v1/banking/accounts' + path, resource)
    url.search = new URLSearchParams({ ...filters, limit: 1000, offset })
    const { version, meta, links, data } = await get(url)
    check(version === 'V1' && meta?.offset === offset && Array.isArray(data)
      && field(links?.self) && data.length <= 1000)
    rows.push(...data)
    if (links.next == null) return rows
    const next = new URL(field(links.next), url)
    offset += data.length
    // Never forward credentials to a provider-supplied link.
    check(data.length && next.origin === resource && next.pathname === url.pathname
      && next.searchParams.get('offset') === String(offset))
  }
  throw new Failure()
}

export async function snapshot(get, now = new Date()) {
  const to = day(now)
  const from = new Date(Date.parse(to) - 89 * 86400000).toISOString().slice(0, 10)
  const accounts = []
  const ids = new Set()
  for (const account of await pages(get, '')) {
    const { accountId, providerId, providerName } = account
    check(/^[\w~-]+=*$/.test(field(accountId)) && !ids.has(accountId))
    ids.add(accountId)
    const path = '/' + accountId
    const result = await get(new URL('/v1/banking/accounts' + path + '/balance', resource))
    const balance = result?.data
    if (result) check(result.version === 'V1' && balance?.accountId === accountId)
    const rows = balance && balance.currency !== 'AUD' ? []
      : await pages(get, path + '/transactions', { oldestDate: from, newestDate: to })
    const currency = balance ? field(balance.currency) : rows.find(row => row.currency)?.currency ?? 'UNKNOWN'
    const id = createHash('sha256').update(JSON.stringify([field(providerId), accountId])).digest('hex')
    const lastFour = typeof account.maskedNumber === 'string'
      ? /^(?=[0-9 -]*[xX*•#])[0-9xX*•# -]*([0-9]{4})$/.exec(account.maskedNumber.trim())?.[1] : undefined
    const summary = { id, lastFour, name: 'Bank account', bank: field(providerName), currency, from, to }
    if (currency !== 'AUD') {
      accounts.push({ ...summary, transactions: [] })
      continue
    }
    const transactions = []
    const seen = new Set()
    for (const row of rows) {
      check(row.accountId === accountId)
      if (row.status === 'PENDING') continue
      check(row.status === 'POSTED' && row.currency === currency && !seen.has(row.transactionId))
      seen.add(row.transactionId)
      const date = row.transactionDate ?? row.valueDate ?? day(new Date(field(row.postedDateTime ?? row.executionDateTime)))
      check(/^\d{4}-\d{2}-\d{2}$/.test(date) && date >= from && date <= to
        && new Date(date).toISOString().startsWith(date))
      transactions.push({ id: field(row.transactionId), date, description: field(row.description),
        amountMinor: cents(row.amount), status: row.status })
    }
    accounts.push({ ...summary, transactions,
      closingMinor: balance?.currentBalance == null ? undefined : cents(balance.currentBalance) })
  }
  return { accounts }
}
