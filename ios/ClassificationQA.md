# On-device category QA

Open Transactions and choose **Show review queue**. Change a row's category to correct just that payment. Before choosing a category, select the existing matches option to include other unreviewed rows for that merchant, account and type. Select the future expense option to remember an expense category on the same account. Selecting Uncategorised with that option clears the scoped rule. The two checkboxes reset after a successful save. A different selection on one row always takes priority. Automatic decisions and suggestions never create rules.

The raw statement text stays available in the transaction detail and export. Category confidence is a ranking heuristic, not a calibrated probability. A matched transfer requires distinct accounts, the same posting date, opposite signed cents, a shared reference, transfer wording and a unique pair. A repayment or own-account description may independently identify a single leg. Ambiguous credits and possible transfers stay pending. The monthly bank review still counts statement debits and credits. The dashboard excludes pending movements from its income and spending calculations until resolved.

## Grouped review workload

The on-device score prioritises the queue. The high tier requires an automatic assignment, a score from 0.95 through 1, and either a statement rule, a paired transfer or an explicitly saved merchant rule. Imported aliases, category keywords, brand predictions and AI results require confirmation. A manual category stays separate. The benchmark has no independent evidence for 95% accuracy in the high tier.

## Unfamiliar merchants without saved rules

Run `bash ios/Tests/MerchantEvaluation/run.sh` from the project root. The fixture runs on its own. When the local bank CSV is present, the script also scores the reviewed corrections and the earlier merchant-disjoint sample. It pipes descriptions to a temporary Swift executable, uses signed unit amounts, and prints aggregate results. It supplies neither saved rules nor imported aliases to the classifier. The CSV labels are used only for scoring. Use `bash ios/Tests/replay_categories.sh` for the separate opt-in experiment.

The changes index the longest known service name, recognise more Australian issuer and payment processor formats, and match trades on word boundaries, including selected joined endings. For example, the fictional business Dune Airways matches Travel through the word Airways. The engine checks explicitly marked merchant category codes against merchant evidence. Numeric references alone carry no category. The supported code meanings follow the [Visa Merchant Data Standards Manual](https://www.visa.com/vcom-assets/content/dam/VCOM/download/merchants/visa-merchant-data-standards-manual.pdf). Conflicting evidence goes to review. Existing manual decisions and account-scoped rules retain priority, including rules keyed with the older descriptor format.

### Reference and licence audit

The implementation is independently written Swift using Foundation. Ledger's source precedence, confirmed labels and abstention, plus Transtractor's configurable parsing and validation, informed the design. Both upstream projects carry MIT licences. No external implementation code, training data or binaries were incorporated. The existing app uses the Apple SDKs and its existing bundled offline dashboard. The optional experiment used Apple's system Natural Language framework on the Mac. The Swift package has no third-party dependencies.

- [Ledger categorizer](https://github.com/isaacrowntree/ledger/blob/main/etl/categorizer.py), [merchant store](https://github.com/isaacrowntree/ledger/blob/main/etl/merchant_store.py), [licence](https://github.com/isaacrowntree/ledger/blob/main/LICENSE)
- [Transtractor parser](https://github.com/weberdak/transtractor-lib/blob/main/src/parser.rs), [licence](https://github.com/weberdak/transtractor-lib/blob/main/LICENSE)
