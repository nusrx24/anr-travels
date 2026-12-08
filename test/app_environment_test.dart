import 'package:anr_travels/common/app_environment.dart';
import 'package:anr_travels/models/booking.dart';
import 'package:flutter_test/flutter_test.dart';

Booking booking(Object? testOnly) => Booking.fromMap('b', {
      'tripId': 't', 'passengerName': 'A', 'phone': '+94771234567',
      'seats': [1], 'status': 'confirmed', 'totalMinor': 100,
      'paidMinor': 0, 'paymentStatus': 'unpaid',
      'testOnly': ?testOnly,
    });

void main() {
  test('This build is the demo environment unless APP_ENV says otherwise',
      () {
    expect(appEnvironment, 'demo');
    expect(isDemoEnvironment, isTrue);
  });

  test('Only records marked for this environment count', () {
    expect(belongsHere(true), isTrue);
    expect(belongsHere(false), isFalse);
    expect(belongsHere(null), isFalse);
    expect(belongsHere('true'), isFalse);
    expect(booking(true).inThisEnvironment, isTrue);
    expect(booking(false).inThisEnvironment, isFalse);
    expect(booking(null).inThisEnvironment, isFalse);
    expect(booking(null).testOnly, isNull);
  });
}
