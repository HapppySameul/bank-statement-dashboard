# Wealth

Use **As of** for the cutoff and **Filters** for portfolio or broker. Choosing a broker narrows the view to investments. **Reset Wealth** restores all sources and the full timeline. The single range control changes chart history. Spending filters stay with the activity report.

The same-day subtotal includes verified observations for the date shown. A dash means no usable amount. The partial headline sums the latest known balances once per account and shows their date range. It can include earlier closes. For USD statements the validated Frankfurter display table supplies one dated estimate across periods, not historical quotes. Unverified legacy rates remain stored but excluded. A disputed or unverified later statement prevents carrying the older close through that date. Missing conversions leave native values visible. The display currency changes estimates while allocation uses AUD as its common basis.

Use **Data Input → Add holding** to search the local directory by ticker or name. Select the exchange and currency, or enter the exact ticker and exchange for an unlisted security. Review the broker, purchase date, units and unit price or total cost before saving.

The app checks the issuer’s [daily NAV download](https://www.betashares.com.au/fund/australia-200-etf/) for ASX A200, NDQ and QLTY during review. For another ASX fund in AUD, confirm the issuer with the Betashares toggle when entering its ticker. Only the public ticker is requested. This delayed fund value can differ from the traded price. Unavailable quotes leave units and cost visible and contribute no market value. Review saved lots in Add holding. You can archive and restore a previous estimate there.

Use **Data Input → Import brokerage statement** for a searchable IBKR USD mark-to-market summary, Betashares Direct AUD statement or the following UTF-8 positions CSV.

```
Broker,Account,AsOf,Currency,Exchange,Symbol,Units,Price,Value,Cash,Total
IBKR,U1234567,2025-03-31,USD,NYSE ARCA,VOO,2,40.25,80.50,10.00,90.50
```

Use one account, date and currency per file. Repeat the same cash and total on every row. Use IBKR with a U account and USD, or Betashares with a numeric account and AUD. Supply one line per listing with plain decimal values and no quotes or thousands separators. Check the preview against the original statement. Resolve overlapping periods, repeated listings and manual lots from the same broker before saving.

Wealth groups confirmed listings by ticker, exchange and quote currency. Tap a row for broker details. Unresolved listings stay separate. A saved legacy estimate replaces all brokerage statements until a newer statement supersedes it or you archive it. Check coverage before comparing dates.

## Measurement scope

Current allocation weights use captured position values in AUD, excluding cash and unexplained balances. Missing FX or negative holdings disable allocation. Confirm exchange and quote currency for aggregation. Assigning a sleeve or asset type is a user classification. The tool has no verified geographic or sector look-through. Labels, targets and shocks last for this report session. Target gap equals target share of listed value less current value. Scenario change sums value times shock before rounding to cents. These are hypothetical comparisons, with no trades or price forecasts. See the [SEC overview of rebalancing](https://www.investor.gov/introduction-investing/investing-basics/glossary/rebalancing).

The timeline reflects recorded report observations, which can have different coverage. Balance changes include flows, market moves and FX. To measure actual gain, first verify consistent coverage and external deposits and withdrawals, excluding transfers within the measured portfolio. Subtract net external inflows from the valuation change. To compute time-weighted performance, obtain valuations immediately around each external flow and geometrically link the intervening returns. Money-weighted calculations require complete dated flows and a valid solution. See the [GIPS handbook on external cash flows and valuation](https://www.gipsstandards.org/standards/gips-standards-for-firms/gips-standards-handbook-for-firms/). No compliance claim is made.
