import 'package:anr_travels/fleet/maintenance_screen.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

MaintenanceBlock block(String status, DateTime start, DateTime? end) =>
    MaintenanceBlock('b', {
      'status': status, 'reason': 'Brake repair',
      'startAt': Timestamp.fromDate(start),
      'endAt': end == null ? null : Timestamp.fromDate(end),
    });

void main() {
  final now = DateTime.utc(2026, 12, 8, 6);
  test('A period applies only while active and between start and end', () {
    expect(block('active', now.subtract(const Duration(hours: 1)),
        now.add(const Duration(hours: 1))).appliesAt(now), isTrue);
    expect(block('active', now.add(const Duration(hours: 1)), null)
        .appliesAt(now), isFalse); // upcoming
    expect(block('active', now.subtract(const Duration(hours: 2)),
        now.subtract(const Duration(hours: 1))).appliesAt(now), isFalse);
    expect(block('resolved', now.subtract(const Duration(hours: 1)), null)
        .appliesAt(now), isFalse);
    expect(block('active', now.subtract(const Duration(days: 1)), null)
        .appliesAt(now), isTrue); // until returned to service
  });

  test('A period whose end has passed is "Period ended", not blocking', () {
    final hour = const Duration(hours: 1);
    expect(block('active', now.add(hour), null).stateAt(now), 'Scheduled');
    expect(block('active', now.subtract(hour), now.add(hour)).stateAt(now),
        'Currently unavailable');
    expect(block('active', now.subtract(hour), null).stateAt(now),
        'Currently unavailable');
    final ended = block('active', now.subtract(hour * 3), now.subtract(hour));
    expect(ended.stateAt(now), 'Period ended');
    expect(ended.appliesAt(now), isFalse);
    expect(block('resolved', now.subtract(hour), null).stateAt(now),
        'Returned to service');
    final cancelled = MaintenanceBlock('b', {
      'status': 'resolved', 'reason': 'x',
      'startAt': Timestamp.fromDate(now.add(hour)),
      'resolvedAt': Timestamp.fromDate(now),
    });
    expect(cancelled.stateAt(now), 'Cancelled before it started');
  });

  test('Periods are described in Sri Lankan time', () {
    expect(block('active', DateTime.utc(2026, 12, 8, 3, 30), null).periodText,
        '8 Dec 2026, 9:00 AM → until returned to service (Sri Lankan time)');
  });
}
