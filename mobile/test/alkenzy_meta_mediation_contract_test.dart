import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Meta bidding adapter is pinned to the already-integrated GMA 7.x', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('google_mobile_ads: ^7.0.0'));
    expect(pubspec, contains('gma_mediation_meta: 1.5.1'));
    expect(pubspec, isNot(contains('gma_mediation_applovin:')));
  });

  test('Android supports the API 24 minimum required by Meta adapter', () {
    final gradle = File('android-release/app-build.gradle.kts')
        .readAsStringSync();
    expect(gradle, contains('minSdk = maxOf(flutter.minSdkVersion, 24)'));
  });

  test('UMP consent and AdMob SDK initialization remain in order', () {
    final ads = File('lib/features/ads/mobile_ads.dart').readAsStringSync();
    final consent = ads.indexOf('!await _ensureGoogleConsent()');
    final init = ads.indexOf('await gma.MobileAds.instance.initialize()');
    expect(consent, greaterThanOrEqualTo(0));
    expect(init, greaterThan(consent));
    expect(ads, contains('_ownedUnitsEnabled'));
    expect(ads, contains('_mobileInventoryAllowed'));
    expect(ads, contains('!_autoTourMode'));
  });

  test('Meta adapter does not replace owner AdMob IDs or App Open', () {
    final inventory =
        File('lib/features/ads/alkenzy_ad_units.dart').readAsStringSync();
    expect(inventory,
        contains('ca-app-pub-3218037275900725~7401372044'));
    expect(inventory, contains('6129806290')); // App Open remains AdMob.
    expect(inventory, contains('1456680066')); // Rewarded.
    expect(inventory, contains('8818395498')); // Landing banner.
    // Meta Placement IDs are supplied by mediation groups in AdMob, not Dart.
    expect(inventory, isNot(contains('meta_placement_id')));
  });
}
