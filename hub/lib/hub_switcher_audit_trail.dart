import 'hub_switcher_models.dart';

/// Tracks operator actions and bounded audit history for switcher snapshots.
class HubSwitcherAuditTrail {
  HubSwitcherAuditTrail({DateTime Function()? clock, this.capacity = 200})
    : _clock = clock ?? DateTime.now {
    if (capacity < 1) throw ArgumentError.value(capacity, 'capacity');
  }

  final DateTime Function() _clock;
  final int capacity;
  final List<HubSwitcherAuditEvent> _events = [];

  String lastActionSource = 'hub';
  DateTime? lastActionAt;
  String mixActionSource = 'hub';
  String fadeActionSource = 'hub';

  List<HubSwitcherAuditEvent> get events =>
      List<HubSwitcherAuditEvent>.unmodifiable(_events);

  HubSwitcherAuditEvent record({
    required String source,
    required String activeSource,
    String action = 'switcher.action',
    String? inputId,
  }) {
    final resolvedSource = activeSource.isNotEmpty
        ? activeSource
        : source.trim().isEmpty
        ? 'hub'
        : source.trim();
    final timestamp = _clock();
    lastActionSource = resolvedSource;
    lastActionAt = timestamp;
    if (action == 'mix') mixActionSource = resolvedSource;
    if (action == 'fade-to-black') fadeActionSource = resolvedSource;

    final event = HubSwitcherAuditEvent(
      at: timestamp,
      actor: resolvedSource,
      action: action,
      inputId: inputId,
    );
    _events.add(event);
    if (_events.length > capacity) {
      _events.removeRange(0, _events.length - capacity);
    }
    return event;
  }

  List<Map<String, dynamic>> recentPayload({int limit = 20}) => [
    for (final event in _events.reversed.take(limit))
      {
        'at': event.at.toUtc().toIso8601String(),
        'actor': event.actor,
        'action': event.action,
        if (event.inputId != null) 'inputId': event.inputId,
      },
  ];
}
