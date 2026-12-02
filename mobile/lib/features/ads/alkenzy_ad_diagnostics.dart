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
    debugPrint('[AlkenzyAds] ' +
        event.time.toIso8601String() +
        ' placement=' + placement +
        ' event=' + action +
        (code == null ? '' : ' error_code=' + code.toString()) +
        (domain == null ? '' : ' error_domain=' + domain));
  }

  @visibleForTesting
  static void clear() => _events.clear();
}

final class AlkenzyBannerRetry {
  int _failures = 0;
  int get failures => _failures;
  Duration nextDelay() {
    final seconds = 5 * (1 << (_failures > 4 ? 4 : _failures));
    _failures++;
    return Duration(seconds: seconds > 60 ? 60 : seconds);
  }
  void reset() => _failures = 0;
}
