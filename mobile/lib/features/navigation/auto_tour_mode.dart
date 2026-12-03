import 'navigation_policy.dart';

/// User-initiated, ad-free presentation. Never record automatic navigation
/// as a user action, trigger full-screen ads, or request a new banner.
final class AlkenzyAutoTourMode {
  static const Duration interval = Duration(minutes: 3);
  static const bool enabledByDefault = false;
  static const List<MobileDestination> allowed = [
    MobileDestination.dashboard,
    MobileDestination.customers,
    MobileDestination.contracts,
    MobileDestination.profile,
  ];

  static MobileDestination? next({
    required MobileDestination current,
    required List<MobileDestination> destinations,
    required int randomIndex,
  }) {
    final candidates = allowed
        .where((candidate) =>
            candidate != current && destinations.contains(candidate))
        .toList(growable: false);
    if (candidates.isEmpty) return null;
    return candidates[randomIndex % candidates.length];
  }
}
