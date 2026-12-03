# Alkenzy ADV — AdMob Banner Reliability (0.3.40)

## Required publisher setting

For each production AdMob banner ad unit: **AdMob > Apps > Ad units >
[unit] > Advanced settings > Automatic refresh > Google optimized**.
This is a publisher-side setting and cannot be enabled by a Flutter release.

Google's Flutter plugin respects the server refresh setting **only while the
banner is visible**. Do not run an additional app-level timer that reloads
healthy banners. On a native auto-refresh failure, retain the already-loaded
AdWidget and let Google retry according to the server-side policy.

## Failure handling

- While first loading an inline or footer banner, show no empty ad slot.
- On a first-load failure, re-create with bounded backoff:
  60, 120, 240, 480, 900, 900 ... seconds; no parallel requests.
- On failure after a successful load, **retain the existing AdWidget** and
  do not send a competing refresh request.
- Refreshing remote configuration without policy changes must not re-create
  banners. Preserve consent, child protection, emergency stop and authenticated
  session. Never fake a paid ad impression or inject a third-party banner.
- Diagnostic events record placement, time, error code/domain; they contain no
  user IDs, consent payloads or sensitive personal information.

## Acceptance verification

1. Confirm server-side Google optimized refresh on every banner unit.
2. On a physical Android device, test with **test ad units first** and then
   controlled production validation (never click live ads for testing).
3. Keep the landing, dashboard, contracts, customers and suppliers screens
   foreground-visible for 60+ minutes each; verify no duplicate AdWidget,
   unexpected destroy/re-create, app crash or session logout.
4. Test transient offline/online transitions, initial No Fill, native refresh
   failure, background/foreground, layout changes, consent restrictions and
   emergency disable; inspect `[AlkenzyAds]` events.
5. Confirm build/target SDK, production signer certificate, AAB hash and
   GitHub Actions exact-head test results.

**No app code can guarantee 100% paid ad fill.** A blank/hidden banner may be
legitimate when AdMob has no eligible demand or ad serving is limited.

References:
- https://developers.google.com/admob/flutter/banner
- https://support.google.com/admob/answer/3245199

Version governance: WordPress plugin metadata and mobile pubspec both track
0.3.40 for source/CI parity; a signed mobile AAB does **not** deploy or
upgrade the live WordPress plugin. Validate backend compatibility separately.
