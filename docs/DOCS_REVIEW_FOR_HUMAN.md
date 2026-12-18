# DOCS_REVIEW_FOR_HUMAN.md: Items Requiring Human Review

## 1. NEEDS_HUMAN: Pricing & Commercial Terms
- **Product Pricing**: Listed across website and marketing docs as `$14.99` USD (Lifetime purchase for up to 5 personal devices). Per strict prompt rules, this was verified as untouched and must be confirmed by the human owner before any storefront publishing.
- **Refund Policy (`web/src/templates/refunds.ts`)**: Left verbatim as 14-day refund window. Needs legal review if international jurisdictions (e.g. EU consumer rights) require tailored terms.
- **Terms of Service (`web/src/templates/terms.ts`)**: Standard software licensing terms. Unaltered.

## 2. NEEDS_HUMAN: Screenshots & Mockups
- **Physical Device Screenshots**: Real hardware testing on MIUI/HyperOS (Redmi Note 11) encountered the Android system security prompt (`INSTALL_FAILED_USER_RESTRICTED: Install canceled by user`), which requires tapping "Install" on the device's physical screen. The human operator should capture updated UI screenshots for multi-device selection and device groups directly on physical devices using `adb exec-out screencap -p`.
- **Windows Desktop Mockups**: Mockup PNGs in `mockups/windows/` show the single-recipient radar. Consider capturing real screenshots of the new multi-select header and action bar on Windows 11.

## 3. Claims Removed / Refined
- **Benchmarked Throughput Numbers**: Removed any hardcoded transfer speed claims (e.g. "85 MB/s") from customer-facing texts. In accordance with the prompt directives, our earlier benchmarks were affected by 2.4 GHz test conditions and qualitative, true phrasing ("sends directly over your local Wi-Fi at native wire speed") has been used instead.

## 4. Code vs. Docs Contradictions or Potential Bugs Observed
- **MIUI/HyperOS USB Install Policy**: Android device `7ad000dc` (Redmi Note 11) blocks silent ADB installation without user interaction. Developer Options -> "Install via USB" must be toggled on by hand on the device.
- **Single-recipient backward compatibility**: Older Beside clients cannot parse multi-peer metadata; however, since each multi-peer stream opens an independent 1:1 TLS 1.3 socket to each recipient, older clients receive transfers normally with zero protocol conflict.
