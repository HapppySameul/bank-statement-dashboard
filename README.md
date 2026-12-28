# Bank Statement Dashboard

This project parses bank statement PDFs from the 31 recognised Australian retail banking brands, reconciles every statement period using the totals available in each statement, categorises transactions with auditable rules, and generates an offline interactive dashboard.

The [Monthly Ledger iPhone prototype](ios/README.md) has its own Xcode project and can build the dashboard on-device from supported bank and brokerage PDFs.

## Folder layout

```
Dashboard.command      macOS/Linux launcher: update, publish, or edit categories
Dashboard.bat          Windows launcher: import statements and rebuild the dashboard
data/                  your private ledger and dashboard (git-ignored)
  inbox/               incoming statement PDFs
  archive/             original PDFs already validated and imported
src/                   the parser, the local editing server and the dashboard page
deploy/                Cloudflare Worker config and security headers
tests/                 tests that run on generated sample statements
```

## Your data stays on your computer

Everything personal lives in `data/`: statement PDFs, the transaction ledger, category rules, the statement password and the generated `index.html`. The whole folder is git-ignored, so the repository only ever holds code, and the Tests workflow fails if any of those files is committed.

To view the dashboard online, publish it to Cloudflare straight from your computer (see [Publishing to Cloudflare](#publishing-to-cloudflare)); nothing is built from GitHub.

## One-time setup

The launchers need Python plus the packages in `requirements.txt`. On macOS or Linux:

```sh
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
```

On Windows:

```bat
python -m venv .venv
.venv\Scripts\python -m pip install -r requirements.txt
```

The launchers use `.venv` when it exists and fall back to the system Python otherwise.

## Run

On macOS, double-click `Dashboard.command` in Finder and pick an option:

1. **Update** imports new statements from `data/`, publishes the dashboard to Cloudflare, and opens it in your browser with editable categories.
2. **Publish** publishes the current dashboard on its own, for example after editing categories.
3. **Edit** opens the current dashboard with editable categories without importing anything.
4. **Import** opens a file picker in Downloads. Select one or more statement PDFs and the launcher copies them into the inbox, validates them, publishes the refreshed dashboard and opens the editor.
5. **Check** compares selected statement PDFs with the validated ledger and previews new transactions and duplicates, without changing the ledger, archive or dashboard.

Keep the Terminal window open while editing categories; changes are saved automatically to `data/bank_transactions.csv` and `data/merchant_categories.json`. Opening `data/index.html` directly in Finder uses the browser's `file://` mode, which cannot write changes back.

Update, Import and publishing runs first sync the code with GitHub, so this Mac always has the latest version. If you changed any code locally, the launcher lists the changes and offers to commit and push them; it then pulls anything new from GitHub (for example changes merged from a pull request) and pushes local commits. `data/` is git-ignored and never synced, and the launcher refuses to commit PDFs, CSVs or `index.html` even if they appear elsewhere. If GitHub cannot be reached, it says so and carries on with the local copy.

From a terminal (macOS or Linux), run the same steps by name:

```sh
./Dashboard.command update    # import, publish, then edit
./Dashboard.command refresh   # import and publish without opening the editor
./Dashboard.command import    # select PDFs in Downloads, then update
./Dashboard.command import "/path/to/statement (1).pdf"
./Dashboard.command check "/path/to/statement.pdf"
./Dashboard.command build     # import and rebuild data/index.html only
./Dashboard.command publish
./Dashboard.command edit
./Dashboard.command sync      # only sync the code with GitHub
```

On Windows, double-click `Dashboard.bat`. It pulls the latest code from GitHub first (it never commits or pushes). It imports new statements from `data\inbox` or `data` and rebuilds `data\index.html`; open that file in a browser to view it.

Each import updates:

- `data/bank_transactions.csv` - validated ledger; new transactions are appended, and dashboard category edits update the relevant row;
- `data/statement_reconciliation.json` - reconciliation results for validated statements;
- `data/statement_import_log.json` - fingerprints of PDFs already handled; and
- `data/index.html` - the offline dashboard generated from the ledger.

The source PDF is never modified.

## Adding the next month's statement

1. Download your statement PDFs from any of the recognised banks or supported investment brokers below.
2. On Mac, double-click Dashboard.command and choose **Import** (option 4), then select all the PDFs at once. Alternatively, drop the files or bank-specific subfolders into `data/inbox/` (or individual files directly into `data/`) and choose **Update**.
3. The launcher identifies each bank, account and period from the PDF contents, validates the statements, compares them against the ledger and updates the dashboard. Original downloads stay where they are. The Terminal displays progress for each file.
4. Successfully imported PDFs and re-downloads of already validated statements move to `data/archive/`. The private `data/import_report.html` report opens with the file-by-file results, including added, already captured, partly added, and needs-attention outcomes. A failed or unrecognised PDF remains in the intake folder while other validated PDFs continue to import.

Names such as `Statement (1).pdf`, `Statement (2).PDF` or repeated names from different downloads are supported. Files are fingerprinted by SHA-256, and copying and archiving automatically avoid filename collisions. A regenerated PDF is also checked against the account's existing statement and transaction content, so the same activity is counted only once. If a statement spans both previously imported dates and new dates, the importer checks the overlapping transaction counts, debit/credit amounts, descriptions and account balances before adding the uncovered dates. Identical legitimate payments remain distinct through their occurrence counts.

The report records the original covered period, masked account, added transaction count, already captured transaction count, archive location and any action needed. `data/import_report.json` holds the same results for future use. The original validated transaction IDs, category edits and amounts are retained. Only ledger-validated activity appears in the dashboard, including during a partially completed bulk import.

Several accounts can share a statement period, including different BOQ or HSBC accounts. Account identifiers are derived from the account number printed on the statement, and the dashboard displays a masked account label. HSBC documents with multiple identified account sections reconcile each section independently. An unidentified historical account is handled conservatively when its statement overlaps a new account.

The validated ledger retains existing transaction IDs and reviewed categories. The first account-aware update attaches account identities to historical transactions using previously validated PDFs where available. For older periods whose PDFs are missing, a sole identified bank account can be used to preserve the existing account history. The original validated transaction amounts are retained.

The CSV, reconciliation file and import log carry validated history, so back them up together. An interrupted import can resume its staged data update on the next run. Archived PDFs remain private under `data/`; re-downloaded files are recognised even after archiving.

### Investment statements

The same Import, Check and Update options support Betashares Direct annual and periodic statements (including quarterly statements) and Interactive Brokers (IBKR) consolidated USD Mark-to-Market (MTM) Summary PDFs. Use the complete original PDF with all account summaries, holdings and transaction or NAV tables. File names and statement dates are discovered from the contents, so new periods and re-downloads can be mixed with bank PDFs.

The importer reconciles the broker's printed closing value against the balance movements and positions, checks Betashares transaction totals, and records each verified account and period in the private import log. New snapshots are shown as **Investment captured** in the import report and in the Net Worth section. A matching snapshot downloaded again is marked **Already captured**. Broker snapshots are historical evidence, and the Investment project's holdings continue to determine the live portfolio valuation. Other IBKR report formats or currencies may require additional layout support.

### What happens when an import fails

The new PDF is unlocked in memory, then checked before anything is appended. If its configured password is missing or incorrect, or it is incompatible, unreconciled, or conflicts with previously validated transactions or balances, the file is recorded as needing attention and stays at its intake location. The bulk launcher continues checking and saving other valid files, while preserving existing ledger rows. Correct or replace that PDF and run the launcher again. The direct Python command retains the strict batch behaviour unless `--bulk` is supplied.

Editing `merchant_categories.json` directly affects future imports. You can also retry previously unmatched categories with the command in Categorisation methodology.

If the window reports `No module named ...`, repeat the one-time setup. If it reports a password error, confirm `data/statement_password.txt` exists and contains the current password. If a statement you expected to import was reported as skipped, or a PDF is rejected as incompatible, confirm that it is a complete statement from a supported bank that matches the requirements below. If a statement does not reconcile, nothing is appended; confirm that the PDF is complete and uses the expected layout before trying again.

## PDF requirements

The importer recognises 31 Australian retail banking brands, including the ten largest banks by household deposits in the October 2026 ranking. Banking brands and their parent institutions can publish different statement designs.

| Validation coverage | Banks and brands |
| --- | --- |
| Existing bank-specific parsers | HSBC, ING, BOQ |
| Reconciled published statement examples | ANZ, CommBank (CBA), Westpac, NAB, Macquarie, Bendigo |
| Adaptive table parser with synthetic bank-format tests | Bankwest, St.George, Bank of Melbourne, BankSA, ubank, Up, ME, Virgin Money, Suncorp, Great Southern Bank, People First Bank, Heritage Bank, People's Choice, Bank Australia, Beyond Bank, Teachers Mutual Bank, P&N Bank, IMB Bank, Newcastle Permanent, Greater Bank, Bank of Sydney, AMP Bank |

The adaptive parser reads each PDF's transaction headings, dates, account details and printed balance summary. It also handles signed amount columns, dates with different Australian formats, a shared end/start date between consecutive statements, and statement tables that print a balance only after a group of transactions. When individual running balances are absent, the independent debit and credit totals are required.

The grouped Up layout requires a single transaction account with zero saver activity. Consolidated documents must identify each account unambiguously. A new bank or statement variant must pass reconciliation before its transactions are added. Credit card and loan statements, image-only scans and masked account numbers require additional processing or format support.

Published layout references used during development include [the 2026 council report containing Westpac and Bendigo statements](https://www.cunderdin.wa.gov.au/council-meetings/ordinary-council-meeting/ordinary-council-meeting-25th-february-2026/20197/documents/attachment-932-bank-statements-january-2026.pdf), [NAB's statement guide](https://www.nab.com.au/content/dam/nabrwd/documents/guides/banking/nab-easy-guide-everyday-banking.pdf), [Macquarie's statement guide](https://www.macquarie.com.au/assets/bfs/applications/business-online/help/how-to-guides/AB-HTG-Access-Statements.pdf) and [ME's sample statement guide](https://www.mebank.com.au/getmedia/79d6fa71-4fcb-4e27-b366-aadd39ef8bae/215804_ETA_Statement-Guide_v6-0.pdf). The bank selection is based on [APRA's register of licensed institutions](https://www.apra.gov.au/registers/list-registered-authorised-deposit-taking-institutions) and [October 2026 household deposit rankings](https://www.savings.com.au/home-loans/who-are-the-biggest-banks-in-australia).

A suitable input must:

- be a complete PDF statement, including every transaction page and the statement totals;
- contain selectable/searchable text, not photographs or scanned page images;
- contain a readable date, transaction description, debit/credit amounts or signed amount, and running balances where the bank prints them;
- include the printed opening and closing balances; HSBC statements must also include printed debit and credit totals, while ING statements are reconciled from opening balance + deposits - withdrawals = closing balance because ING's interim layout does not print transaction totals. the adaptive importer checks all available running balances and printed totals, and requires both independent transaction totals when individual running balances are missing; and
- be either unencrypted or unlockable with the password stored in `data/statement_password.txt`.

Password-protected PDFs are opened directly in memory; the source PDF remains encrypted and is never modified. Keep the password only in `data/statement_password.txt`, never in a file name, the code, or this README.

There is no required statement file name. Each previously unseen PDF in `data/` or `data/inbox/` is checked for a supported bank and statement layout. An unrelated PDF (a receipt or an invoice, for example) is skipped with a `Skipped ...: not a recognised bank statement` message, and the rest of the import carries on. Skipped PDFs are not recorded in the import log, so they are checked again on the next run; move them elsewhere to silence the message. A PDF that looks like a supported statement but cannot be read or reconciled is reported for attention. Bulk imports continue with other valid PDFs, and the unverified file remains in the intake folder.

## Editing categories

Use **Edit** for local changes. The editor reads the existing ledger and displays the current template without updating prices or publishing. Static HTML and hosted reports are read-only. The local transaction dropdown saves immediately. An optional merchant edit also applies to matching unreviewed transactions across accounts. Select individual pending expenses in the review queue to edit just those rows.

**Manual review** groups pending expenses across all accounts by merchant or ABN. Check the accounts before remembering a choice for future expenses. Selecting one payment disables remembering. Pause and resume in the same editor tab, including after a reload. The counts and skips last for the tab session. Undo is available for the latest card or batch before reloading, another save or stopping the editor. Saved labels and rules persist on disk.

**Start AI Review** prepares all recognized public merchant groups together. Unknown, private, previously reviewed and conflicting groups stay local. Check the counts and exact request before copying it to a separate Codex task. Keep the dialog open and paste the entire AI reply, including any commentary or Markdown fences. Only one valid review may match the open batch. The page shows how many groups are pending, held, applied or awaiting a reply. Expand local exclusions to review them manually. Validated recommendations stay in the current tab using session storage when available. Reloading clears pending approvals and invalidates outstanding requests. Copy just the unanswered groups after a partial reply or reload. In Manual review, **AI help** shows the current recommendation or directs you to the public request when eligible. Review the sources and categories. Bulk selection covers sourced, high-confidence, unmixed single payments. Approve eligible repeated payments explicitly or split them in manual review. Confirm to save and use Undo to revert. No future rules are created.

For local regression checks use `PYTHONPATH=src python tests/web_browser.py` with Chrome and Node Playwright installed. It builds a temporary synthetic report and starts a loopback editor. The shared August coverage and rounding checks run with `node ios/Tests/statement_coverage.cjs` and `node ios/Tests/display_currency.cjs`.

The Transaction drill-down headers sort all matching rows before pagination. Click a header again to reverse its order. The Timeframe dropdown offers This month (from the first day through today) and the previous 1, 2, 3, 6, or 12 complete calendar months; changing either date field switches back to a custom range.

## Categorisation methodology

1. Debit and credit columns determine transaction direction.
2. Manual overrides in `merchant_categories.json` have highest priority for purchases, including overrides saved against a canonical merchant name.
3. An explicitly printed, checksum-valid ABN can match a local `abn_overrides` entry.
4. Reviewed merchant aliases and common Australian merchant abbreviations canonicalise known merchants and assign categories. Card references and explicit payment processor prefixes are removed from display names.
5. Bounded, precompiled regular-expression rules classify broader merchant patterns.
6. Unmatched transactions remain `Uncategorised` with `review_status=review`.

The importer builds a merchant index once per update and caches repeated transaction descriptions in memory. Imports run offline. Public business information can be researched using [ABN Lookup](https://abr.business.gov.au/) and merchant websites, then saved to the local category file with an optional `evidence_url`. A merchant alias can also specify a `requires` list of phrases, such as a suburb, when an abbreviated name is ambiguous. An ABN identifies a registered business, so a category still requires evidence of what that business sells.

For a verified business with an ABN, use an `abn_overrides` map with the same fields as a manual override, keyed by the 11-digit ABN. The matcher only uses explicitly labelled ABNs that pass the checksum.

To retry purchases that were previously marked unmatched, run from the project root:

```sh
.venv/bin/python src/bank_statement_dashboard.py --recategorise-unmatched \
  --history-file data/bank_transactions.csv \
  --categories-file data/merchant_categories.json \
  --reconciliation-file data/statement_reconciliation.json \
  --output-html data/index.html
```

This refreshes the local dashboard and retains the amounts, transaction IDs, other quality flags, and manually reviewed categories.

Where a merchant's activity strongly suggests a category but its legal name is opaque, the alias can use a lower confidence and `review_status=review`. This gives the dashboard a useful provisional breakdown without presenting the classification as confirmed.

Automatic results are not written back into the category configuration. Remembered expenses use account-specific `expense_rules`. Legacy ledgers without account IDs can use `manual_overrides`. To review a merchant manually, you can also add an entry under `manual_overrides`:

```json
{
  "some merchant": {
    "canonical_merchant": "Some Merchant",
    "category": "Dining & Takeaway",
    "subcategory": "Restaurant"
  }
}
```

The built-in rules in `CATEGORY_RULES` (in `src/bank_statement_dashboard.py`) only name common chains and generic words. To teach a rule your own local merchants without adding them to the code, list extra patterns under `rule_patterns` in `data/merchant_categories.json`, keyed by the rule id. Patterns for `housing_rent` also stop rent payments being counted as transfers.

```json
{
  "version": 2,
  "rule_patterns": {
    "dining_named_eatery": ["\\blantern lane\\b"],
    "housing_rent": ["\\bacme property\\b"]
  }
}
```

Each CSV row records the categorisation source, rule identifier, confidence, review status, source PDF page, and a stable transaction ID. Identical legitimate purchases are preserved as separate transactions.

## Reconciliation standard

An HSBC statement is marked reconciled only when all three checks pass to the cent:

- extracted debits equal the statement's printed debit total;
- extracted credits equal the statement's printed credit total;
- opening balance + credits - debits equals the printed closing balance.

ING interim statements do not print debit or credit totals, so an ING statement is marked reconciled when opening balance + deposits - withdrawals equals the printed closing balance to the cent.

BOQ and the adaptive statement importer also verify every available printed running balance, compare opening and closing balances, and check printed debit and credit totals. Statements without individual running balances must provide both totals. A disagreement, incomplete numbered statement or unreadable printed total stops the import.

The dashboard exposes reconciliation and category-review status alongside the financial breakdowns.

## Net worth

The Net worth section reads your holdings from the separate Investment project, which must sit next to this folder (`~/Desktop/Investment`). The launcher passes it as `--investment-dir`. Units and their dates come from `portfolio/current_portfolio.json`, so record new trades there. Bank cash comes from the imported statements. If the Investment project's AUD cash record is a hand-kept balance of one of your bank accounts, name that account in the git-ignored `data/net_worth_settings.json`, for example `{"saver_account": "ING"}`. If several BOQ accounts exist, a bank-only setting selects the uniquely named saver account when available. You can also specify the masked account label shown in the dashboard. That account's statements then take priority, and the record is only used for dates after its last imported statement. Without the file, the record is listed as a separate saver.

BOQ shows every incoming payment as `From: ...`, so incoming payments are counted as transfers. To count an employer's payments as salary, add a pattern under `rule_patterns` → `income_salary` in `data/merchant_categories.json`, for example `"income_salary": ["\\bacme pty\\b"]`. That file is git-ignored, so the employer's name stays off GitHub.

Prices and AUD exchange rates are Yahoo daily closes, fetched each time the dashboard is built. Only ticker symbols are sent to Yahoo. The last good prices are kept in `data/price_history.json`, so a build without internet still works and the page says which prices are cached. Yahoo's closes are split-adjusted, and each recorded quantity is scaled by the splits after its own date. That way a split never shows up as a purchase.

Each month's change in net worth is split in two. **Investment returns** are the change in value of the units held, from prices and exchange rates. **Savings** is everything else: income kept after spending. Buying shares only moves money from cash to investments, so it counts as neither. The series starts at the first holdings record, because that record is a snapshot of shares you already held.

## Privacy

`data/` is git-ignored, and so are PDFs, `bank_transactions.csv`, `statement_reconciliation.json`, `statement_import_log.json`, `merchant_categories.json`, `statement_password.txt` and `index.html` anywhere else in the folder. The Tests workflow fails if any of them is ever added to the repository.

Personal details are also kept out of commits. List them (names, account numbers, address, employer, holdings), one per line, in the git-ignored `data/private_terms.txt`. Each run of `Dashboard.command` installs git hooks that run `src/privacy_check.py` and stop any commit whose changes, file names or message contain one of them. The hooks print only the first two characters of a match.

`index.html` embeds every transaction so that it works offline, so it is published to Cloudflare from your computer rather than through git.

### Publishing to Cloudflare

**Publish** (also run automatically by **Update** and **Import**) copies `data/index.html` and `deploy/_headers` into an otherwise empty `deploy/site/` folder and uploads only that folder with [Wrangler](https://developers.cloudflare.com/workers/wrangler/), using the Worker defined in `deploy/wrangler.jsonc`.

For unattended dashboard updates, run `./Dashboard.command refresh`. This uses the same import and publication steps as Update, reports a publishing failure with a nonzero exit code, and exits without opening the local editing server. Use it when refreshing the dashboard from an automated script or coding session.

One-time setup:

1. Install [Node.js](https://nodejs.org). The first publish opens a browser to sign in to Cloudflare.
2. Set `name` in `deploy/wrangler.jsonc` to your Worker's name.
3. If the Worker was connected to a GitHub repository for automatic builds, disconnect it (Worker > Settings > Build), otherwise a push would replace the dashboard with a build that has no data.
4. Protect the site with [Cloudflare Access](https://developers.cloudflare.com/cloudflare-one/policies/access/) before publishing real data. Put the policy on the whole hostname (both the `workers.dev` address and any custom domain), and keep its allow list to named email addresses or GitHub accounts rather than a whole email domain.

`deploy/_headers` tells browsers and caches never to store, index, frame or refer the page, and limits the page to talking to its own origin. Keep it identical to `DASHBOARD_SECURITY_HEADERS` in `src/bank_statement_dashboard.py`; a test checks this.

### Local editing server

`src/dashboard_server.py` listens on `127.0.0.1` only and serves nothing but the dashboard. It rejects requests that arrive under any other host name (which blocks DNS-rebinding attacks from websites open in the same browser), and it only accepts category edits sent as JSON from the dashboard's own page, so another website cannot change the ledger while the server is running.

## Tests

Run `python -m pytest -q` from the repository root. The tests in `tests/` use generated sample statements covering all recognised issuers (see `tests/statement_fixtures.py`, `tests/test_retail_statements.py` and `tests/test_bank_profiles.py`) and run anywhere, including on GitHub Actions for every push. No test reads real statements.

## Dashboard sections

The dashboard is generated from `src/dashboard_template.html`; edit that file to change its layout.

- **Overview** - a card layout with the closing balance and a monthly money in vs money out chart, money in, money out and net savings compared with the prior period of the same length (or the same number of calendar months), a money out vs money in bar, short insights, a cost analysis by category, a savings-rate gauge, a recurring payments tracker, a card per bank account with quick actions (export, statement, review queue, filters, print) and the latest transactions.
- **Net worth** - bank cash plus investments in AUD: today's total, a year bridge (net worth at the start of the year, plus savings from income, plus investment returns), month-end net worth, monthly savings against investment returns, and a holdings table. See [Net worth](#net-worth) below.
- **Income statement** - a month-by-month table of income lines, spending by category, net savings and savings rate, with totals and monthly averages. Export CSV downloads it.
- **Spending** - category breakdown against the prior period, monthly spending by category, top merchants, and recurring payments (merchants charged in three or more months, with fixed-amount charges listed first).
- **Accounts & reconciliation** - one card per account, the daily balance of each account and the combined total, a register of every statement period with its opening and closing balances, warnings for statements that do not reconcile or for missing statement periods, net transfers and data-quality counts.
- **Transactions** - the editable drill-down, with an Account column and Export CSV for the filtered rows.

Money in counts income and cashback; money out counts spending net of refunds; transfers are left out of both. Changing a transfer's category in the Transactions table (for example a salary paid by transfer to `Income`, or rent paid by transfer to `Housing & Rent`) makes it count under that category. Print report produces a printable summary without the transaction table. The page follows the system light or dark setting.

The currency picker uses a dated Frankfurter snapshot for 16 currencies. All periods use the same cross rate. After four days the display warns that rates are stale. Run `python src/display_rates.py` to refresh the public table, then reload the local editor. This sends no ledger information. Conversion changes display values only. CSV exports and reconciliation stay in AUD, and original foreign statement amounts keep their currency.

Charts don't zoom or pan. Instead, tapping (or clicking) a chart, a summary figure, an income statement cell, a category or a recurring payment opens a details panel. It shows the totals, a spending-by-category breakdown and the transactions behind that figure, and from there **Filter dashboard** or **Open in Transactions** applies the same filter. On phones the panel slides up from the bottom (the back gesture closes it), the sidebar becomes a bottom navigation bar, active filters show as chips you tap to remove, and transactions are listed as cards with a sort menu. The timeframe and quick search sit in the top bar; the other filters open from **Filters**.
