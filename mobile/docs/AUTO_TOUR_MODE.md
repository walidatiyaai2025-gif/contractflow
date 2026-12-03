# Alkenzy ADV 0.3.41 — opt-in ad-free automatic tour

The profile has an **Automatic tour / الجولة التلقائية** switch.
It is **OFF by default** and remembers the user's explicit choice
locally through Flutter secure storage. When enabled, foreground-only
content rotates every 3 minutes among the authorized Dashboard,
Customers, Contracts, and Profile surfaces, skipping the current tab.
Each newly visible screen mounts normally and silently refreshes its data.

Security and policy constraints:
- All programmatic rotation is **ad-free**. Suppress AdMob placements
  and automatic interstitial/app-open triggers for the entire tour.
- Do not count automated navigation toward interstitial thresholds.
- A tap or manual tab navigation stops the tour.
- Pause timers in background or with another route/dialog opened.
- Never request background wake locks, override OS power management,
  simulate user clicks, or manufacture AdMob impressions.
- The ordinary AdMob Google-optimized banner continues on normal,
  user-initiated screens with its own native refresh policy.

Reason: automated tab reloads whose goal is additional AdMob
impressions may violate Google's invalid-traffic policy.
https://support.google.com/admob/answer/3342054
