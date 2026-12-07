import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

/// "X of Y seats available" for an opened trip, using a server-side count of
/// its seat reservations (one aggregation read, no documents downloaded).
class SeatAvailability extends StatefulWidget {
  const SeatAvailability({super.key, required this.tripId});
  final String tripId;

  @override
  State<SeatAvailability> createState() => _SeatAvailabilityState();
}

class _SeatAvailabilityState extends State<SeatAvailability> {
  late Future<(int, int)> counts = load();

  @override
  void didUpdateWidget(SeatAvailability old) {
    super.didUpdateWidget(old);
    if (old.tripId != widget.tripId) counts = load();
  }

  Future<(int, int)> load() async {
    final trip = FirebaseFirestore.instance.collection('trips')
        .doc(widget.tripId);
    final results = await Future.wait([
      trip.get(const GetOptions(source: Source.server)),
      trip.collection('seat_reservations').count().get(),
    ]);
    final seatCount =
        ((results[0] as DocumentSnapshot<Map<String, dynamic>>)
            .data()?['seatCount'] as int?) ?? 0;
    final booked = (results[1] as AggregateQuerySnapshot).count ?? 0;
    return (seatCount - booked, seatCount);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(int, int)>(
      future: counts,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Text('Seat availability could not be loaded.');
        }
        if (!snapshot.hasData) return const Text('Counting seats…');
        final (available, total) = snapshot.data!;
        return Text('$available of $total seats available',
            style: const TextStyle(fontWeight: FontWeight.w600));
      },
    );
  }
}
