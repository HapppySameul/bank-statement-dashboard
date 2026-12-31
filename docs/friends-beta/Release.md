# Monthly Ledger · private TestFlight checklist

iPhone, iOS 17+, 0.1.0 (1). Starting point 92ab3c0, same app source as 1332bd4. The only bundle additions are API declarations. Keep the archive, logs, source, debug symbols and build folders private. Only Tester.md and the fictional Synthetic-March.pdf are intended for testers alongside an approved TestFlight invitation.

## Before signing

- [ ] Sam confirms an active [Apple Developer Program membership](https://developer.apple.com/support/compare-memberships/) and reviews any pending agreements. A Personal Team can test locally but cannot distribute through TestFlight.
- [ ] Select the paid team for both targets. Verify ownership of explicit IDs com.bankstatementdashboard.monthlyledger and com.bankstatementdashboard.monthlyledger.share. Register group.com.bankstatementdashboard.monthlyledger and attach to both. If unavailable, resolve ownership before changing IDs. Any replacement needs matching entitlements, Inbox/StatementInbox.swift, provisioning and upgrade testing. Protect the existing phone installation and data. Changing teams can break Keychain or container access.
- [ ] Use automatic signing with authorized profiles and Apple Distribution signing at export (local or cloud). Confirm build number is unused, increment both targets if needed. Confirm CI and Xcode upload eligibility. From a clean checkout with the desktop requirements installed, set TEAM_ID to the paid team and DASHBOARD_PYTHON to the absolute Python executable with Plotly. Run in bash at repo root with a new archive path.

```bash
xcodebuild -project ios/MonthlyLedger.xcodeproj -scheme MonthlyLedger \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$HOME/Desktop/MonthlyLedger-Beta.xcarchive" \
  DEVELOPMENT_TEAM="${TEAM_ID:?paid team required}" CODE_SIGN_STYLE=Automatic \
  DASHBOARD_PYTHON="${DASHBOARD_PYTHON:?Python with Plotly required}" archive
```

- [ ] Resolve provisioning in Xcode if needed. Inspect both signed entitlements, profiles, versions, embedded extension and asset inventory. Generate Organizer privacy report and validate with Apple before distribution. Recheck on a separate clean device with synthetic files, including Share → app handoff, offline launch, persistence, duplicate, locked PDF, authentication denial and cancellation. Check crashes and network traffic. Keep Sam's phone unchanged.

## Draft App Store Connect information

- [ ] Create the private app record after authorization. Name Monthly Ledger, platform iOS, language English, suggested SKU ML-IOS-001, category Finance. Confirm name availability, icon, age rating, rights, support and privacy URLs, feedback email, reviewer contact name, email and phone. Verify the optional non-consumable com.bankstatementdashboard.monthlyledger.merchantresearch and sandbox purchase/restore behavior before offering it. Core testing needs no purchase.
- **Beta description** — Review statements and holdings on iPhone, explore monthly activity and check transaction categories using a fictional ledger.
- **What to test** — Start empty, explore the sample, exit, cancel a PDF import and try the supplied synthetic file twice. Confirm the March closing balance and one copy after reopening. Use only fictional information and text-only feedback.
- **Review notes** — No login or bank connection. Tap Explore sample to generate a statement and view Overview and Accounts. Settings → Exit sample returns to the device ledger. Open Data Input offers Files import. Live rates, research and purchases are optional.
- [ ] After separate approval, use Organizer → Distribute App → App Store Connect with external testing enabled. Complete processing and encryption questions. Create an internal group first, then an external Friends group. Disable automatic notification, submit for TestFlight App Review, then invite approved email addresses only after Sam authorizes sharing. Keep public links off. No App Store release. [Apple external testing](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers)

## Privacy and encryption draft for verification

The app processes selected statements locally. Ledger and dashboard files use iOS complete file protection and are excluded from backup. The extension stages PDFs in the protected shared inbox. Pending copies can remain. Original files and exports remain under the user's or file provider's control. Saved PDF passwords use non-syncing, device-only Keychain storage. Face ID or device authentication manages saved passwords. No account, advertising SDK, developer analytics endpoint or tracking was found in source.

Local reports use bundled HTML, Plotly, reference rates and a nonpersistent web view. Refreshing rates contacts Frankfurter. Reviewing supported manual funds can send a ticker to Betashares. ABN Lookup can receive a selected public ABN. Requests expose network metadata such as IP addresses. StoreKit uses Apple services. Optional AI workflows can place merchant names and ABNs on the clipboard for separate sharing. TestFlight may send diagnostics and feedback to Apple and the developer. Keep financial content out of feedback.

- [ ] Before selecting [privacy answers](https://developer.apple.com/app-store/app-privacy-details/), verify external provider retention, user linkage, diagnostics and support practices. On-device processing alone does not imply collection. Do not claim zero collection without that review. Provide a privacy policy covering retention, deletion, exports, third parties and contact details.
- [ ] Both PrivacyInfo.xcprivacy files declare C617.1 for shared-container file metadata. The app also declares CA92.1 for its own preferences. Tracking is false. Recheck final SDKs and [required reasons](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons).
- [ ] CryptoKit AES-GCM protects local recovery data, SHA-256 fingerprints records, and URLSession uses HTTPS. These appear limited to Apple OS encryption. Confirm bundled dependencies, territories and [export answers](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption) before answering. Apple requires no documentation for OS-only encryption. No exemption flag has been added.
