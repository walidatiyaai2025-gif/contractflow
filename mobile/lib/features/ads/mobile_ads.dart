import 'dart:async';

import 'package:applovin_max/applovin_max.dart' as max;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart' as gma;

import 'mobile_ads_config.dart';
import 'alkenzy_ad_diagnostics.dart';

final class SafeContractsMobileAds extends ChangeNotifier {
  SafeContractsMobileAds._();

  static final SafeContractsMobileAds instance = SafeContractsMobileAds._();

  MobileAdvertisingConfig _config = const MobileAdvertisingConfig.defaults();
  gma.BannerAd? _adMobBanner;
  bool _adMobBannerLoaded = false;
  bool _consentRequested = false;
  Future<void>? _consentInFlight;
  Future<bool>? _placementsInFlight;
  bool _privacyOptionsRequired = false;
  bool _adMobSdkInitialized = false;
  bool _appLovinSdkInitialized = false;
  String _appLovinInitializedKey = '';
  bool _appLovinBannerActive = false;
  int _generation = 0;
  bool _mobileInventoryAllowed = true;
  bool _autoTourMode = false;
  Timer? _legacyRetryTimer;
  final AlkenzyBannerRetry _legacyRetry = AlkenzyBannerRetry();

  MobileAdProvider get provider => _config.provider;

  // The owner-supplied in-app AdMob inventory is deliberately independent
  // from the WordPress-controlled legacy footer banner/provider settings.
  // A stale/disabled WP ads payload must not silently hide Android app units.
  // Emergency release opt-out: --dart-define=SC_ALKENZY_ADS_ENABLED=false.
  static const bool _ownedUnitsEnabled = bool.fromEnvironment(
    'SC_ALKENZY_ADS_ENABLED',
    defaultValue: true,
  );
  // Production Play builds always use real IDs. Backend test_mode only
  // controls the legacy footer and must not redirect app-owned units to
  // Google test inventory. CI/QA explicitly opts in with this dart-define.
  static const bool _ownedUnitsTestMode = bool.fromEnvironment(
    'SC_ALKENZY_ADS_TEST_MODE',
    defaultValue: false,
  );

  bool get testMode => _ownedUnitsTestMode;
  bool get canUseGooglePlacements =>
      _ownedUnitsEnabled &&
      _mobileInventoryAllowed &&
      !_autoTourMode &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  /// Shared UMP consent + SDK initialization, without touching session state.
  Future<bool> ensureGooglePlacementsReady() async {
    if (!canUseGooglePlacements) return false;
    final existing = _placementsInFlight;
    if (existing != null) return existing;
    final operation = _prepareGooglePlacements();
    _placementsInFlight = operation;
    try {
      return await operation;
    } finally {
      if (identical(_placementsInFlight, operation)) _placementsInFlight = null;
    }
  }

  Future<bool> _prepareGooglePlacements() async {
    try {
      if (!await _ensureGoogleConsent() || !canUseGooglePlacements) {
        return false;
      }
      if (!_adMobSdkInitialized) {
        await gma.MobileAds.instance.initialize();
        _adMobSdkInitialized = true;
      }
      return canUseGooglePlacements;
    } on Object {
      return false; // Advertising is never a reason to sign out or crash.
    }
  }

  gma.BannerAd? get adMobBanner =>
      !_autoTourMode &&
      _config.provider == MobileAdProvider.admob && _adMobBannerLoaded
          ? _adMobBanner
          : null;
  bool get appLovinBannerActive =>
      !_autoTourMode &&
      _config.provider == MobileAdProvider.applovin &&
      _appLovinSdkInitialized &&
      _appLovinBannerActive &&
      _config.canRequestBanner;
  String get appLovinBannerAdUnitId => _config.appLovinBannerAdUnitId;
  bool get privacyOptionsRequired =>
      (canUseGooglePlacements ||
          (_config.enabled && _config.provider == MobileAdProvider.admob)) &&
      _privacyOptionsRequired;

  /// An opt-in, ad-free visual tour must not inflate monetized impressions.
  void setAutoTourMode(bool active) {
    if (_autoTourMode == active) return;
    _autoTourMode = active;
    notifyListeners();
  }

  bool get isAutoTourMode => _autoTourMode;

  Future<void> configure(MobileAdvertisingConfig config) async {
    if (_generation > 0 && _config.sameRuntimeSettings(config)) {
      return;
    }
    _generation++;
    final generation = _generation;
    _legacyRetryTimer?.cancel();
    _legacyRetry.reset();
    _mobileInventoryAllowed = config.allowMobilePlacements;
    _config = config;
    _disposeAdMobBanner();
    _appLovinBannerActive = false;
    notifyListeners();

    if (!config.canRequestBanner || kIsWeb) {
      return;
    }

    // Advertising is auxiliary. Provider/consent SDK failures may hide an ad
    // placement, but must never disrupt the authenticated application.
    try {
      switch (config.provider) {
        case MobileAdProvider.admob:
          await _configureAdMob(config, generation);
        case MobileAdProvider.applovin:
          await _configureAppLovin(config, generation);
      }
    } on Object {
      if (generation != _generation) return;
      _disposeAdMobBanner();
      _appLovinBannerActive = false;
      notifyListeners();
    }
  }

  Future<void> _configureAdMob(
    MobileAdvertisingConfig config,
    int generation,
  ) async {
    final canRequestAds = await ensureGooglePlacementsReady();
    if (generation != _generation ||
        !canRequestAds ||
        !_config.canRequestBanner ||
        _config.provider != MobileAdProvider.admob) {
      return;
    }
    if (generation != _generation ||
        !_config.canRequestBanner ||
        _config.provider != MobileAdProvider.admob) {
      return;
    }

    final adUnitId = _androidAdMobBannerUnitId(config);
    if (adUnitId.isEmpty) {
      return;
    }

    final ad = gma.BannerAd(
      adUnitId: adUnitId,
      request: const gma.AdRequest(),
      size: gma.AdSize.banner,
      listener: gma.BannerAdListener(
        onAdLoaded: (loadedAd) {
          if (generation != _generation || loadedAd != _adMobBanner) {
            loadedAd.dispose();
            return;
          }
          _adMobBannerLoaded = true;
          _legacyRetry.reset();
          _legacyRetryTimer?.cancel();
          AlkenzyAdDiagnostics.record('footer', 'loaded');
          notifyListeners();
        },
        onAdFailedToLoad: (failedAd, error) {
          if (generation != _generation || failedAd != _adMobBanner) {
            failedAd.dispose();
            return;
          }
          if (_adMobBannerLoaded) {
            // SDK-managed AdMob auto-refresh may report No Fill. Preserve
            // the native banner and its visible AdWidget so it can recover.
            AlkenzyAdDiagnostics.record('footer', 'refresh-failure',
                code: error.code, domain: error.domain);
            return;
          }
          _adMobBanner = null;
          _adMobBannerLoaded = false;
          notifyListeners();
          WidgetsBinding.instance.addPostFrameCallback((_) => failedAd.dispose());
          AlkenzyAdDiagnostics.record('footer', 'initial-failure',
              code: error.code, domain: error.domain);
          _scheduleLegacyRetry(config, generation);
        },
      ),
    );
    _adMobBanner = ad;
    AlkenzyAdDiagnostics.record('footer', 'load');
    unawaited(ad.load().catchError((Object error) {
      if (generation == _generation && identical(_adMobBanner, ad)) {
        _adMobBanner = null;
        _adMobBannerLoaded = false;
        notifyListeners();
        _scheduleLegacyRetry(config, generation);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => ad.dispose());
      AlkenzyAdDiagnostics.record('footer', 'exception');
    }));
  }

  void _scheduleLegacyRetry(MobileAdvertisingConfig config, int generation) {
    if (generation != _generation || !_config.canRequestBanner ||
        _config.provider != MobileAdProvider.admob) {
      return;
    }
    _legacyRetryTimer?.cancel();
    final delay = _legacyRetry.nextDelay();
    AlkenzyAdDiagnostics.record('footer', 'retry-scheduled');
    _legacyRetryTimer = Timer(delay, () {
      _legacyRetryTimer = null;
      if (generation == _generation && _adMobBanner == null) {
        unawaited(_configureAdMob(config, generation));
      }
    });
  }

  Future<void> _configureAppLovin(
    MobileAdvertisingConfig config,
    int generation,
  ) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return;
    }

    max.AppLovinMAX.setVerboseLogging(config.testMode);
    final hasPrivacyUrl = config.privacyPolicyUrl.isNotEmpty;
    max.AppLovinMAX.setTermsAndPrivacyPolicyFlowEnabled(hasPrivacyUrl);
    if (hasPrivacyUrl) {
      max.AppLovinMAX.setPrivacyPolicyUrl(config.privacyPolicyUrl);
    }
    if (config.termsUrl.isNotEmpty) {
      max.AppLovinMAX.setTermsOfServiceUrl(config.termsUrl);
    }

    if (!_appLovinSdkInitialized) {
      final result = await max.AppLovinMAX.initialize(config.appLovinSdkKey);
      if (generation != _generation || result == null) {
        return;
      }
      _appLovinSdkInitialized = true;
      _appLovinInitializedKey = config.appLovinSdkKey;
    } else if (_appLovinInitializedKey != config.appLovinSdkKey) {
      // MAX documents SDK initialization as a one-time process. A remotely
      // changed SDK key therefore fails closed for this process and is picked
      // up after the next app start rather than attempting a second init.
      return;
    }

    if (generation != _generation ||
        _config.provider != MobileAdProvider.applovin ||
        !_config.canRequestBanner) {
      return;
    }
    _appLovinBannerActive = true;
    notifyListeners();
  }

  void disable() {
    _generation++;
    _legacyRetryTimer?.cancel();
    _legacyRetry.reset();
    // Preserve known emergency/child policy while the user is logged out.
    _config = const MobileAdvertisingConfig.defaults();
    _disposeAdMobBanner();
    _appLovinBannerActive = false;
    _privacyOptionsRequired = false;
    notifyListeners();
  }

  Future<void> showPrivacyOptions() async {
    if (!privacyOptionsRequired) return;
    await gma.ConsentForm.showPrivacyOptionsForm((formError) {});
    await _refreshPrivacyOptionsRequirement();
    notifyListeners();
  }

  Future<bool> _ensureGoogleConsent() async {
    if (_consentInFlight != null) {
      await _consentInFlight;
    } else if (!_consentRequested) {
      final request = _requestGoogleConsent();
      _consentInFlight = request;
      try {
        await request;
      } finally {
        _consentInFlight = null;
      }
    }
    await _refreshPrivacyOptionsRequirement();
    // The footer privacy-options control must become visible even if the
    // WordPress legacy banner is switched off.
    notifyListeners();
    return gma.ConsentInformation.instance.canRequestAds();
  }

  Future<void> _requestGoogleConsent() async {
    _consentRequested = true;
    final completer = Completer<void>();
    gma.ConsentInformation.instance.requestConsentInfoUpdate(
      gma.ConsentRequestParameters(),
      () { if (!completer.isCompleted) completer.complete(); },
      (error) { if (!completer.isCompleted) completer.complete(); },
    );
    await completer.future;
    await gma.ConsentForm.loadAndShowConsentFormIfRequired((error) {});
  }

  Future<void> _refreshPrivacyOptionsRequirement() async {
    final requirement = await gma.ConsentInformation.instance
        .getPrivacyOptionsRequirementStatus();
    _privacyOptionsRequired =
        requirement == gma.PrivacyOptionsRequirementStatus.required;
  }

  String _androidAdMobBannerUnitId(MobileAdvertisingConfig config) {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return '';
    }
    return config.effectiveAndroidAdMobBannerAdUnitId;
  }

  void _disposeAdMobBanner() {
    final previous = _adMobBanner;
    _adMobBanner = null;
    _adMobBannerLoaded = false;
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }
}

/// A stable root layout: ad loading/unloading must not remount the app.
final class SafeContractsAdsLayout extends StatelessWidget {
  const SafeContractsAdsLayout({
    required this.child,
    this.banner,
    this.privacyOptions,
    super.key,
  });

  final Widget child;
  final Widget? banner;
  final Widget? privacyOptions;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          Expanded(child: child),
          if (banner != null) banner!,
          if (privacyOptions != null) privacyOptions!,
        ],
      ),
    );
  }
}


Widget? _buildSafeContractsBanner(SafeContractsMobileAds ads) {
  final adMobBanner = ads.adMobBanner;
  final showAppLovin = ads.appLovinBannerActive;
  Widget? banner;
  if (adMobBanner != null) {
    banner = SizedBox(
      width: adMobBanner.size.width.toDouble(),
      height: adMobBanner.size.height.toDouble(),
      child: gma.AdWidget(ad: adMobBanner),
    );
  } else if (showAppLovin) {
    banner = Center(
      child: SizedBox(
        width: 320,
        height: 50,
        child: max.MaxAdView(
          key: ValueKey(ads.appLovinBannerAdUnitId),
          adUnitId: ads.appLovinBannerAdUnitId,
          adFormat: max.AdFormat.banner,
          width: 320,
          height: 50,
          isAdaptiveBannerEnabled: false,
          listener: max.AdViewAdListener(
            onAdLoadedCallback: (ad) {},
            onAdLoadFailedCallback: (adUnitId, error) {},
            onAdClickedCallback: (ad) {},
            onAdExpandedCallback: (ad) {},
            onAdCollapsedCallback: (ad) {},
            onAdRevenuePaidCallback: (ad) {},
          ),
        ),
      ),
    );
  }

  return banner;
}

/// The ad belongs to the authenticated shell, immediately ABOVE its footer.
/// Keeping it in the shell avoids displaying it beneath system navigation
/// and never changes the MaterialApp/root session identity as ads load.
final class SafeContractsAdsAboveFooter extends StatelessWidget {
  const SafeContractsAdsAboveFooter({
    required this.footer,
    this.controller,
    this.showBanner = true,
    super.key,
  });

  final Widget footer;
  final SafeContractsMobileAds? controller;
  final bool showBanner;

  @override
  Widget build(BuildContext context) {
    final ads = controller ?? SafeContractsMobileAds.instance;
    return AnimatedBuilder(
      animation: ads,
      child: footer,
      builder: (context, child) => SafeContractsAdsAboveFooterLayout(
        banner: showBanner ? _buildSafeContractsBanner(ads) : null,
        privacyOptions: ads.privacyOptionsRequired
            ? GestureDetector(
                key: const Key('ad-privacy-options'),
                behavior: HitTestBehavior.opaque,
                onTap: () => unawaited(ads.showPrivacyOptions()),
                child: const SizedBox(
                  height: 28,
                  child: Center(
                    child: Text(
                      'Ad privacy options',
                      style: TextStyle(
                        color: Color(0xFF42526A),
                        fontSize: 11,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ),
              )
            : null,
        footer: child ?? const SizedBox.shrink(),
      ),
    );
  }
}

/// Separate placement widget to exercise footer ordering without ad SDK calls.
final class SafeContractsAdsAboveFooterLayout extends StatelessWidget {
  const SafeContractsAdsAboveFooterLayout({
    required this.footer,
    this.banner,
    this.privacyOptions,
    super.key,
  });

  final Widget footer;
  final Widget? banner;
  final Widget? privacyOptions;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (banner != null)
          Container(
            width: double.infinity,
            color: const Color(0xFFF5F3EE),
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Center(child: banner),
          ),
        if (privacyOptions != null) privacyOptions!,
        footer,
      ],
    );
  }
}

final class SafeContractsAdsHost extends StatelessWidget {
  const SafeContractsAdsHost({
    required this.child,
    this.controller,
    super.key,
  });

  final Widget child;
  final SafeContractsMobileAds? controller;

  @override
  Widget build(BuildContext context) {
    final ads = controller ?? SafeContractsMobileAds.instance;
    return AnimatedBuilder(
      animation: ads,
      child: child,
      builder: (context, child) {
        final showPrivacy = ads.privacyOptionsRequired;

        final Widget? privacyOptions = showPrivacy
            ? GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => unawaited(ads.showPrivacyOptions()),
                child: const SizedBox(
                  height: 28,
                  child: Center(
                    child: Text(
                      'Ad privacy options',
                      style: TextStyle(
                        color: Color(0xFF42526A),
                        fontSize: 11,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ),
              )
            : null;

        // Keep the root child in the same slot while privacy controls change.
        // Banner presentation now lives above the authenticated shell footer,
        // never outside MaterialApp or below the bottom navigation.
        return SafeContractsAdsLayout(
          privacyOptions: privacyOptions,
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
  }
}
