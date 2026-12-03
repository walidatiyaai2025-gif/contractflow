import 'package:flutter_test/flutter_test.dart';
import 'package:safecontracts_mobile/features/navigation/auto_tour_mode.dart';
import 'package:safecontracts_mobile/features/navigation/navigation_policy.dart';

void main() {
  test('auto tour is opt-in and never on by default', () {
    expect(AlkenzyAutoTourMode.enabledByDefault, isFalse);
    expect(AlkenzyAutoTourMode.interval, const Duration(minutes: 3));
  });

  test('random rotation stays within authorized destinations', () {
    final allowed = [
      MobileDestination.dashboard,
      MobileDestination.customers,
      MobileDestination.contracts,
      MobileDestination.profile,
    ];
    for (final current in allowed) {
      for (var draw = 0; draw < 80; draw++) {
        final next = AlkenzyAutoTourMode.next(
          current: current,
          destinations: allowed,
          randomIndex: draw,
        );
        expect(allowed, contains(next));
        expect(next, isNot(current));
      }
    }
  });

  test('unauthorized and ad-only screens are never selected', () {
    for (var draw = 0; draw < 30; draw++) {
      final next = AlkenzyAutoTourMode.next(
        current: MobileDestination.profile,
        destinations: [
          MobileDestination.payments,
          MobileDestination.contracts,
          MobileDestination.profile,
        ],
        randomIndex: draw,
      );
      expect(next, MobileDestination.contracts);
    }
    expect(
      AlkenzyAutoTourMode.next(
        current: MobileDestination.profile,
        destinations: [MobileDestination.profile],
        randomIndex: 0,
      ),
      isNull,
    );
  });
}
