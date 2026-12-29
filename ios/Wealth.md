# Wealth

Open **Wealth → Scan screenshots**. Choose one complete screenshot per broker or paste a photo or UTF-8 text. For text tables use tabs or pipes, for example

    Total Value|1000.00
    Ticker|Weight
    EXAMPLE|25%

Review the observed text and image. Check every position, the reporting currency, account scope and date. Enter full values in the account currency. Leave unknown quantities blank. Use current weights only. Confirm the printed basis, either account total or separately reported holdings. Never infer the basis from cash or use target percentages. The draft rounds derived values to cents. Cash and reported market value are independent. Available buying power is not automatically cash. Use one combined valuation or mark each separate account as individual and enter distinct IDs. In version 1 JSON, each separate account needs `"coverage":"individual"` and a distinct `account_id`. Never mix combined totals and components.

AI help copies a generic prompt only. Sharing a redacted screenshot with an AI service is optional and exposes the visible information to that service. Paste the reply to fill blanks, compare each draft with the original, then preview the replacement and confirm. A percentage allocation requires a verified account total before saving.

The report uses the reviewed value for each broker exactly once, plus the listed latest bank balances. Verify dates, rates (AUD per foreign unit), native amounts and any residual. Complete account matching and confirm before saving. An import replaces the complete brokerage estimate. Undo restores the preceding estimate. Statement history stays separate. Sample and desktop previews do not save to the phone ledger.

To exercise photo selection, seed an isolated iPhone 18 Pro simulator named LedgerOCR-Synthetic with sample0.png as its newest photo. The macOS BrokerageScanTests write synthetic PNGs when LEDGER_SYNTHETIC_IMAGES names an existing temporary directory. Use this simulator only for synthetic tests.

## Measurement scope

Current allocation weights use captured position values in AUD, excluding cash and unexplained balances. Missing FX or negative holdings disable allocation. Confirm exchange and quote currency for aggregation. Assigning a common exposure, sleeve or asset type is a user classification. The tool has no verified geographic or sector look-through. Labels, targets and shocks last for this report session. Target gap equals target share of listed value less current value. Scenario change sums value times shock before rounding to cents. These are hypothetical comparisons, with no trades or price forecasts. See the [SEC overview of rebalancing](https://www.investor.gov/introduction-investing/investing-basics/glossary/rebalancing).

The timeline reflects recorded report observations, which can have different coverage. Balance changes include flows, market moves and FX. To measure actual gain, first verify consistent coverage and external deposits and withdrawals, excluding transfers within the measured portfolio. Subtract net external inflows from the valuation change. To compute time-weighted performance, obtain valuations immediately around each external flow and geometrically link the intervening returns. Money-weighted calculations require complete dated flows and a valid solution. See the [GIPS handbook on external cash flows and valuation](https://www.gipsstandards.org/standards/gips-standards-for-firms/gips-standards-handbook-for-firms/). No compliance claim is made.

## Future optional market data

There is no live pricing service. Before enabling a provider, verify licensing for every exchange and public display use. An opt-in adapter should accept only confirmed symbol, exchange and quote currency. Return instrument identity, quote timestamp, currency, provider, price and stale or unavailable status. Keep observations separate from capture date, value and cost. Only revalue confirmed quantities with matching quotes and dated FX. Never send images, account details, balances or quantities.

A hypothetical current-weight backtest would require aligned adjusted returns (or explicitly labelled price-only returns), dated FX, common dates, an explicit rebalancing schedule, measured missing coverage and a same-currency benchmark. Keep any such illustration separate from observed performance.
