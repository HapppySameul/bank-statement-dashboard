#!/bin/bash
# Full release gate or one targeted rerun. Only use an isolated synthetic simulator.
set -euo pipefail
cd "$(dirname "$0")/../.."
device=${1:?Supply the UDID of an isolated LedgerOCR-Synthetic simulator}
shift
xcrun simctl list devices available -j | python3 -c '
import json,sys
devices=[d for group in json.load(sys.stdin)["devices"].values() for d in group]
if not any(d["udid"]==sys.argv[1] and d["name"]=="LedgerOCR-Synthetic" for d in devices):
    sys.exit("Expected the dedicated LedgerOCR-Synthetic simulator")
' "$device"
if (( $# == 0 )); then
  node ios/Tests/statement_coverage.cjs --local
  node ios/Tests/release_observations.cjs --local
  node ios/Tests/display_currency.cjs
  node ios/Tests/wealth.cjs
  set -- CoverageUITests/testOverviewChoices CoverageUITests/testReleaseNavigationAndBalances CoverageUITests/testPartialMonthSelection \
    MonthlyReviewUITests/testOverviewMonthPreviewAndNavigation CoverageUITests/testAccountsGap \
    CoverageUITests/testWealthTimeline CoverageUITests/testInvestmentDashboard \
    CoverageUITests/testManualHolding CoverageUITests/testFirstRunPortfolio \
    CoverageUITests/testManualQuoteConsent CoverageUITests/testListingCoverage BrokerageUITests/testStatementPreview \
    BrokerageUITests/testOverviewOrder BankRecoveryUITests/testRecovery \
    RecapUITests/testExplicitFinishAndUndo CurrencyUITests/testSwitch
fi
selectors=()
for test in "$@"; do selectors+=("-only-testing:MonthlyLedgerUITests/$test"); done
bundle="$(mktemp -d)/Journeys.xcresult"
echo "Synthetic evidence: $bundle"
xcodebuild -quiet -project ios/MonthlyLedger.xcodeproj -scheme MonthlyLedger \
  -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
  -resultBundlePath "$bundle" "${selectors[@]}" test
xcrun xcresulttool get test-results summary --path "$bundle" | python3 -c '
import json,sys
result=json.load(sys.stdin)
print({k:result[k] for k in ("passedTests","failedTests","skippedTests")})
if result["passedTests"]<int(sys.argv[1]) or result["failedTests"] or result["skippedTests"]:
    sys.exit("Incomplete journey suite")
' "$#"
