import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../fleet/maintenance_screen.dart';
import 'anr_theme.dart';

/// "X of Y seats available" for an opened trip, using a server-side count of
/// its seat reservations (one aggregation read, no documents downloaded).
class SeatAvailability extends StatefulWidget {
  const SeatAvailability({super.key, required this.tripId});
  final String tripId;

  @override
  State<SeatAvailability> createState() => _SeatAvailabilityState();
}

class _SeatAvailabilityState extends State<SeatAvailability> {
  late Future<(int, int, String?)> counts = load();

  @override
  void didUpdateWidget(SeatAvailability old) {
    super.didUpdateWidget(old);
    if (old.tripId != widget.tripId) counts = load();
  }

  Future<(int, int, String?)> load() async {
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
    final hold = await maintenanceHoldReason(
        (results[0] as DocumentSnapshot<Map<String, dynamic>>).data() ??
            const {});
    return (seatCount - booked, seatCount, hold);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(int, int, String?)>(
      future: counts,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Text('Seat availability could not be loaded.');
        }
        if (!snapshot.hasData) return const Text('Counting seats…');
        final (available, total, hold) = snapshot.data!;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$available of $total seats available',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          if (total > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: ExcludeSemantics(child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: (total - available) / total, minHeight: 7,
                  color: AnrColors.blue,
                  backgroundColor: const Color(0xFFE1E8F1),
                ),
              )),
            ),
          if (hold != null)
            Text('NEEDS ATTENTION: $hold', style: TextStyle(
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.error)),
        ]);
      },
    );
  }
}
