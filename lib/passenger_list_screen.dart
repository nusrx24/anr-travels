import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'common/anr_theme.dart';
import 'common/format.dart';
import 'common/server.dart';
import 'fleet/bus_crew_widgets.dart';
import 'models/booking.dart';
import 'payment_screen.dart';

enum _PassengerSort { boardingStand, seatNumber }

enum _PassengerFilter { all, notBoarded, boarded, balanceDue }

/// Conductor / boarding manifest for a single trip.
///
/// Designed for one-handed phone use at the bus door: high-contrast boarding
/// progress bar, instant seat/name/stand search, one-tap Call, balance check,
/// and thumb-friendly Boarded toggles.
class PassengerListScreen extends StatefulWidget {
  const PassengerListScreen({super.key, required this.tripId});
  final String tripId;

  @override
  State<PassengerListScreen> createState() => _PassengerListScreenState();
}

class _PassengerListScreenState extends State<PassengerListScreen> {
  final db = FirebaseFirestore.instance;
  final searchCtrl = TextEditingController();
  Map<String, dynamic>? trip;
  List<Booking> bookings = [];
  DateTime? lastSynced;
  bool loading = true;
  String? error;
  String searchQuery = '';
  final toggling = <String>{};
  _PassengerSort sort = _PassengerSort.boardingStand;
  _PassengerFilter filter = _PassengerFilter.all;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    searchCtrl.dispose();
    super.dispose();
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
        error =
            'Could not load passenger list. Check connection and retry. ($e)';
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

  Future<void> _callPassenger(String phone) async {
    final clean = formatLocalSriLankanPhone(phone).replaceAll(' ', '');
    if (clean.isEmpty) return;
    final uri = Uri(scheme: 'tel', path: clean);
    try {
      await launchUrl(uri);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Call passenger: $clean')),
      );
    }
  }

  List<Booking> get visibleBookings {
    final q = searchQuery.trim().toLowerCase();
    final qDigits = q.replaceAll(RegExp(r'\D'), '');
    final filtered = bookings.where((b) {
      final matchesFilter = switch (filter) {
        _PassengerFilter.all => true,
        _PassengerFilter.notBoarded => !b.boarded,
        _PassengerFilter.boarded => b.boarded,
        _PassengerFilter.balanceDue => b.balanceMinor > 0,
      };
      if (!matchesFilter) return false;
      if (q.isEmpty) return true;
      if (b.passengerName.toLowerCase().contains(q) ||
          b.shortRef.toLowerCase().contains(q) ||
          (b.boardingPoint ?? '').toLowerCase().contains(q) ||
          (b.dropOffPoint ?? '').toLowerCase().contains(q)) {
        return true;
      }
      if (qDigits.isNotEmpty) {
        if (b.phone.replaceAll(RegExp(r'\D'), '').contains(qDigits)) {
          return true;
        }
        final seatNum = int.tryParse(qDigits);
        if (b.seats.any((s) =>
            (seatNum != null && s == seatNum) ||
            s.toString().padLeft(2, '0') == qDigits)) {
          return true;
        }
      }
      return false;
    }).toList();

    filtered.sort((a, b) {
      if (sort == _PassengerSort.seatNumber) {
        final sa = a.seats.isEmpty ? 999 : a.seats.first;
        final sb = b.seats.isEmpty ? 999 : b.seats.first;
        return sa.compareTo(sb);
      }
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
    final progress = totalSeats <= 0 ? 0.0 : boardedSeats / totalSeats;
    final balanceDueTotal =
        bookings.fold<int>(0, (s, b) => s + b.balanceMinor);
    final waitingCount = bookings.where((b) => !b.boarded).length;
    final boardedCount = bookings.where((b) => b.boarded).length;
    final dueCount = bookings.where((b) => b.balanceMinor > 0).length;
    final items = visibleBookings;

    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const BarTitle('Passenger list'),
          actions: [
            IconButton(
              onPressed: loading ? null : load,
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'Refresh passenger list',
            ),
          ],
        ),
        body: loading && trip == null
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(builder: (context, box) {
                final wide = box.maxWidth >= 980;
                final twoCol = box.maxWidth >= 1020;
                final maxW = wide ? 1240.0 : 760.0;
                final hPad = wide ? 28.0 : 14.0;
                final innerWidth = box.maxWidth.clamp(0, maxW) - (hPad * 2);
                final cardWidth =
                    twoCol ? ((innerWidth - 16) / 2).floorToDouble() : null;
                return RefreshIndicator(
                  onRefresh: load,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxW),
                      child: ListView(
                        padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 32),
                        children: [
                          if (trip != null)
                            Container(
                              padding: const EdgeInsets.all(18),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(22),
                                gradient: const LinearGradient(
                                  colors: [
                                    AnrColors.navy,
                                    AnrColors.ocean,
                                    Color(0xFF1A5CB8),
                                  ],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                ),
                                border: Border.all(
                                    color: const Color(0x4438BDF8)),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x2E0A2240),
                                    blurRadius: 24,
                                    offset: Offset(0, 12),
                                  ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 6,
                                    alignment: WrapAlignment.spaceBetween,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Text(
                                            'CONDUCTOR BOARDING MANIFEST',
                                            style: TextStyle(
                                              color: AnrColors.tileSky,
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: 1.1,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            '${route['name'] ?? 'Trip'}',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 21,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: -0.3,
                                            ),
                                          ),
                                        ],
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: balanceDueTotal > 0
                                              ? const Color(0x33F59E0B)
                                              : const Color(0x3310B981),
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          border: Border.all(
                                            color: balanceDueTotal > 0
                                                ? const Color(0x77FBBF24)
                                                : const Color(0x7734D399),
                                          ),
                                        ),
                                        child: Text(
                                          balanceDueTotal > 0
                                              ? 'Due ${formatMoney(balanceDueTotal)}'
                                              : 'All fares collected',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Departs ${formatTimestamp(trip!['departureAt'])} · '
                                    '${bus['registration'] ?? ''}',
                                    style: const TextStyle(
                                        color: Color(0xFFD6E2F0), fontSize: 13),
                                  ),
                                  const SizedBox(height: 10),
                                  CrewAssignmentRow(
                                    crew: BusCrewAssignment.fromMap(bus),
                                    dark: true,
                                  ),
                                  const SizedBox(height: 14),
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: const Color(0x20FFFFFF),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                          color: const Color(0x33FFFFFF)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                'Boarded: $boardedSeats / $totalSeats seats',
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 13.5,
                                                ),
                                              ),
                                            ),
                                            Text(
                                              '${(progress * 100).round()}%',
                                              style: const TextStyle(
                                                color: Color(0xFF7DD3FC),
                                                fontWeight: FontWeight.w800,
                                                fontSize: 13,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 7),
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          child: LinearProgressIndicator(
                                            value: progress,
                                            minHeight: 7,
                                            backgroundColor:
                                                const Color(0x30FFFFFF),
                                            color: const Color(0xFF38BDF8),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (lastSynced != null) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      'Synced ${formatSriLankaDateTime(lastSynced!)} (Sri Lankan time)',
                                      style: const TextStyle(
                                        color: Color(0xFFB7C7DB),
                                        fontSize: 11.5,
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
                              child: CorbelGlassPane(
                                color: AnrColors.downSoft,
                                padding: const EdgeInsets.all(12),
                                child: Text(
                                  error!,
                                  style: const TextStyle(
                                    color: AnrColors.down,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          // Search + filter + sort bar
                          CorbelGlassPane(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                TextField(
                                  controller: searchCtrl,
                                  onChanged: (v) =>
                                      setState(() => searchQuery = v),
                                  decoration: InputDecoration(
                                    hintText:
                                        'Find seat #, name, stand, or phone…',
                                    prefixIcon:
                                        const Icon(Icons.search_rounded),
                                    suffixIcon: searchQuery.isNotEmpty
                                        ? IconButton(
                                            tooltip: 'Clear search',
                                            onPressed: () {
                                              searchCtrl.clear();
                                              setState(
                                                  () => searchQuery = '');
                                            },
                                            icon:
                                                const Icon(Icons.close_rounded),
                                          )
                                        : null,
                                    contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 10),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    CorbelSegmented<_PassengerFilter>(
                                      items: const [
                                        (
                                          id: _PassengerFilter.all,
                                          label: 'All'
                                        ),
                                        (
                                          id: _PassengerFilter.notBoarded,
                                          label: 'Waiting'
                                        ),
                                        (
                                          id: _PassengerFilter.boarded,
                                          label: 'Boarded'
                                        ),
                                        (
                                          id: _PassengerFilter.balanceDue,
                                          label: 'Due'
                                        ),
                                      ],
                                      value: filter,
                                      counts: {
                                        _PassengerFilter.all: bookings.length,
                                        _PassengerFilter.notBoarded:
                                            waitingCount,
                                        _PassengerFilter.boarded: boardedCount,
                                        _PassengerFilter.balanceDue: dueCount,
                                      },
                                      onChanged: (f) =>
                                          setState(() => filter = f),
                                    ),
                                    CorbelSegmented<_PassengerSort>(
                                      items: const [
                                        (
                                          id: _PassengerSort.boardingStand,
                                          label: 'By stand'
                                        ),
                                        (
                                          id: _PassengerSort.seatNumber,
                                          label: 'By seat'
                                        ),
                                      ],
                                      value: sort,
                                      onChanged: (s) =>
                                          setState(() => sort = s),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          if (items.isEmpty)
                            CorbelGlassPane(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                searchQuery.isEmpty
                                    ? 'No passengers match this filter.'
                                    : 'No passengers found for "$searchQuery".',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: AnrColors.muted),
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
                            for (final b in items)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: _passengerCard(b),
                              ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
      ),
    );
  }

  Widget _passengerCard(Booking b) {
    final busy = toggling.contains(b.id);
    final localPhone = formatLocalSriLankanPhone(b.phone);
    return CorbelGlassPane(
      color: b.boarded ? const Color(0xF0ECFDF5) : Colors.white,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: b.boarded ? AnrColors.up : AnrColors.navy,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Text(
                  b.seats.map((n) => n.toString().padLeft(2, '0')).join(', '),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                  ),
                ),
              ),
              const SizedBox(width: 10),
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
                    const SizedBox(height: 2),
                    Text(
                      '$localPhone · #${b.shortRef}',
                      style: const TextStyle(
                        color: AnrColors.muted,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              if (localPhone.isNotEmpty)
                IconButton(
                  tooltip: 'Call $localPhone',
                  style: IconButton.styleFrom(
                    backgroundColor: AnrColors.tileSky,
                    foregroundColor: AnrColors.ocean,
                  ),
                  onPressed: () => _callPassenger(b.phone),
                  icon: const Icon(Icons.call_rounded, size: 19),
                ),
            ],
          ),
          if (b.boardingSummary != null || b.dropOffPoint != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF3F7FD),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: const Color(0xFFD6E4F7)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (b.boardingSummary != null)
                    Text(
                      b.boardingSummary!,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                        color: AnrColors.navy,
                      ),
                    ),
                  if (b.dropOffPoint != null)
                    Text(
                      'Drop-off: ${b.dropOffPoint}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AnrColors.muted,
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (b.notes != null) ...[
            const SizedBox(height: 6),
            Text(
              'Note: ${b.notes}',
              style: const TextStyle(color: AnrColors.muted, fontSize: 12.5),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: b.balanceMinor > 0
                      ? AnrColors.downSoft
                      : AnrColors.upSoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  b.balanceMinor > 0
                      ? 'Due ${formatMoney(b.balanceMinor)}'
                      : 'Paid ${formatMoney(b.paidMinor)}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: b.balanceMinor > 0 ? AnrColors.down : AnrColors.up,
                  ),
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton(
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
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    child: Text(b.balanceMinor > 0 ? 'Collect' : 'Details'),
                  ),
                  FilledButton.icon(
                    onPressed:
                        busy ? null : () => toggleBoarded(b, !b.boarded),
                    style: FilledButton.styleFrom(
                      backgroundColor:
                          b.boarded ? AnrColors.up : AnrColors.blue,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    icon: busy
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(
                            b.boarded
                                ? Icons.check_circle_rounded
                                : Icons.how_to_reg_rounded,
                            size: 17,
                          ),
                    label: Text(b.boarded ? 'Boarded ✓' : 'Mark boarded'),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
