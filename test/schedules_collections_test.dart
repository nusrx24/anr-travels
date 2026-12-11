import 'package:anr_travels/collections/collections_models.dart';
import 'package:anr_travels/schedules/schedule_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ScheduleTemplate formats overnight arrival and operating days', () {
    final tpl = ScheduleTemplate.fromMap('s1', {
      'name': 'Eravur → Colombo Night',
      'routeId': 'r1',
      'routeName': 'Eravur → Colombo',
      'busId': 'NU',
      'busRegistration': 'NU',
      'busName': 'ANR Express',
      'busIsAc': true,
      'daysOfWeek': [1, 2, 3, 4, 5, 6, 7],
      'departureMinutes': 19 * 60 + 30,
      'durationMinutes': 8 * 60 + 45,
      'fareMinor': 250000,
      'active': true,
    });
    expect(tpl.departureClock, '19:30');
    expect(tpl.arrivalClock, '04:15 (+1d)');
    expect(tpl.durationLabel, '8h 45m');
    expect(tpl.daysSummary, 'Every day');
    expect(formatOperatingDays([1, 2, 3, 4, 5]), 'Weekdays (Mon–Fri)');
    expect(formatOperatingDays([6, 7]), 'Weekends (Sat–Sun)');
    expect(formatOperatingDays([1, 3, 5]), 'Mon, Wed, Fri');
  });

  test('CollectionsReport parses collector handover totals and entries', () {
    final report = CollectionsReport({
      'totals': {
        'receivedCashMinor': 300000,
        'receivedBankMinor': 150000,
        'receivedMinor': 450000,
        'paymentsCount': 3,
        'returnedCashMinor': 50000,
        'returnedBankMinor': 0,
        'returnedMinor': 50000,
        'refundsCount': 1,
        'netCashMinor': 250000,
        'netMinor': 400000,
      },
      'collectors': [
        {
          'collectorUid': 'u1',
          'collectorName': 'Kamal',
          'receivedCashMinor': 300000,
          'receivedBankMinor': 150000,
          'receivedMinor': 450000,
          'paymentsCount': 3,
          'returnedCashMinor': 50000,
          'returnedBankMinor': 0,
          'returnedMinor': 50000,
          'refundsCount': 1,
          'netCashMinor': 250000,
          'netMinor': 400000,
        },
      ],
      'staff': [
        {'uid': 'u1', 'name': 'Kamal', 'active': true},
      ],
      'totalEntries': 1,
      'truncated': false,
      'entries': [
        {
          'kind': 'payment',
          'receiptId': 'received_0',
          'tripId': 't1',
          'bookingId': 'b123456',
          'shortRef': 'B12345',
          'amountMinor': 150000,
          'method': 'cash',
          'reference': null,
          'recordedAtMs': 1796999351205,
          'collectorUid': 'u1',
          'collectorName': 'Kamal',
        },
      ],
    });
    expect(report.totals.netCash, 250000);
    expect(report.totals.net, 400000);
    expect(report.collectors.single.name, 'Kamal');
    expect(report.collectors.single.netCash, 250000);
    expect(report.entries.single.isRefund, false);
    expect(report.entries.single.shortRef, 'B12345');
  });
}

