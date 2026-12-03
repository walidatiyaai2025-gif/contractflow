import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:safecontracts_mobile/core/api/api_client.dart';
import 'package:safecontracts_mobile/core/api/api_transport.dart';
import 'package:safecontracts_mobile/core/config/app_environment.dart';
import 'package:safecontracts_mobile/features/ads/alkenzy_ad_diagnostics.dart';
import 'package:safecontracts_mobile/features/ads/mobile_ads_config.dart';
import 'package:safecontracts_mobile/features/config/mobile_config.dart';

import 'fake_api_transport.dart';

void main() {
  test('explicit remote OFF, emergency and child mode take priority', () {
    expect(MobileAdvertisingConfig.fromData({'enabled': false})
        .allowMobilePlacements, isTrue);
    expect(MobileAdvertisingConfig.fromData({'mobile_ads_enabled': false})
        .allowMobilePlacements, isFalse);
    expect(MobileAdvertisingConfig.fromData({'emergency_stop': true})
        .allowMobilePlacements, isFalse);
    expect(MobileAdvertisingConfig.fromData({'child_directed': true})
        .allowMobilePlacements, isFalse);
    expect(MobileAdvertisingConfig.fromData({'under_age_of_consent': true})
        .allowMobilePlacements, isFalse);
    expect(MobileAdvertisingConfig.fromData({'emergency_stop': 'invalid'})
        .allowMobilePlacements, isFalse);
  });

  test('identical remote refresh cannot churn a loaded banner', () {
    const current = MobileAdvertisingConfig.defaults();
    const same = MobileAdvertisingConfig.defaults();
    expect(current.sameRuntimeSettings(same), isTrue);
    final changed = MobileAdvertisingConfig.fromData({
      'mobile_ads_enabled': false,
    });
    expect(current.sameRuntimeSettings(changed), isFalse);
  });

  test('banner initial-failure retry is bounded to 1–15 minutes', () {
    final retry = AlkenzyBannerRetry();
    expect([for (var i = 0; i < 7; i++) retry.nextDelay().inSeconds],
        [60, 120, 240, 480, 900, 900, 900]);
    retry.reset();
    expect(retry.nextDelay(), const Duration(minutes: 1));
  });

  test('long outage never accelerates banner requests past the cap', () {
    final retry = AlkenzyBannerRetry();
    for (var i = 0; i < 60; i++) {
      expect(retry.nextDelay() <= const Duration(minutes: 15), isTrue);
    }
    expect(retry.failures, 60);
    expect(retry.nextDelay(), const Duration(minutes: 15));
  });

  test('remote config retry stays independently bounded to 5–60 seconds', () {
    final retry = AlkenzyBannerRetry(
      initialDelay: const Duration(seconds: 5),
      maximumDelay: const Duration(minutes: 1),
    );
    expect([for (var i = 0; i < 6; i++) retry.nextDelay().inSeconds],
        [5, 10, 20, 40, 60, 60]);
  });

  test('diagnostics retain timestamp, event, error code and domain', () {
    AlkenzyAdDiagnostics.clear();
    AlkenzyAdDiagnostics.record('homeFinancial', 'failure',
        code: 3, domain: 'com.google.android.gms.ads');
    final event = AlkenzyAdDiagnostics.recentEvents.single;
    expect(event.time.isUtc, isTrue);
    expect(event.code, 3);
    expect(event.domain, 'com.google.android.gms.ads');
    AlkenzyAdDiagnostics.clear();
  });

  test('outage retains last explicit policy; reconnection applies new one',
      () async {
    var state = 0;
    final changes = <bool>[];
    final transport = FakeApiTransport((uri) {
      if (state == 1) {
        return ApiTransportResponse(
          statusCode: 503,
          headers: const {},
          body: jsonEncode({'code': 'temporarily_unavailable',
            'message': 'offline'}),
        );
      }
      return ApiTransportResponse(
        statusCode: 200,
        headers: const {},
        body: jsonEncode({
          'data': {'ads': {'mobile_ads_enabled': state == 2}},
          'meta': {'api_version': 'v1'},
        }),
      );
    });
    final client = SafeContractsApiClient(
      environment: AppEnvironment.fromValues(
        name: 'local',
        apiBaseUrl: 'http://127.0.0.1:8080/wp-json/safecontracts/v1/',
      ),
      transport: transport,
    );
    final controller = MobileConfigController(client,
      onConfigChanged: (config) =>
          changes.add(config.ads.allowMobilePlacements));
    await controller.load();
    expect(controller.config.ads.allowMobilePlacements, isFalse);
    expect(controller.hasTrustedConfig, isTrue);
    state = 1;
    await controller.load();
    expect(controller.state, MobileConfigState.ready);
    expect(controller.config.ads.allowMobilePlacements, isFalse);
    state = 2;
    await controller.load();
    expect(controller.config.ads.allowMobilePlacements, isTrue);
    expect(changes, [false, true]);
    controller.dispose();
  });
}
