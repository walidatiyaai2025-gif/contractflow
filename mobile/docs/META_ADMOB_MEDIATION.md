# Alkenzy ADV — Google AdMob + Meta Audience Network bidding

## Status and release boundary

This branch integrates the **Meta Audience Network mediation adapter** with the
already-used Google Mobile Ads Flutter SDK. It does **not** activate a Meta
property, create Meta placements, link publisher accounts, publish a store
build, or prove that Meta is filling live ad requests. Those are independent
publisher/CI/device verification steps.

- Android package: `com.safecontracts.safecontracts_mobile`.
- AdMob app ID remains `ca-app-pub-3218037275900725~7401372044`.
- Existing app version `0.3.41+41` remains unchanged in this integration PR.
  Bump to a new build number only with the next authorized signed Play build.
- Source lineage: PR #676, branch `fix/alkenzy-039-banner-config-recovery`.
  Do not merge the older app-less main branch over this accepted source lineage.
- Mediation host: **AdMob**, with **Meta Audience Network as a bidding demand
  source**. No AppLovin mediation account or MAX SDK is required for Meta.
  Existing independent legacy AppLovin provider code is unchanged.
- Plugin pair: `google_mobile_ads: ^7.0.0` +
  `gma_mediation_meta: 1.5.1` (version 1.5.1 explicitly tested for GMA 7.0.0).
  Do not silently upgrade the Meta plugin to 1.7.x: it targets GMA 9.1.
- Minimum Android API: **24**, an intentional increase from 23 to meet the
  Meta integration requirements. Verify Google Play device-coverage impact.
- No Meta Placement ID is embedded in the Flutter app. Placement mapping is
  configured in AdMob's UI and Meta Monetization Manager, not in Dart.
- Application code already obtains UMP consent **before** calling
  `MobileAds.instance.initialize()`; Google's bidding adapters initialize
  via that SDK. Keep that order; do not call a separate Meta ad loader.

## Publisher setup (requires authorized UI access)

1. In [Meta Monetization Manager](https://business.facebook.com/), verify the
   business has **Audience Network** monetization access; being a Meta
   Business-account admin alone does not prove this is enabled.
2. Create or select the **Android** property for the exact package above.
   Select **Google AdMob** as the mediation platform. Configure payout
   information and complete Meta's approvals as required.
3. Create a Meta **Banner** placement, **Interstitial** placement, and
   **Rewarded Video** placement as needed. Record each resulting Placement ID.
   Meta supports *Bidding only*, not Waterfall for this integration.
4. In [AdMob](https://admob.google.com/), configure Meta as a **bidding ad
   source** and link the Meta property/placement IDs. Add it to mediation
   groups for Android ad units of the corresponding format. Keep the
   existing AdMob ad unit IDs. Use separate groups when placement policy or
   audience differs. Do not add Meta to **App Open**: Meta does not support
   App Open mediation.
5. Add Meta to applicable GDPR/European and US states advertising-partner
   settings in AdMob. Verify the actual consent flow transmits valid consent
   to mediated bidders; a UMP consent dialog alone is not proof.
6. Publish and validate the actual `app-ads.txt` for the domain associated
   with the application's Play Store listing. Use the seller records supplied
   by **Meta** and **Google**; never invent Meta seller IDs.
7. In AdMob configure each Banner unit's **Automatic refresh →
   Google optimized**. The existing Flutter widgets must stay mounted for
   server-managed refresh. Do not add independent impression/reload timers.

### Map existing AdMob ad units to mediation groups

The existing Android ad IDs are retained; use them when choosing ad units in
the publisher console. The Meta Placement ID is mapped **in the UI only**.

| Format | App surface | Existing AdMob ad unit suffix |
| --- | --- | --- |
| Banner | Public landing | `/8818395498` |
| Banner | Home financial | `/1295000750` |
| Banner | Home activity | `/2203711564` |
| Banner | Contracts list | `/8512427056` |
| Banner | Contract details | `/3865323776` |
| Banner | Customers list | `/3882916907` |
| Banner | Customer details | `/6979853539` |
| Banner | Suppliers list | `/5666771860` |
| Interstitial | Main | `/4638303214` |
| Interstitial | Reports | `/9633937038` |
| Rewarded | XO game | `/1456680066` |
| App Open | Landing/dashboard | `/6129806290` — **AdMob only** |

These are suffixes of `ca-app-pub-3218037275900725`.

## Verification checklist

- [ ] `flutter pub get` resolves the exact compatible Meta adapter, and the
      Android manifest merge includes the Meta SDK/mediation adapter.
- [ ] `flutter analyze`, targeted tests, and Android APK compilation pass on
      the exact PR head with the same Flutter version used by release CI.
- [ ] Ads still obey child-directed/emergency flags, UMP consent and the
      opt-in auto-tour ad suppression; no automatic navigation is monetized.
- [ ] AdMob **Ad Inspector** lists Meta Audience Network (Bidding) as an
      available adapter and a mediated source. Test by using **single ad
      source testing** with Meta's own test mode and registered test device.
      Google test ad unit IDs by themselves do not validate live Meta
      bidding on the production mediation group.
- [ ] Validate Banner/Interstitial/Rewarded independently on a **real**
      Android device, without tapping production ads.
- [ ] Confirm no login/session regression, banner lifecycle regression,
      app crash, duplicated `AdWidget` or unexpected No Fill loop.
- [ ] Validate the new minimum supported Android version (API 24).
- [ ] New signed Android App Bundle built from final head, signer and
      checksums verified, required repository CI green, Play internal
      testing and physical-device QA completed before any live rollout.
- [ ] Document actual AdMob/Meta publisher configuration and app-ads.txt
      verification; do not claim monetization is live solely from SDK build.

## References

- Google official Flutter guide:
  https://developers.google.com/admob/flutter/mediation/meta
- Google AdMob mediation overview:
  https://developers.google.com/admob/flutter/mediation
- Adapter changelog:
  https://pub.dev/packages/gma_mediation_meta/changelog
- AdMob banner lifecycle:
  `mobile/docs/BANNER_RELIABILITY.md`
