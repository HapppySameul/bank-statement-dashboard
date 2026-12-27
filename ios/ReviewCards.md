# Review categories · Card sessions

## Product requirement

A person with 1,200 pending merchant groups should be able to finish a few groups with one hand, put the phone away and return to the next group. A decision is valuable when it resolves real work. A prediction has no value as a game answer until the person chooses to save a category.

## Interaction design

From **Review categories**, keep offline results, tiers and the Merchant / ABN control. Offer **Manual Review** or **Resume Manual Review** and the conventional list. The main session combines pending expenses in the current grouping. Other transaction types retain individual review in the list.

- Show a slim progress meter and the count of groups left. One raised paper card presents the trading name, size, total and dates. A preview opens a transaction list. Selecting one payment changes the visible scope to one. Conflicting suggestions deserve a visible cue.
- Place six large category tiles below the card, within thumb reach. Use icons, names and a labelled suggestion. An expanded picker has the entire eligible taxonomy. Skip keeps a group pending. Remember is on directly below each eligible merchant card. Turn it off for a one-time choice. State its account and merchant or ABN scope before saving.
- A single tap commits through the grouped review save. Only the successful write advances the card. Show a short count celebration, a consecutive-group count and one-step undo. A partial choice resolves one transaction. A group counts once when its last pending payment leaves the queue. Every ten completed groups or hundred resolved payments earns a small flourish. Skip breaks the run. There is no timer or accuracy reward.
- Results show completed groups, payments resolved, previously missing categories filled and outstanding work. Revisit skipped groups. Undo restores labels, rules, queue and progress together. Pausing and returning to an unchanged report preserves progress and skips. Rebuild membership from the current queue on every open.
- Keep the ledger's dark green and mint palette, serif merchant type and SF Symbols. Use text as well as colour. Respect Dynamic Type, VoiceOver and Reduce Motion. Haptics are subtle. A single optional chime plays after a category saves successfully. Skipping and undo are silent.

## Release checks

Verify atomic save and failure, protected rows, grouping, individual selection, skip, undo, resume, crossing milestones and duplicate taps. Exercise the sample in the simulator at standard and accessibility sizes. Compare source statement amounts, dates, holdings and net worth independently. Verify haptic feel, VoiceOver navigation, the confirmation chime and performance on a physical phone before release.

## Implementation and evidence

The new flow uses the same pending queue and revalidates the complete group at save time. High confidence, already reviewed and non-expense rows stay out of the cards. An ABN can separate businesses with the same trading name. Sorting by ABN can bring different trading names together. The preview keeps the original statement text and lets a person select any individual payment. Remembering future expenses applies only to the displayed accounts and chosen identity. A split never creates a future rule.

[ReviewCards.swift](StatementCore/ReviewCards.swift) ranks category names present in the report and calculates progress using the IDs of verified edits. Suggested choices have a visible label. Mixed suggestions stay separate in the preview. The optional on-device research flow still requires an explicit category tap. Choices, rules and progress share one atomic archive write. During a failed save the screen retains the original queue. Closing a round and reopening it rebuilds the queue from the current report. Individual undo is available for the last decision while the round is open.

A split earns only the number of transactions saved. Group completion and run length increase only after the final payment in the group. The summary counts newly filled categories separately from suggestions a person reviewed. Skips and list edits earn zero. Reduce Motion disables card movement and the animated reward.

### Local QA

- [Native state and integrity tests](StatementCoreTests/ReviewRoundTests.swift) exercise a three-payment split, stale group rejection, persisted skip and resume, 100-payment and ten-group thresholds, undo and retry, ABN alias grouping, opt-in future rules, protected movements and the category allowlist.
- [iOS UI tests](MonthlyLedgerUITests/MonthlyReviewUITests.swift) use simulator-only fictional data. The 22-payment fixture opens an 18-payment card, splits one payment, undoes, approves the full group, skips, returns through Results, revisits skipped groups and checks the summary and final undo. Large text and the confirmation sound control have a separate test.
- In a native optimised Swift smoke test on the development Mac, 2,400 synthetic payments formed 1,200 groups. Saving the first six decisions including a future rule, advancing and encoding the edits took 165–251 ms per decision. The queue fell to 1,194 groups and 12 reviewed transactions were recorded. This timing excludes the phone display, haptics and filesystem write.

## Simulator evidence

The final iPhone simulator run passed all five review and dashboard UI tests. The Swift suite passed all 47 tests. The generic iOS Debug build succeeded with signing disabled. The simulator used fictional purchases. Xcode reported zero available physical iPhones. The following captures are from the UI test attachments.

| Merchant group | Preview and split |
| --- | --- |
| <img src="Tests/ReviewCards/merchant.png" width="300" alt="Woolworths group showing 18 sample payments and six expense categories"> | <img src="Tests/ReviewCards/preview.png" width="300" alt="Payment preview with a separate choice for each payment"> |

| Larger text | Completed session |
| --- | --- |
| <img src="Tests/ReviewCards/large-text.png" width="300" alt="Large text switches the choices to one column"> | <img src="Tests/ReviewCards/results.png" width="300" alt="Completion summary showing 22 payments in 3 groups, with four missing categories filled"> |

The final save resolved three payments. Its brief acknowledgement is visible above the cumulative results in the last capture. Simulator checks cover the sound toggle and large text. A physical pass still needs to check vibration, chime playback, VoiceOver focus order, Reduce Motion and device performance. The card experience has no remote services or purchases of its own. Paid merchant research remains optional.
