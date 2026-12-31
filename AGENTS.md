# Bank Statement Dashboard — agent workflow

## Product ownership and release planning

- Sam owns product outcomes, examples and priorities. The coordinator owns technical design, backlog, dependencies, implementation, testing, integration and delivery. Ask Sam only for a genuine product trade-off, permission, missing evidence, or a decision that cannot safely be made without him; recommend a concrete option.
- Before coding, translate feedback into observable acceptance criteria and identify shared components and data invariants. Maintain one dependency-ordered backlog; route independent features to fresh threads, reuse relevant interrupted work, and isolate concurrent changes. Prefer cohesive release milestones over piecemeal fixes.
- Reuse navigation, filters, formatting, and financial calculation components across sections. Verify complete user journeys with empty, populated, partial and stale data. Turn each confirmed recurring defect into a behavior regression test or enforceable invariant; verify the original failure and rerun affected checks rather than repeating broad reviews.
- Definition of done: acceptance criteria verified on the running app, required tests/review passed, exact commit recorded, data preserved, and deployment status accurate. A launch is not visual acceptance. Only escalate blockers or decisions to Sam; give concise outcome, evidence and next step.

## Product acceptance before implementation

For a changed user journey, read [the product acceptance loop](docs/product-acceptance.md) before writing code. Restate the outcome, user journey, expected visible result and explicit exclusions to Sam; obtain his confirmation before coding a new scope. Ask only about unresolved decisions that materially change the experience. Read-only diagnosis and planning may precede confirmation. Once approved, implement and test autonomously; re-confirm only material changes to scope. Reproduce the reported failure with representative data, then write a failing end-to-end acceptance case. A green test that encodes the old unwanted behavior is a failed acceptance contract. Do not claim done until the actual user journey passes and its scope/counts reconcile. AI Review changes must also satisfy the [bulk review acceptance contract](docs/ai-review-acceptance.md).

## Development and review workflow

For work on the iOS app (`ios/`) and its shared statement-processing logic:

1. **Coordinator:** The main agent owns requirements, acceptance criteria, implementation plan, integration and final verification. Capture the task-scoped baseline diff before editing; preserve unrelated work already in the checkout.
2. **Delegation:** Use one agent for small, tightly coupled or low-risk changes. For substantial changes, use at most two focused subagents when they materially improve speed or verification. Assign disjoint implementation scopes; reserve a slot for the independent reviewer. Provide only the relevant requirements, files and test commands. Avoid redundant research, duplicate edits and a separate supervisor for the coordinator.
3. **Independent review gate:** For changes affecting statement parsing/import, financial calculations, balances/holdings/reconciliation, transaction categorisation, privacy/security, or data integrity (including deduplication, migration and persistence), require a separate read-only reviewer before declaring completion. For other substantial changes, use independent review when it materially reduces risk. The reviewer must not have implemented the changes under review.
4. **Reviewer brief:** Review the task-scoped diff against the requirements and repository rules. Challenge assumptions; look for incorrect results, regressions, edge cases and missing tests. Report actionable findings in priority order with file/line evidence, reproduction or failing test where feasible, and a recommended fix. If no findings, say so and identify remaining verification gaps. Read only necessary source and fixtures; keep private financial data and credentials local. Do not edit files, commit, publish, or run destructive commands.
5. **Resolve and verify:** The coordinator validates findings, fixes confirmed issues and runs relevant regression tests. Re-review material corrections with the same independent reviewer where possible; avoid duplicating unchanged checks. For iOS, run the relevant Swift tests and verify user-facing changes through the applicable simulator UI flow; for financial changes, check reconciliation against trusted source totals and duplicate handling. Keep manual labels and source traceability intact. Never substitute model plausibility for financial reconciliation.
6. **Completion:** Report the actual tests and results, unresolved risks, and any device-only or unavailable checks. Never claim a test passed unless it ran. If independent review is required but unavailable, explicitly report that the review gate is pending; do not call the change fully verified.

## Thread routing and token budget

- Start independent feature, redesign, experiment or unrelated bug work in a fresh Codex thread in this project. Reuse a thread only for a direct continuation or regression where its prior context materially helps.
- Use a short, self-contained brief with relevant files, confirmed decisions, constraints and acceptance criteria. Avoid copying full chat histories or unrelated research. Check for overlapping active edits and preserve existing changes.

## Monthly Ledger delivery

Sam authorizes an automatic in-place upgrade on his paired physical iPhone after each completed Monthly Ledger update. Once the required tests and independent reviews pass, build the verified latest source for that device, verify signing, team and bundle ID against the installed app, install in place, launch and verify. Never uninstall, reset or replace ledger data, weaken signing, or install a stale or failing build. If disconnected or locked, retain the verified build and report the exact blocker. Importing private data still requires user review and confirmation. This does not authorize banking connections or website deployment.

## Financial screen release gate

Before a financial or navigation release, compare the previous and candidate reports against the same existing local fixture, read-only. Run `node ios/Tests/release_observations.cjs --local` locally and compare account counts, signed activity totals, verified closes and dates, portfolio observations, source currencies, holdings and saved snapshot totals. Inspect discrepancies before release. Never upload private fixtures, amounts, screenshots or generated reports to CI. Use synthetic fixtures in CI. If a fixture or saved snapshot cannot be accessed, record the exact verification gap.

Require a separate read-only cross-screen review. Verify that Overview and Accounts agree for identical cutoffs, partial activity remains visible, stale observations are dated and excluded from current totals, missing FX retains native holdings, and value changes are distinguished from investment returns. Use a phone-sized simulator through the app entry point to exercise Overview, Accounts, Wealth, Data Input, the currently supported import and manual entry paths, and return navigation. Verify Wealth has no input forms. Check the saved snapshot survives navigation with a synthetic example. Keep screenshots of synthetic cases only. Distinguish simulator evidence, signed device installation, process launch and actual physical visual inspection in the release report.

### Adversarial acceptance on the running app

Run affected checks during development. Once per release candidate run the journeys in `ios/Tests/release_journeys.sh <synthetic-simulator-UDID>` on the dedicated LedgerOCR-Synthetic iPhone simulator. Reuse results for the same app and fixture. After corrections pass only affected XCTest selectors after the UDID. Keep the existing Swift, Python and browser gates. No production ledger imports, resets, uploads or real-device test data.

One independent reviewer must operate the candidate via the actual app entry point on the isolated phone-sized simulator. Reuse the existing reviewer and test bundle. Give them the original failure and expected financial invariants. Ask them to try to break the result by changing the cutoff, currency, coverage and navigation order. They must inspect the visible amounts, controls and return paths, including at least one case outside the scripted happy path. A diff, screenshots alone, successful launch or green CI cannot satisfy this gate.

Record **pass**, **fail** or **unverified** with build SHA, fixture, observed evidence and remaining risk for each journey below. Use a short release report, with synthetic screenshots only. Fix P0/P1 failures and rerun affected journeys before claiming beta readiness.

- Overview and Accounts — compare the same dated bank close on both screens and in Wealth, including a BOQ-like two-statement gap. Change dates and currency, return and check the original figures. No future or ambiguous balances.
- Overview — end verified coverage in July. Tap and drag through December, double-tap and use the month picker. Check missing sides, refunds, zero, pending and excluded duplicates. Recorded net must reconcile without claiming savings.
- Wealth — empty, populated and missing FX. Reconcile known total, component dates and native holdings. Change ranges and tap history, broker, allocation and holding details. Separate actual returns from simulated returns.
- Data Input, Review and Settings — exercise the currently supported import and manual entry paths, preview, reject or cancel, review and undo, relaunch and return to Overview. Verify existing records and saved holdings survive. Use synthetic data for any writes.
- Report local read-only comparisons, simulator results, hosted checks, signed physical install, launch and physical visual inspection separately. List private-data and device-only gaps explicitly.
