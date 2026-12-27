#!/bin/bash
# Disposable simulator, fictional attachments only. Run from the repository root.
set -euo pipefail
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
work=$(mktemp -d)
dev=$(xcrun simctl create 'Monthly Ledger PDF import QA' com.apple.CoreSimulator.SimDeviceType.iPhone-17)
cleanup() {
    xcrun simctl shutdown "$dev" || true
    xcrun simctl delete "$dev" || true
    rm -rf "$work"
}
trap cleanup EXIT
xcrun simctl boot "$dev"
host="$work/ShareFixture.app"
mkdir -p "$host"
.venv/bin/python ios/Tests/generate_statement_fixtures.py "$work/fixtures"
cp "$work/fixtures/locked"/{UP,ING}.pdf ios/Tests/ShareHost/Info.plist "$host/"
xcrun --sdk iphonesimulator swiftc -parse-as-library -target "$(uname -m)-apple-ios17.0-simulator" \
    -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" ios/Tests/ShareHost/main.swift -o "$host/ShareFixture"
codesign --sign - "$host"
xcrun simctl bootstatus "$dev" -b
xcrun simctl install "$dev" "$host"
build=(xcodebuild -quiet -project ios/MonthlyLedger.xcodeproj -scheme MonthlyLedger -configuration Debug \
    -destination "id=$dev" -derivedDataPath "$work/Build" CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
    -parallel-testing-enabled NO -only-testing:MonthlyLedgerUITests/PDFHandoffUITests)
# Register the extension before the host presents its share sheet.
"${build[@]}" build-for-testing
xcrun simctl install "$dev" "$work/Build/Build/Products/Debug-iphonesimulator/MonthlyLedger.app"
xcrun simctl launch "$dev" com.bankstatementdashboard.QAShareFixture
"${build[@]}" test-without-building
xcrun xcresulttool get test-results summary --path "$work"/Build/Logs/Test/*.xcresult |
  python3 -c 'import json, sys; result=json.load(sys.stdin); assert result["passedTests"] == 1 and result["skippedTests"] == 0'
