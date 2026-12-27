# iOS product discovery

## Confirmed objective

Build a public, paid iOS app that helps customers consolidate bank statements, using the existing dashboard's capabilities as a starting point. The app should be suitable for distribution through Apple's App Store, following real-device and TestFlight validation.

## Existing product evidence

- The current dashboard has PDF import, reconciliation, duplicate and overlap detection, categorisation, spending and income reporting, and investment snapshots.
- The existing Python test suite passes all 113 tests. Native SwiftUI, PDFKit and StoreKit framework compilation and an iPhone Simulator app launch were verified during development setup.
- An Australian market of existing personal finance and statement-import apps has been identified. Customer willingness to adopt and pay for this specific product remains an open question.

See [the development and release readiness checklist](ios-development-readiness.md) for the verified development environment and distribution prerequisites, and [the glossary](../GLOSSARY.md) for domain terminology.

## Discovery round 1 — decisions

| Decision | Agreed direction |
| --- | --- |
| Business objective | Build an independent subscription business with a first milestone of 100 paying customers. |
| Initial customer | Financially conscious individuals who use multiple bank accounts, potentially with investment accounts, and review or want to review their finances periodically. |
| Core problem | Spending across personal and joint accounts is difficult to total, and tracking net worth requires manual consolidation of cash and investment records. |
| Customer habit | The founder reviews finances once a month, importing bank statements as they arrive. People who already record and reconcile spending daily are outside the initial target segment. |
| Product promise | Minimise the effort required to import financial statements, consolidate transactions and show total monthly spending and net worth history. |
| Demand evidence | The founder uses the existing dashboard monthly and has received expressions of interest from another person. Other customers' adoption and willingness to pay remain untested. |
| Market | International ambition, excluding China. Australia and the United States are initial markets of interest, with users paying from multiple accounts including through Apple Pay. Geographic rollout and parser coverage remain open. |
| Privacy | Statements and financial records are processed and kept on the customer's device. Any eventual cloud feature needs a separate decision and explicit privacy design. |

See [ADR 0001](adr/0001-on-device-statement-processing.md) for the financial data processing boundary.

## Discovery round 2 — decisions

| Decision | Agreed direction |
| --- | --- |
| First release and international coverage | Launch with validated Australian bank coverage. Expand to the United States and other markets after validating their formats. |
| Monthly review | Aim for a review in under two minutes after files are obtained. Support multiple PDF imports and use the iOS share sheet to receive PDFs directly from apps such as Mail and Files. Initial imports are user-initiated. Automatic imports through email or personal AI assistants are future possibilities. |
| Joint accounts | Offer a full-account view and an ownership-adjusted personal view. Users configure their ownership percentage, including 100% for a joint review. |
| Financial account types | Include transaction, savings and credit card statements for spending, plus supported brokerage statement records for investment values. Defer property, mortgages, superannuation and cryptocurrency. |
| Net worth | Track financial assets minus tracked credit card liabilities, with room to expand the supported asset and liability classes later. |
| Transfer handling | Treat credit card repayments as internal transfers. The original credit card purchases count toward spending once. |
| Investment valuation | Prefer daily updates using market-price data where commercially permitted and feasible, with the latest statement-backed valuation as the fallback. The data provider and rules for stale holdings remain open. |
| Demand test | The founder believes ten potential beta testers can be recruited. Recruit during development and measure real use on an import-capable TestFlight build, including a second monthly review. |

See [ADR 0002](adr/0002-full-account-and-ownership-adjusted-reporting.md) for the joint-account reporting model and [the market research](ios-market-research.md) for competing net-worth products and market-data constraints.

## Discovery round 3 — open decisions

| Decision | Recommended starting position |
| --- | --- |
| Supported file formats and coverage | Launch with searchable bank PDFs, including password-protected and multi-page statements for validated formats, and add other formats after the core import flow is proven. |
| Import outcomes | Automatically accept reconciled, non-duplicate records, identify repeat and partial-overlap imports, and isolate failed or uncertain statements for review. |
| Missing statement periods | Show which tracked accounts and dates have data, and mark a monthly summary incomplete when an expected statement has not arrived. |
| Net-worth freshness | Keep the original brokerage holdings snapshot and bank balance dates. Reprice known holdings with permitted daily closes where available and label the updated valuation as an estimate based on the last imported holdings. |
| Partner access and backup | Start with an on-device shared view and explicit report export, plus an encrypted local backup and restore path. Decide cross-device sharing and synchronisation later. |
| Monetisation | Test a complete first monthly review for free and a suggested A$4.99/month or A$39.99/year subscription for continued multi-account reviews. Pricing is a hypothesis and should account for any market-data costs. |
