import 'package:flutter/foundation.dart';

/// Privacy-safe, bounded in-process logs; no IDs, consent data or messages.
final class AlkenzyAdEvent {
  const AlkenzyAdEvent({
    required this.time,
    required this.placement,
    required this.action,
    this.code,
    this.domain,
  });
  final DateTime time;
  final String placement;
  final String action;
  final int? code;
  final String? domain;
}

final class AlkenzyAdDiagnostics {
  AlkenzyAdDiagnostics._();
  static final List<AlkenzyAdEvent> _events = <AlkenzyAdEvent>[];
  static List<AlkenzyAdEvent> get recentEvents =>
      List<AlkenzyAdEvent>.unmodifiable(_events);

  static void record(String placement, String action,
      {int? code, String? domain}) {
    final event = AlkenzyAdEvent(
      time: DateTime.now().toUtc(),
      placement: placement,
      action: action,
      code: code,
      domain: domain,
    );
    _events.add(event);
    if (_events.length > 200) _events.removeAt(0);
    debugPrint(<String>[
      '[AlkenzyAds]',
      event.time.toIso8601String(),
      'placement=$placement',
      'event=$action',
      if (code != null) 'error_code=$code',
      if (domain != null) 'error_domain=$domain',
    ].join(' '));
  }

  @visibleForTesting
  static void clear() => _events.clear();
}

/// Bounded retries for initial banner failures; successful ads are owned by
/// AdMob's server-configured automatic refresh, not by this timer.
final class AlkenzyBannerRetry {
  AlkenzyBannerRetry({
    this.initialDelay = const Duration(minutes: 1),
    this.maximumDelay = const Duration(minutes: 15),
  }) : assert(initialDelay > Duration.zero && maximumDelay >= initialDelay);

  final Duration initialDelay;
  final Duration maximumDelay;
  int _failures = 0;
  int get failures => _failures;

  Duration nextDelay() {
    final exponent = _failures > 4 ? 4 : _failures;
    final seconds = initialDelay.inSeconds * (1 << exponent);
    _failures++;
    final cappedSeconds =
        seconds > maximumDelay.inSeconds ? maximumDelay.inSeconds : seconds;
    return Duration(seconds: cappedSeconds);
  }

  void reset() => _failures = 0;
}
