import 'package:anr_travels/common/format.dart';
import 'package:anr_travels/models/booking.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Sri Lankan time', () {
    test('is UTC+05:30 regardless of the computer timezone', () {
      // 18:45 UTC is 00:15 the NEXT day in Sri Lanka.
      final instant = DateTime.utc(2026, 12, 31, 18, 45);
      expect(formatSriLankaDateTime(instant), '01/01/2027 00:15');
      // The same instant expressed in another zone gives the same result.
      expect(formatSriLankaDateTime(instant.toLocal()), '01/01/2027 00:15');
    });

    test('entering a Sri Lankan time stores the correct instant', () {
      final stored = fromSriLanka(2026, 12, 8, 22, 30);
      expect(stored.isUtc, isTrue);
      expect(stored, DateTime.utc(2026, 12, 8, 17, 0));
      expect(formatSriLankaDateTime(stored), '08/12/2026 22:30');
    });

    test('an overnight trip arrives on the next Sri Lankan day', () {
      final departure = fromSriLanka(2026, 12, 8, 22, 0);
      final arrival = fromSriLanka(2026, 12, 9, 5, 30);
      expect(arrival.difference(departure), const Duration(hours: 7,
          minutes: 30));
      expect(formatSriLankaDateTime(arrival), '09/12/2026 05:30');
    });

    test('missing server timestamps are shown as pending', () {
      expect(formatTimestamp(null), 'Time pending');
    });
  });

  group('Money', () {
    test('formats minor units with grouping and exact cents', () {
      expect(formatMoney(160000), 'Rs. 1,600.00');
      expect(formatMoney(5), 'Rs. 0.05');
      expect(formatMoney(123456789), 'Rs. 1,234,567.89');
      expect(formatMoney(10000000000), 'Rs. 100,000,000.00');
      expect(formatMoney(-50000), '-Rs. 500.00');
    });

    test('parses typed rupees into minor units', () {
      expect(parseRupees('1600'), 160000);
      expect(parseRupees(' 1600.5 '), 160050);
      expect(parseRupees('1600.05'), 160005);
      expect(parseRupees('0'), 0);
    });

    test('rejects input that could be silently misread', () {
      for (final bad in ['', '1,600', '-5', '1600.005', '1e3', '.5',
          'Rs 100', '1600.', '1234567890']) {
        expect(parseRupees(bad), isNull, reason: bad);
      }
    });
  });

  group('Booking record', () {
    Map<String, dynamic> base() => {
          'tripId': 't1', 'passengerName': 'Fathima', 'phone': '+94771234567',
          'seats': [1, 55], 'status': 'confirmed', 'totalMinor': 320000,
          'paidMinor': 50000, 'paymentStatus': 'partial', 'testOnly': true,
        };

    test('older bookings without refund fields still load', () {
      final b = Booking.fromMap('abcdefXYZ123', base());
      expect(b.refundDueMinor, 0);
      expect(b.refundedMinor, 0);
      expect(b.balanceMinor, 270000);
      expect(b.shortRef, 'XYZ123');
    });

    test('a cancelled booking owes nothing and keeps money received', () {
      final b = Booking.fromMap('id', base()
        ..['status'] = 'cancelled'
        ..['refundDueMinor'] = 50000
        ..['refundedMinor'] = 0
        ..['refundStatus'] = 'pending');
      expect(b.balanceMinor, 0);
      expect(b.paidMinor, 50000);
      expect(b.refundOutstandingMinor, 50000);
      expect(b.refundPending, isTrue);
    });

    test('damaged money fields are reported, not shown as zero', () {
      expect(() => Booking.fromMap('id', base()..['paidMinor'] = '500'),
          throwsFormatException);
      expect(() => Booking.fromMap('id', base()..remove('totalMinor')),
          throwsFormatException);
      expect(() => Booking.fromMap('id', base()..['refundDueMinor'] = 1.5),
          throwsFormatException);
    });
  });

  test('status labels are readable', () {
    expect(paymentStatusLabel(0, 100), 'Unpaid');
    expect(paymentStatusLabel(50, 100), 'Advance paid');
    expect(paymentStatusLabel(100, 100), 'Fully paid');
    expect(refundStatusLabel('pending'), 'Refund pending');
    expect(refundStatusLabel('partially_refunded'), 'Partially refunded');
    expect(refundStatusLabel(null), startsWith('No refund required'));
  });

  group('Sri Lankan phones', () {
    test('normalizes valid local and +94 numbers', () {
      expect(normalizeSriLankanPhone('077 877 5252'), '0778775252');
      expect(normalizeSriLankanPhone('077-877-5252'), '0778775252');
      expect(normalizeSriLankanPhone('+94 (77) 877-5252'), '+94778775252');
    });

    test('rejects invalid numbers', () {
      for (final bad in ['', '12345', '778775252', '+940778775252', 'abc']) {
        expect(normalizeSriLankanPhone(bad), isNull, reason: bad);
      }
    });

    test('formats +94 numbers in local 0-prefix form', () {
      expect(formatLocalSriLankanPhone('+94778775252'), '0778775252');
      expect(formatLocalSriLankanPhone('0778775252'), '0778775252');
      expect(formatLocalSriLankanPhone(''), '');
    });
  });
}
