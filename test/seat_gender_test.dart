import 'package:anr_travels/common/seat_gender.dart';
import 'package:anr_travels/models/booking.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> saved(Map<String, dynamic> patch) => {
      'tripId': 't1', 'passengerName': 'Fathima', 'phone': '+94771234567',
      'seats': [9, 10, 11], 'status': 'confirmed', 'totalMinor': 480000,
      'paidMinor': 0, 'paymentStatus': 'unpaid', 'testOnly': true, ...patch,
    };

void main() {
  test('Every seat starts as Not specified (never guessed)', () {
    final g = SeatGenders();
    expect(g.of(9), 'unspecified');
    expect(g.forSeats([9, 10]), {'9': 'unspecified', '10': 'unspecified'});
  });

  test('A mixed-gender booking keeps each value with its own seat', () {
    final g = SeatGenders()
      ..set(9, 'female')
      ..set(10, 'male');
    expect(g.forSeats([9, 10, 11]),
        {'9': 'female', '10': 'male', '11': 'unspecified'});
  });

  test('Removing a seat never shifts values; choosing it again starts '
      'at Not specified', () {
    final g = SeatGenders()
      ..set(9, 'female')
      ..set(10, 'male')
      ..set(11, 'female');
    g.forget(10);
    expect(g.forSeats([9, 11]), {'9': 'female', '11': 'female'});
    expect(g.of(10), 'unspecified');
    g.set(10, 'female');
    expect(g.forSeats([9, 10, 11]),
        {'9': 'female', '10': 'female', '11': 'female'});
    g.clear();
    expect(g.forSeats([9]), {'9': 'unspecified'});
  });

  test('Only Male, Female or Not specified are accepted', () {
    expect(() => SeatGenders().set(9, 'M'), throwsArgumentError);
    expect(() => SeatGenders().set(9, ''), throwsArgumentError);
  });

  test('A saved request restores genders; invalid saved data is refused',
      () {
    final g = SeatGenders()..restore({'9': 'female'}, [9, 10]);
    expect(g.forSeats([9, 10]), {'9': 'female', '10': 'unspecified'});
    // Saved before gender existed: nothing to restore.
    expect((SeatGenders()..restore(null, [9])).of(9), 'unspecified');
    for (final bad in [
      {'12': 'male'}, {'9': 'woman'}, {'x': 'male'}, ['male'], 'female',
    ]) {
      expect(() => SeatGenders().restore(bad, [9, 10]),
          throwsFormatException, reason: '$bad');
    }
  });

  test('Older bookings without genders show Not specified', () {
    final old = Booking.fromMap('b1', saved({}));
    expect(old.genderOf(9), 'unspecified');
    expect(old.seatGenderSummary, 'Seat 09: Not specified · '
        'Seat 10: Not specified · Seat 11: Not specified');
  });

  test('Saved genders are read per seat; unknown values are not shown', () {
    final b = Booking.fromMap('b2', saved({
      'seatGenders': {'9': 'female', '10': 'male', '11': 'other'},
    }));
    expect([b.genderOf(9), b.genderOf(10), b.genderOf(11)],
        ['female', 'male', 'unspecified']);
    expect(seatGenderMarker(b.genderOf(9)), 'F');
    expect(seatGenderMarker(b.genderOf(10)), 'M');
    expect(seatGenderMarker(b.genderOf(11)), isNull);
  });
}
