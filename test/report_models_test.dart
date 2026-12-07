import 'package:anr_travels/reports/report_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Cash report figures come straight from the server', () {
    final r = CashReport({
      'totals': {'receivedCashMinor': 156000, 'receivedBankMinor': 220000,
        'receivedMinor': 376000, 'paymentsCount': 63,
        'returnedMinor': 100000, 'refundsCount': 3, 'netMinor': 276000},
      'days': [
        {'day': '2031-05-10', 'receivedMinor': 320000, 'paymentsCount': 2,
          'netMinor': 320000},
        {'day': '2031-05-11', 'paymentsCount': 0, 'refundsCount': 0},
      ],
    });
    expect(r.totals.received, 376000);
    expect(r.totals.net, 276000);
    expect(r.totals.receivedOther, 0);
    expect(r.days.first.day, '2031-05-10');
    expect(r.days.last.isEmpty, isTrue);
  });

  test('Trip rows read the server figures and missing values as zero', () {
    final r = TripReport({
      'totals': {'confirmedBookings': 2, 'outstandingMinor': 250000},
      'rows': [
        {'tripId': 't1', 'departureMs': 1953345600000, 'routeName': 'R',
          'busRegistration': 'NC-1', 'maintenanceHold': true,
          'confirmedBookings': 2, 'refundLiabilityMinor': 60000},
      ],
    });
    expect(r.totals.confirmed, 2);
    expect(r.totals.refundLiability, 0);
    final row = r.rows.single;
    expect(row.maintenanceHold, isTrue);
    expect(row.departure!.isUtc, isTrue);
    expect(row.refundLiability, 60000);
  });

  test('Day keys and labels', () {
    expect(dayKey(DateTime.utc(2026, 1, 5)), '2026-01-05');
    expect(dayLabel('2026-01-05'), '05/01/2026');
  });
}
