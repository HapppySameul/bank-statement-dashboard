# Bank Statement Dashboard — agent workflow

## Development and review workflow

For work on the iOS app (`ios/`) and its shared statement-processing logic:

1. **Coordinator:** The main agent owns requirements, acceptance criteria, implementation plan, integration and final verification. Capture the task-scoped baseline diff before editing; preserve unrelated work already in the checkout.
2. **Delegation:** Use one agent for small, tightly coupled or low-risk changes. For substantial changes, use at most two focused subagents when they materially improve speed or verification. Assign disjoint implementation scopes; reserve a slot for the independent reviewer. Provide only the relevant requirements, files and test commands. Avoid redundant research, duplicate edits and a separate supervisor for the coordinator.
3. **Independent review gate:** For changes affecting statement parsing/import, financial calculations, balances/holdings/reconciliation, transaction categorisation, privacy/security, or data integrity (including deduplication, migration and persistence), require a separate read-only reviewer before declaring completion. For other substantial changes, use independent review when it materially reduces risk. The reviewer must not have implemented the changes under review.
4. **Reviewer brief:** Review the task-scoped diff against the requirements and repository rules. Challenge assumptions; look for incorrect results, regressions, edge cases and missing tests. Report actionable findings in priority order with file/line evidence, reproduction or failing test where feasible, and a recommended fix. If no findings, say so and identify remaining verification gaps. Read only necessary source and fixtures; keep private financial data and credentials local. Do not edit files, commit, publish, or run destructive commands.
5. **Resolve and verify:** The coordinator validates findings, fixes confirmed issues and runs relevant regression tests. Re-review material corrections, using the same independent reviewer where possible. For iOS, run the relevant Swift tests and verify user-facing changes through the applicable simulator UI flow; for financial changes, check reconciliation against trusted source totals and duplicate handling. Keep manual labels and source traceability intact. Never substitute model plausibility for financial reconciliation.
6. **Completion:** Report the actual tests and results, unresolved risks, and any device-only or unavailable checks. Never claim a test passed unless it ran. If independent review is required but unavailable, explicitly report that the review gate is pending; do not call the change fully verified.

## Thread routing and token budget

- Start independent feature, redesign, experiment or unrelated bug work in a fresh Codex thread in this project. Reuse a thread only for a direct continuation or regression where its prior context materially helps.
- Use a short, self-contained brief with relevant files, confirmed decisions, constraints and acceptance criteria. Avoid copying full chat histories or unrelated research. Check for overlapping active edits and preserve existing changes.

## Monthly Ledger delivery

Sam authorizes an automatic in-place upgrade on his paired physical iPhone after each completed Monthly Ledger update. Once the required tests and independent reviews pass, build the verified latest source for that device, verify signing, team and bundle ID against the installed app, install in place, launch and verify. Never uninstall, reset or replace ledger data, weaken signing, or install a stale or failing build. If disconnected or locked, retain the verified build and report the exact blocker. Importing private data still requires user review and confirmation. This does not authorize banking connections or website deployment.
