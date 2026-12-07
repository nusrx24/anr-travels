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

  test('Periods are described in Sri Lankan time', () {
    expect(block('active', DateTime.utc(2026, 12, 8, 3, 30), null).periodText,
        '8 Dec 2026, 9:00 AM → until returned to service (Sri Lankan time)');
  });
}
