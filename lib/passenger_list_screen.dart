import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'common/anr_theme.dart';
import 'common/format.dart';
import 'common/server.dart';
import 'models/booking.dart';
import 'payment_screen.dart';

enum _PassengerSort { boardingStand, seatNumber }

enum _PassengerFilter { all, notBoarded, boarded, balanceDue }

/// Conductor / boarding manifest for a single trip.
///
/// Lists every confirmed booking with seat numbers, boarding stand & estimated
/// pass-through time, drop-off, phone, balance due, and a one-tap Boarded toggle.
class PassengerListScreen extends StatefulWidget {
  const PassengerListScreen({super.key, required this.tripId});
  final String tripId;

  @override
  State<PassengerListScreen> createState() => _PassengerListScreenState();
}

class _PassengerListScreenState extends State<PassengerListScreen> {
  final db = FirebaseFirestore.instance;
  Map<String, dynamic>? trip;
  List<Booking> bookings = [];
  DateTime? lastSynced;
  bool loading = true;
  String? error;
  final toggling = <String>{};
  _PassengerSort sort = _PassengerSort.boardingStand;
  _PassengerFilter filter = _PassengerFilter.all;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      const source = GetOptions(source: Source.server);
      final tripRef = db.collection('trips').doc(widget.tripId);
      final results = await Future.wait([
        tripRef.get(source),
        tripRef
            .collection('bookings')
            .where('status', isEqualTo: 'confirmed')
            .get(source),
      ]);
      final tripSnap = results[0] as DocumentSnapshot<Map<String, dynamic>>;
      final bookSnap = results[1] as QuerySnapshot<Map<String, dynamic>>;
      final list = <Booking>[];
      for (final doc in bookSnap.docs) {
        try {
          list.add(Booking.fromSnapshot(doc));
        } on FormatException {
          // Skip malformed records.
        }
      }
      if (!mounted) return;
      setState(() {
        trip = tripSnap.data();
        bookings = list;
        lastSynced = DateTime.now();
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = 'Could not load passenger list. Check connection and retry. ($e)';
      });
    }
  }

  Future<void> toggleBoarded(Booking b, bool next) async {
    if (toggling.contains(b.id)) return;
    setState(() => toggling.add(b.id));
    try {
      await serverAction('markBoarded').call({
        'tripId': widget.tripId,
        'bookingId': b.id,
        'boarded': next,
      });
      if (!mounted) return;
      await load();
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not update boarding: ${e.message ?? e.code}'),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update boarding status.')),
      );
    } finally {
      if (mounted) setState(() => toggling.remove(b.id));
    }
  }

  List<Booking> get visibleBookings {
    final filtered = bookings.where((b) {
      return switch (filter) {
        _PassengerFilter.all => true,
        _PassengerFilter.notBoarded => !b.boarded,
        _PassengerFilter.boarded => b.boarded,
        _PassengerFilter.balanceDue => b.balanceMinor > 0,
      };
    }).toList();

    filtered.sort((a, b) {
      if (sort == _PassengerSort.seatNumber) {
        final sa = a.seats.isEmpty ? 999 : a.seats.first;
        final sb = b.seats.isEmpty ? 999 : b.seats.first;
        return sa.compareTo(sb);
      }
      // Sort by estimated boarding time, then boarding stand name, then seat.
      final ta = a.boardingTimeAt?.millisecondsSinceEpoch ?? 0;
      final tb = b.boardingTimeAt?.millisecondsSinceEpoch ?? 0;
      if (ta != tb) return ta.compareTo(tb);
      final pa = (a.boardingPoint ?? '').toLowerCase();
      final pb = (b.boardingPoint ?? '').toLowerCase();
      if (pa != pb) return pa.compareTo(pb);
      final sa = a.seats.isEmpty ? 999 : a.seats.first;
      final sb = b.seats.isEmpty ? 999 : b.seats.first;
      return sa.compareTo(sb);
    });
    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    final route =
        trip?['route'] is Map ? trip!['route'] as Map : const <String, dynamic>{};
    final bus =
        trip?['bus'] is Map ? trip!['bus'] as Map : const <String, dynamic>{};
    final totalSeats = bookings.fold<int>(0, (s, b) => s + b.seats.length);
    final boardedSeats = bookings
        .where((b) => b.boarded)
        .fold<int>(0, (s, b) => s + b.seats.length);
    final balanceDueTotal =
        bookings.fold<int>(0, (s, b) => s + b.balanceMinor);
    final items = visibleBookings;

    return Scaffold(
      appBar: AppBar(
        title: const BarTitle('Passenger list'),
        actions: [
          IconButton(
            onPressed: loading ? null : load,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh passenger list',
          ),
        ],
      ),
      body: loading && trip == null
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(builder: (context, box) {
              final wide = box.maxWidth >= 980;
              final twoCol = box.maxWidth >= 1040;
              final maxW = wide ? 1240.0 : 760.0;
              final hPad = wide ? 28.0 : 16.0;
              final innerWidth = box.maxWidth.clamp(0, maxW) - (hPad * 2);
              final cardWidth =
                  twoCol ? ((innerWidth - 16) / 2).floorToDouble() : null;
              return Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxW),
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(hPad, 20, hPad, 32),
                    children: [
                      if (trip != null)
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            gradient: const LinearGradient(
                              colors: [AnrColors.navy, AnrColors.navyLight],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${route['name'] ?? 'Trip'}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Departs ${formatTimestamp(trip!['departureAt'])} · '
                                '${bus['registration'] ?? ''}',
                                style:
                                    const TextStyle(color: Color(0xFFD6E2F0)),
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 18,
                                runSpacing: 6,
                                children: [
                                  Text(
                                    'Boarded: $boardedSeats / $totalSeats seats',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    'Balance to collect: '
                                    '${formatMoney(balanceDueTotal)}',
                                    style: const TextStyle(
                                      color: AnrColors.cyan,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                              if (lastSynced != null) ...[
                                const SizedBox(height: 6),
                                Text(
                                  'Last synced: '
                                  '${formatSriLankaDateTime(lastSynced!)} '
                                  '(Sri Lankan time)',
                                  style: const TextStyle(
                                    color: Color(0xFFB7C7DB),
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      const SizedBox(height: 14),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SegmentedButton<_PassengerSort>(
                            segments: const [
                              ButtonSegment(
                                value: _PassengerSort.boardingStand,
                                label: Text('By stand & time'),
                                icon: Icon(Icons.schedule_outlined, size: 18),
                              ),
                              ButtonSegment(
                                value: _PassengerSort.seatNumber,
                                label: Text('By seat'),
                                icon: Icon(Icons.event_seat_outlined, size: 18),
                              ),
                            ],
                            selected: {sort},
                            onSelectionChanged: (v) =>
                                setState(() => sort = v.first),
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              for (final (f, label) in const [
                                (_PassengerFilter.all, 'All'),
                                (_PassengerFilter.notBoarded, 'Not boarded'),
                                (_PassengerFilter.boarded, 'Boarded'),
                                (_PassengerFilter.balanceDue, 'Balance due'),
                              ])
                                ChoiceChip(
                                  label: Text(label),
                                  selected: filter == f,
                                  onSelected: (_) =>
                                      setState(() => filter = f),
                                ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (items.isEmpty)
                        const Card(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('No passengers match this filter.'),
                          ),
                        )
                      else if (cardWidth != null)
                        Wrap(
                          spacing: 16,
                          runSpacing: 12,
                          children: [
                            for (final b in items)
                              SizedBox(
                                width: cardWidth,
                                child: _passengerCard(b),
                              ),
                          ],
                        )
                      else
                        for (final b in items) _passengerCard(b),
                    ],
                  ),
                ),
              );
            }),
    );
  }

  Widget _passengerCard(Booking b) {
    final busy = toggling.contains(b.id);
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: b.boarded ? const Color(0xFFF0FAF4) : null,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: AnrColors.navy,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    b.seats
                        .map((n) => n.toString().padLeft(2, '0'))
                        .join(', '),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        b.passengerName,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                          color: AnrColors.navy,
                        ),
                      ),
                      Text('${b.phone} · Ref ${b.shortRef}'),
                    ],
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: busy ? null : () => toggleBoarded(b, !b.boarded),
                  icon: busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          b.boarded
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                        ),
                  label: Text(b.boarded ? 'Boarded' : 'Mark boarded'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (b.boardingSummary != null)
              Text(
                b.boardingSummary!,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            if (b.dropOffPoint != null) Text('Drop-off: ${b.dropOffPoint}'),
            if (b.notes != null)
              Text(
                'Note: ${b.notes}',
                style: const TextStyle(color: AnrColors.muted),
              ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    b.balanceMinor > 0
                        ? 'Balance due: ${formatMoney(b.balanceMinor)}'
                        : 'Fully paid (${formatMoney(b.paidMinor)})',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: b.balanceMinor > 0
                          ? colors.error
                          : const Color(0xFF146C43),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => PaymentScreen(
                          tripId: widget.tripId,
                          bookingId: b.id,
                        ),
                      ),
                    );
                    if (mounted) await load();
                  },
                  child: const Text('Payments / Details'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

