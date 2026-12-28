import { createInterface } from 'node:readline'

// This module has no filesystem, token or network access. Nothing survives exit.
export function summaries() {
  let latest
  const tool = {
    name: 'feed_summary',
    description: 'Last successful provider fetch only. Gross posted AUD movement includes transfers and refunds. Unreconciled, may be incomplete. Not an income or spending report.',
    inputSchema: { type: 'object', properties: {}, additionalProperties: false },
    annotations: { readOnlyHint: true, openWorldHint: false, destructiveHint: false }
  }
  function capture(snapshot) {
    latest = undefined
    if (!snapshot) return
    let credits = 0n, debits = 0n, posted = 0
    const eligible = snapshot.accounts.filter(a => a.currency === 'AUD' && a.closingMinor != null)
    for (const account of eligible) {
      for (const row of account.transactions) {
        if (row.status !== 'POSTED') continue
        posted++
        if (row.amountMinor > 0) credits += BigInt(row.amountMinor)
        else debits -= BigInt(row.amountMinor)
      }
    }
    latest = { fetchedAt: new Date().toISOString(), from: eligible[0]?.from, to: eligible[0]?.to,
      includedAccounts: eligible.length, excludedAccounts: snapshot.accounts.length - eligible.length,
      posted, creditCents: credits.toString(), debitCents: debits.toString(), warning: tool.description }
  }

  function request({ jsonrpc, method, params, id }) {
    if (jsonrpc !== '2.0' || !['string', 'number'].includes(typeof id)) return
    const base = { jsonrpc, id }
    switch (method) {
      case 'initialize':
        return { ...base, result: { protocolVersion: '2025-06-18', capabilities: { tools: {} },
          serverInfo: { name: 'monthly-ledger', version: '1.0.0' } } }
      case 'ping': return { ...base, result: {} }
      case 'tools/list': return { ...base, result: { tools: [tool] } }
      case 'tools/call':
        if (params?.name !== tool.name || Object.keys(params.arguments ?? {}).length)
          return { ...base, error: { code: -32602, message: 'Invalid tool or arguments' } }
        return { ...base, result: { content: [{ type: 'text', text: latest ? JSON.stringify(latest) : 'No snapshot. Sync on iPhone first.' }] } }
      default: return { ...base, error: { code: -32601, message: 'Unsupported method' } }
    }
  }
  return { capture, request }
}

export function serveLocal(summary) {
  const lines = createInterface({ input: process.stdin, terminal: false })
  lines.on('line', line => {
    try {
      const response = summary.request(JSON.parse(line))
      if (response) process.stdout.write(JSON.stringify(response) + '\n')
    } catch {
      process.stdout.write('{"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"Invalid request"}}\n')
    }
  })
  lines.on('close', () => process.exit(0))
}
