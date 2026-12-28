# Monthly Ledger

Monthly Ledger is the first native prototype of the bank statement dashboard. It runs on iPhone with iOS 17 or later. The project uses the Xcode 27 JSON project format.

## Run in Xcode

Open `MonthlyLedger.xcodeproj`, select the `MonthlyLedger` scheme and an iPhone Simulator, then press Run. **Explore sample** runs a generated BOQ PDF through the same importer as selected files. Sample records are kept in memory and can be dismissed using **More → Exit sample**.

The Xcode build bundles the desktop's dashboard template and the Plotly JavaScript from the repo's Python virtual environment. Complete the [desktop one-time setup](../README.md#one-time-setup) to install that build dependency. The iPhone runs the dashboard offline and does not require Python.

## Review categories

**Manual Review** opens [Review cards](ReviewCards.md) for eligible pending expenses. Choose Merchant or ABN first. The card shows the size of the group, dates and total. Tap a category to save the displayed selection. Open **Preview & split** to isolate a payment, or **More categories** to search. **List review** keeps the original detailed workflow, including single-row review for credits and protected movements.

**Skip for now** defers the group. **Undo** restores the most recent save and any rule it created during this visit. Finish at any time. The next session can resume from the saved group. The bell controls the brief chime after each successful category save. The session stores progress alongside the report’s protected, on-device category edits. Sample edits last only for the sample session.


Tap **Review categories** above the dashboard. The on-device results cover the selected report across all its accounts and dates. High confidence entries are optional. **Manual Review** combines suggestions and missing categories into one queue. Opening a single tier narrows the queue to that tier.

Choose **Merchant** or **ABN** to group pending expenses. The ABN option joins trading names only when the original text includes a labelled, checksum-valid Australian Business Number. Without one, the app falls back to the merchant. Different valid ABNs stay separate. Credits, refunds, transfers and unidentifiable payees remain individual. Expand a group to check the affected accounts and dates. A category tap saves the shown selection and opens the next group. **Undo** restores the last group and any future rule it created. Use **Only this transaction** for a mixed-use merchant, or **Skip for now** to continue and return later.

**Remember for future expenses** is on by default below each eligible merchant. It applies your category to future expenses for the selected merchant or ABN on the accounts shown. Turn it off for a one-time choice. Selecting a single payment from a group always applies to that payment alone. A previous manual choice for the same merchant and account may be offered for confirmation. Conflicting manual choices disable that shortcut. The sample uses temporary edits. The on-device ledger and desktop snapshot have separate edits.

### AI-assisted Review with Codex

1. Open **Review categories → Start AI Review**. All eligible pending merchant groups are prepared together. Only exact matches to known public business names qualify. Unrecognized, generic, conflicting or previously reviewed groups stay local.
2. Check the counts and **Inspect exact prompt**. It includes public names, labelled checksum-validated ABNs when available, random IDs, standard categories and research instructions.
3. Tap **Confirm and copy to clipboard**. Paste into a separate Codex task on this device with web access. It checks business sites and ABN Lookup using your Codex quota. The app has no API connection or billing for this exchange.
4. Paste the entire AI reply, including any commentary or Markdown fences, and tap **Validate and preview**. The preview lists all received groups, shows who needs individual review and lets you copy just the unanswered groups. You can leave and return on the same dashboard. After restarting the app, copy a fresh request for outstanding replies. Validated recommendations are cached locally under iOS file protection and can be cleared by iOS. Samples stay in memory.
5. Check explanations and copy source URLs to inspect independently. Accept, change or reject suggestions. **Select eligible singles** selects only sourced high-confidence single expenses marked unmixed. Multiple payments require explicit group approval and the same evidence threshold. For mixed groups, use **Manual Review → Preview & split**. **Confirm** saves only your selections and creates no future rules. **Undo batch** is available until you leave the screen.

### Merchant research

Manual categorisation and the grouped queue work without a purchase. **AI help** shows a saved recommendation or a request and paste field for unanswered public groups. Selecting advice focuses one payment. Tap its category to save. Private groups stay local. ABN Lookup opens only when tapped. The link sends a validated public ABN to the register, or opens its home page for a name search. The user can enter business information for the on-device model. The model sees the displayed merchant, optional context and eligible categories. A suggestion needs explicit confirmation before it changes a label.

The paid feature uses a single StoreKit non-consumable. Configure a matching product using the identifier in [MerchantResearchScreen.swift](MonthlyLedger/MerchantResearchScreen.swift). Set the price and storefront availability in App Store Connect. StoreKit supplies the displayed price. A verified entitlement is required for each model request. A compatible iPhone, iOS 26 or later and an available Apple Intelligence model are required. Before release, test purchase, cancellation, pending approval, restore, revocation, model unavailability and ambiguous answers in a sandbox. See [StoreKit entitlements](https://developer.apple.com/documentation/storekit/transaction/currententitlements) and [Apple’s on-device language model](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel).

### Individual edits and desktop imports

In Transactions, tap **Show review queue** to check uncertain entries. Change one category or tick expenses on the current page, choose a group category and tap **Apply to selected expenses**. A group edit only affects selected rows. For an individual payment you can tick the merchant option before choosing a category to update its unreviewed matches on that account. The future checkbox remembers expense choices on this account. To clear a scoped rule, tick the future option and select Uncategorised.

After importing a trusted desktop dashboard and the original PDFs, switch to the on-device ledger. Choose **Import → Copy reviewed categories** and check the proposed count. Only unique statement matches with an explicit manual choice qualify. Existing reviews take priority. This copies only individual categories.

To bring merchant settings over, use **Import → Import merchant rules** on the on-device ledger and select your local `merchant_categories.json`. Choose suggestions only or opt in to eligible alias matches as well. Suggestions show a **Use** button in the review queue. **Remove imported rules** clears the imported library. The app keeps your own corrections and account rules. See [Category QA](ClassificationQA.md) for evaluation and limits.

## Import statements

- Open **Import** on the dashboard. Choose **Import PDFs** to select several statements in Files, or **Import folder** to include PDFs in subfolders. Download any cloud-only files first.
- In Files, select one or more PDFs and choose **Share → Monthly Ledger → Done**. If needed, choose **More** and add Monthly Ledger to your favourites. Open Monthly Ledger to process the queue. A PDF attachment in Mail can use the same Share action.
- **Import results** separates imported files, duplicates and files needing attention. Retry or remove individual pending copies. When reports overlap, one verified statement can cover a shorter one only if they start together, their opening and cut-off balances agree and every transaction in the shorter period matches.
- Tap **Unlock** for a locked file. You can try the password on the rest of the locked batch. **Remember for this account** saves the verified password locally. Open **More → Saved PDF passwords** to manage saved passwords using Face ID, Touch ID or your device passcode. You can update or delete passwords.
- Searchable PDFs work best. Pages with no usable text run through Apple Vision on the device. The app requires all normal checks plus your review of the extracted figures before adding a scan. A low-confidence number or incomplete table can still require the original PDF. The import limit per PDF is 20 MB and 240 pages.

- Australian bank transaction and savings statements use the issuer profiles in [RetailBankProfiles.swift](StatementCore/RetailBankProfiles.swift), plus BOQ, HSBC and ING. HSBC files can contain multiple accounts or periods.
- Brokerage imports cover Betashares Direct account statements and supported Interactive Brokers USD-base MTM Summary and Activity Statement exports with consolidated USD positions.
- The importer checks printed balances, totals and available page numbers before saving. The app skips duplicate imports and rejects overlapping bank activity that it cannot safely combine. The app rejects unrecognised layouts, unsupported currencies and discrepancies. New issuer layouts may need additional validation.

The ledger is stored in the app's protected local storage and excluded from cloud backup. Import uses a local App Group inbox with complete file protection and backup exclusion. The extension copies each attachment while it is available, then atomically publishes that copy. The app removes the queued PDF after a successful save or verified duplicate. PDFs awaiting attention remain in the inbox across restarts until retried or removed. Original documents in Files stay under control of their provider. The saved ledger contains reconciled records and local file fingerprints. Saved PDF passwords use the app’s private, non-synchronising, device-only Keychain while unlocked. The app tries saved entries locally on locked PDFs because account identifiers can be inside the encrypted document. The share extension has no password access. Monthly money in and out are credits and debits from accepted statements, including transfers. The review flags months where the imported periods do not cover every tracked account.

## Full dashboard

Monthly Ledger opens directly on the dashboard once you have imported statements or a desktop snapshot. Use **More → Monthly review** for monthly totals including transfers and statement coverage in the on-device bank ledger. Browse Overview, Net worth, Income statement, Spending, Accounts and reconciliation, and Transactions. They use the same charts, filters, drill-downs and tables as the desktop dashboard. The transaction table saves category edits on the phone. CSV exports and printing use the iOS share and print interfaces.

On the phone, new bank PDFs update monthly spending, transactions and reconciliation. Bank and brokerage PDFs update the statement-date net-worth history and holdings. AUD bank and brokerage balances contribute to the tracked AUD total. IBKR balances and positions appear in USD. To include them in the AUD total, open **More → USD Exchange Rates** in the Dashboard and enter AUD per USD for the relevant statement closing date. The phone uses printed valuations from each account’s latest statement at the report date. Market prices update when you import a newer statement.

Tap **AUD** beside the rate information to change the display currency. The app remembers the choice on this device. It uses a single dated [Frankfurter reference table](https://api.frankfurter.dev/v1/latest) for all dashboard periods, including desktop snapshots. Each AUD amount is multiplied by the selected units per EUR and divided by AUD per EUR. Historical brokerage values still use the closing-date rates described above. A displayed USD equivalent can therefore differ from the original USD statement amount. Partial totals are flagged when closing rates are missing.

The bundled rates work offline. Tap the refresh arrow to request the complete public table without sending financial data or the selected currency. The app retains the last valid table, flags rates older than four UTC days and shows AUD if no valid table is available. Transaction details and native review screens retain original AUD amounts. Source records, reconciliation and CSV exports remain in AUD or their original statement currency.

To see your existing desktop history, move your generated `data/index.html` to a location you can select in Files. In the iPhone Dashboard, choose **Import → Import Desktop Dashboard** and select that file. The file contains private transaction data, so use a transfer method you trust. The app reads the data and draws it with its bundled renderer. Charts, holdings, net-worth history and investment-statement summaries use the values present in the snapshot. Import a refreshed HTML export when you want updated prices or additional desktop imports.

Use the source picker to switch between the on-device ledger and desktop snapshot. Keeping these sources independent prevents previously imported transactions from being counted twice. Category edits and merchant rules are local to the selected source.

## Code map

- `MonthlyLedger/ReviewScreen.swift` contains the optional monthly review.
- `MonthlyLedger/LedgerStore.swift` coordinates file access, batch results and protected local storage.
- `MonthlyLedger/DashboardScreen.swift` opens at launch, manages imports, displays the bundled reports and handles native category editing, exports and printing.
- `StatementCore/DashboardPayload.swift` converts the local ledger or an imported desktop snapshot to the report's data format.
- `StatementCore/StatementImporter.swift` routes PDFs to the bank and brokerage readers, which reconcile amounts in integer cents.
- `StatementCore/StatementValuations.swift` builds the device net-worth report from closing balances.
- `StatementCore/StatementCore.swift` combines reconciled statements into the ledger and computes monthly summaries.

## Test on macOS

From the repository root:

```sh
fixtures=$(mktemp -d)
.venv/bin/python ios/Tests/generate_statement_fixtures.py "$fixtures"
STATEMENT_TEST_FIXTURES="$fixtures" DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path ios
```

The tests use generated statement PDFs. They cover reconciliation, exact-duplicate handling, consolidation of different accounts, saved ledger round-trips and monthly coverage. The desktop Python project can be tested independently with `.venv/bin/python -m pytest -q`.

The archive cross-check reads local source statements and compares the native ledger against the desktop PyMuPDF readers. It uses the desktop password file in place when available. Run the wrapper to keep financial data out of the terminal output. Bank comparisons cover period, opening and closing balances, dates and signed amounts. Brokerage comparisons cover dates, currency, cash, units and market values. The test compares monthly AUD totals in both chronological and reverse order. Use **verified source PDFs** for spot checks because both importers can share assumptions.

```sh
.venv/bin/python ios/Tests/check_archive.py
bash ios/Tests/run_share_test.sh
```

The share test creates a disposable iPhone 17 simulator. A fictional host shares two generated, password-protected PDFs. The test checks that the extension queues both files and that entering the shared password once imports both.

In Xcode, run **Product → Test** on the `MonthlyLedger` scheme to exercise the sample review and the Files picker on an iPhone Simulator.

## Physical iPhone release check

Build the MonthlyLedger scheme with the app and LedgerShare extension signed by the same team. Both targets need the App Group in Config/MonthlyLedger.entitlements. Install over the existing build to preserve its ledger.

1. In Files, select two different PDFs and use Share. Confirm the extension reports both queued. Reopen Monthly Ledger and verify both results. Repeat from Mail with a single attachment.
2. Select a folder containing a subfolder, the same PDF twice, two locked exports and a damaged statement. Correct the first password, remember it and retry it on the remaining locked files. Verify that the good files import once and the failed file stays available for retry.
3. Close and reopen the app. Import a different protected PDF for the same account. Test authentication, update and deletion in Saved passwords. A PDF already imported will skip the password check, so use a fresh export.
4. Compare account dates, printed balances, printed totals, symbols, quantities, native currencies and the AUD total with the source PDFs. Enter closing-date USD rates for the converted total. Reimport the folder in reverse order and verify the same totals. Check a scan carefully before approving the result.

## Private bank sync preview

Bank sync is off by default. Verification used mocked provider responses, generated statements and an iOS simulator only. Openfeed registration, consent and real account access are live operations. No bank coverage or live connection has been verified. See the [private connector setup and consent checklist](../connector/README.md). There is no public server. Keep the pairing key private. The iPhone stores it in device-only Keychain accessible while unlocked. Sign in only on the provider's site. Confirm coverage individually for ING Australia, HSBC Australia, BOQ/myBOQ and Commonwealth Bank. This version accepts AUD bank accounts only.

1. Import a recent verified PDF for each account, ending within the connector's 90-day window. Import older history first. Open **Statements → Bank sync** or **Connect Bank** on an empty ledger.
2. Enter the private HTTPS origin and pairing key. Choose **Connect Bank** and complete personal consent in Safari. Return and tap **Sync All**. Check bank, account, dates and posted rows. Match each account to its correct statement label and confirm. Identical masked labels are blocked. The app offers a match only when one shared account and one verified PDF account have the same supported bank and last four digits. Missing identifiers and visible collisions are held. Check that you shared the intended account, especially when other accounts have the same last four digits outside the shared set. Neither a matching balance nor a masked suffix proves ownership. Use **Cancel match** before confirmation or **Remove unused match** if the link has never written a statement. Then sync again to confirm the correct match. Written and legacy links stay locked even after disconnect to protect labels and prevent double counting. Resolve those conflicts manually before continuing.
3. Future syncs apply eligible mapped accounts independently. Enable refresh to attempt sync about every six hours while the app is active. iOS suspension and a sleeping or unreachable connector delay updates. A successful fetch does not guarantee full coverage. Check the last successful date range, held accounts and missing accounts. Compare against official statements.
4. Only posted movements count. Signed cents flow through existing local classification, transfer pairing and review. Each append must reconcile from the prior closing balance to the provider's current balance. Same-day additions append after existing rows to preserve manual labels. Source page 0 indicates a feed row. Transaction IDs and source mappings stay in the protected ledger. Earlier feed rows outside contiguous PDF coverage are skipped.
5. A mismatch, missing balance, ambiguous PDF overlap, changed ID, changed row or backdated posting can block an account. No automatic deletion or recalculation of historical rows occurs. Retry after bank data catches up. Check the next official statement before proceeding. An overlapping PDF can itself be rejected. Persistent conflicts require manual reconciliation outside this preview. Do not create a second mapping to bypass a hold. ING savings interest can be omitted and HSBC inward NPP detail can be missing. See the [CDR rectification schedule](https://www.cdr.gov.au/for-providers/rectification-schedules/rectification-schedule-active-data-holders-gaps).
6. **Disconnect** requests token revocation. Check sharing directly at Openfeed and the bank as well. Forgetting pairing alone leaves server tokens active. Imported ledger history is retained.

### CSV fallback

Use **Import bank CSV** with a normalized UTF-8 file up to 10 MB, one account, no quoting or embedded commas, signed integer cents and ISO dates. Repeat the same coverage and independently verified closing balance on each line. Keep account and transaction IDs stable across exports. Confirm every CSV import. The third column must contain exactly four account suffix digits, including leading zeros. These are user-supplied identifiers. This normalized format is not a direct Frollo import. Frollo and native bank CSV exports require conversion and verification against the original account. Example synthetic file for a PDF closing at 1000 cents on 31 January:

```csv
account,bank,lastFour,currency,from,to,closingMinor,id,date,description,status,amountMinor
demo,BOQ,1111,AUD,2025-02-01,2025-02-01,750,a,2025-02-01,Coffee,POSTED,-250
```

Simulator verification uses **BankFeedUITests** in a clean, disposable simulator. It seeds a synthetic closing balance, confirms a mapping, syncs twice and opens Accounts to check reconciliation. **BankFeedTests** also covers a generated PDF. Never run fixture launch arguments against a personal ledger.
