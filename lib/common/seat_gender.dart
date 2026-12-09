/// Passenger gender per seat: information for staff only. It never changes
/// prices, seat choice or warnings, and is never sent to the passenger
/// (text messages, customer page and receipts leave it out). It is never
/// guessed from a name: every seat starts as "Not specified".
const seatGenderValues = ['unspecified', 'male', 'female'];

/// A saved value, or "unspecified" for older bookings and anything unknown.
String seatGenderOf(Object? value) =>
    value == 'male' || value == 'female' ? value as String : 'unspecified';

String seatGenderLabel(String gender) => switch (gender) {
      'male' => 'Male',
      'female' => 'Female',
      _ => 'Not specified',
    };

/// The small marker on a booked seat (none when not specified).
String? seatGenderMarker(String gender) => switch (gender) {
      'male' => 'M',
      'female' => 'F',
      _ => null,
    };

/// The gender chosen for each SELECTED seat, keyed by seat number: adding
/// or removing a seat never moves a value to another passenger. A seat
/// that is removed and chosen again starts at "Not specified".
class SeatGenders {
  final _bySeat = <int, String>{};

  String of(int seat) => _bySeat[seat] ?? 'unspecified';

  void set(int seat, String gender) {
    if (!seatGenderValues.contains(gender)) {
      throw ArgumentError.value(gender, 'gender');
    }
    if (gender == 'unspecified') {
      _bySeat.remove(seat);
    } else {
      _bySeat[seat] = gender;
    }
  }

  void forget(int seat) => _bySeat.remove(seat);

  void clear() => _bySeat.clear();

  /// What the server receives: one entry per booked seat.
  Map<String, String> forSeats(Iterable<int> seats) =>
      {for (final s in seats) '$s': of(s)};

  /// Restores a saved request; anything invalid is refused.
  void restore(Object? saved, Iterable<int> seats) {
    _bySeat.clear();
    if (saved == null) return;
    if (saved is! Map) throw const FormatException('Invalid seat genders.');
    for (final entry in saved.entries) {
      final seat = int.tryParse('${entry.key}');
      if (seat == null || !seats.contains(seat) ||
          !seatGenderValues.contains(entry.value)) {
        throw const FormatException('Invalid seat genders.');
      }
      set(seat, entry.value as String);
    }
  }
}
