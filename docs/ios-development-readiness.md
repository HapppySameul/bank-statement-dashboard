# iOS development and release readiness

The existing dashboard provides bank statement parsing, reconciliation, transaction categorisation and deduplication. The proposed iOS product will need decisions about customer demand, where financial data is processed and stored, and the scope of its first release.

## Verified development environment

| Component | Status |
| --- | --- |
| Xcode | 27.3 installed |
| Swift | 6.4 installed |
| iOS SDK and Simulator runtime | 27.3 installed |
| Native Apple frameworks | SwiftUI, PDFKit, StoreKit, SwiftData and CryptoKit compiled for Simulator |
| iPhone simulator | A temporary SwiftUI app installed and launched successfully |
| Python | 3.13.7 installed; existing `.venv` is healthy |
| Python API development | FastAPI, Uvicorn, multipart parsing and HTTPX2 installed; synthetic upload test passed |
| Dashboard regression tests | All 113 tests passed with local loopback access |
| Git and tooling | Git, GitHub CLI, Homebrew and uv installed |

The active command-line developer directory currently points to the standalone Command Line Tools. Use the full Xcode installation for native development:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -version
xcodebuild -showsdks
xcrun simctl list devices available
```

For optional API development, reproduce the tested Python dependencies using the existing virtual environment:

```sh
uv pip install --python .venv/bin/python -r requirements-api-dev.txt
.venv/bin/python -m pip check
.venv/bin/python -m pytest -q
```

## Engineering workflow

The two skill collections were installed into the Codex user skill directory. The installed versions are recorded here so their guidance can be traced to the upstream sources.

| Collection | Source revision | Skills |
| --- | --- | ---: |
| [Matt Pocock](https://github.com/mattpocock/skills/tree/6634aff3416b6cd9cc6ac825ab68349096ff35eb) | `6634aff3416b6cd9cc6ac825ab68349096ff35eb` | 27 engineering and productivity skills |
| [Pstack](https://github.com/cursor/plugins/tree/6e5454d3122958dd6a90e7299668a37cf2440ec3/pstack) | `6e5454d3122958dd6a90e7299668a37cf2440ec3` | 60 skills |

Use `grill-me` and `grill-with-docs` for product and domain decisions, followed by `to-spec`, `to-tickets` and `tdd` for implementation. Apply Pstack's architecture, regression analysis and verification practices through the available Codex tools. Its original mode and setup instructions target Cursor, so they need host-specific adaptation when invoked in Codex. Matt's `tdd` and `teach` retain their original names. Pstack's versions are available as `pstack-tdd` and `pstack-teach`.

## Recommended first-release architecture

Start with an on-device statement processing and storage design for iPhone. Validate PDFKit against the dashboard's existing synthetic statements and approved anonymised samples. Consider a Python API only for features that need server-side processing or synchronisation, evaluating its privacy and licensing implications first.

The commercial app should preserve the existing reconciliation standard. Every imported statement must reconcile against its available printed totals and balances, overlapping periods must avoid duplicate transactions, and incomplete or unsupported statements must have a clear error state. The verified ledger should use integer minor units or decimal arithmetic.

## Apple distribution setup

- [ ] Enrol or confirm an active [Apple Developer Program membership](https://developer.apple.com/help/account/membership/program-enrollment/). Decide whether the seller will be an individual or legal organisation before enrolling.
- [ ] Add the publishing Apple Account in Xcode and configure signing with a unique bundle identifier. No valid local signing identities were reported during the environment check.
- [ ] Create the app record and test subscription products in [App Store Connect](https://appstoreconnect.apple.com/).
- [ ] Set up a local StoreKit configuration in the Xcode project and verify purchase, renewal, restore, expiry and refund behaviour using [StoreKit Testing](https://developer.apple.com/documentation/xcode/setting-up-storekit-testing-in-xcode).
- [ ] For paid release, the account holder signs the [Paid Apps Agreement](https://developer.apple.com/help/app-store-connect/manage-agreements/sign-and-update-agreements/), supplies required tax information and provides a payout bank account.
- [ ] Archive a signed beta build, upload to App Store Connect, and run internal then external [TestFlight](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/) testing.
- [ ] Complete the app privacy information, privacy policy, review notes and sample-data demonstration mode. Review [App Store Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) against the final functionality and verify any permission requirements for financial services.

## Public release criteria

- Validate the statement formats advertised as supported with representative test data and synthetic fixtures. Keep real customer documents out of source control, logs and test fixtures.
- Test financial accuracy, re-imports, overlapping periods, locked PDFs, failures during import, and data recovery.
- Verify accessibility, iPhone layouts, offline operation, data export, deletion and any configured sync behaviour.
- Resolve the commercial use of PyMuPDF before reusing it in a proprietary app or server service. [PyMuPDF licensing](https://pymupdf.readthedocs.io/en/latest/about.html)
- If deploying a shared API, implement authenticated requests, per-user authorisation, upload and resource limits, encrypted data storage, retention and deletion, backups, monitoring, and rollback. Verify cross-user isolation and the [OWASP API security risks](https://owasp.org/www-project-api-security/).
- Confirm the applicable Australian privacy and financial-services requirements for the final product, including any cloud processing and any advice features.
- Complete StoreKit purchase testing and TestFlight feedback before enabling public availability.
