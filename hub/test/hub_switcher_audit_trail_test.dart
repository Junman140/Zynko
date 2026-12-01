import 'package:control_hub/hub_switcher_audit_trail.dart';
import 'package:control_hub/hub_switcher_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('active action source wins and action metadata is tracked', () {
    final trail = _FakeClockTrail();

    trail.record(
      source: 'requester',
      activeSource: 'operator',
      action: 'mix',
      inputId: 'camera-2',
    );
    trail.record(source: '  ', activeSource: '', action: 'fade-to-black');

    expect(trail.lastActionSource, 'hub');
    expect(trail.lastActionAt, DateTime.utc(2026, 1, 1, 0, 0, 1));
    expect(trail.mixActionSource, 'operator');
    expect(trail.fadeActionSource, 'hub');
    expect(trail.events.map((event) => event.actor), ['operator', 'hub']);
  });

  test('retains a bounded log and serializes newest-first UTC events', () {
    final trail = _FakeClockTrail(capacity: 2);
    trail
      ..record(source: 'a', activeSource: '', action: 'cut')
      ..record(source: 'b', activeSource: '', action: 'mix')
      ..record(source: 'c', activeSource: '', action: 'clear');

    expect(trail.events.map((event) => event.action), ['mix', 'clear']);
    expect(trail.recentPayload(limit: 1), [
      {'at': '2026-01-01T00:00:02.000Z', 'actor': 'c', 'action': 'clear'},
    ]);
    expect(() => trail.events.clear(), throwsUnsupportedError);
  });

  test('rejects a zero-capacity audit trail', () {
    expect(() => HubSwitcherAuditTrail(capacity: 0), throwsArgumentError);
  });
}

class _FakeClockTrail extends HubSwitcherAuditTrail {
  _FakeClockTrail({super.capacity}) : super(clock: _clock) {
    _now = DateTime.utc(2026);
  }

  static DateTime _now = DateTime.utc(2026);
  static DateTime _clock() => _now;

  @override
  HubSwitcherAuditEvent record({
    required String source,
    required String activeSource,
    String action = 'switcher.action',
    String? inputId,
  }) {
    final event = super.record(
      source: source,
      activeSource: activeSource,
      action: action,
      inputId: inputId,
    );
    _now = _now.add(const Duration(seconds: 1));
    return event;
  }
}
