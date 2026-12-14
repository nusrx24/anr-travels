import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../common/anr_theme.dart';
import '../common/format.dart';
import '../models/booking.dart';
import '../payment_screen.dart';
import '../search/booking_search.dart';
import '../staff/staff_access.dart';
import 'booking_history.dart';

Widget _entryCard(BuildContext context, HistoryEntry e,
    {String? context2, VoidCallback? onOpen}) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: CorbelGlassPane(
      color: Colors.white,
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          e.title,
          style: const TextStyle(
            fontWeight: FontWeight.w800,
            color: AnrColors.navy,
            fontSize: 14.5,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          '${e.timeLabel} (Sri Lankan time)',
          style: const TextStyle(fontSize: 12, color: AnrColors.muted),
        ),
        if (e.details.isNotEmpty) const SizedBox(height: 6),
        for (final d in e.details)
          Text(d, style: const TextStyle(fontSize: 13)),
        if (context2 != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(context2,
                style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AnrColors.ocean)),
          ),
        const SizedBox(height: 4),
        Text(e.actorIdLabel,
            style: const TextStyle(fontSize: 11.5, color: AnrColors.faint)),
        if (onOpen != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: onOpen,
              icon: const Icon(Icons.open_in_new, size: 17),
              label: const Text('Open booking'),
            ),
          ),
      ]),
    ),
  );
}

/// The activity history of one booking (anyone allowed to view bookings).
class BookingHistoryScreen extends StatefulWidget {
  const BookingHistoryScreen({super.key, required this.tripId,
    required this.bookingId});
  final String tripId;
  final String bookingId;

  @override
  State<BookingHistoryScreen> createState() => _BookingHistoryScreenState();
}

class _BookingHistoryScreenState extends State<BookingHistoryScreen> {
  bool loading = true;
  String? error;
  Booking? booking;
  List<HistoryEntry> entries = [];

  DocumentReference<Map<String, dynamic>> get ref =>
      FirebaseFirestore.instance.collection('trips').doc(widget.tripId)
          .collection('bookings').doc(widget.bookingId);

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() { loading = true; error = null; });
    try {
      const source = GetOptions(source: Source.server);
      // One booking's history is naturally small, so it is read in full.
      final results = await Future.wait([
        ref.get(source),
        ref.collection('events').get(source),
        ref.collection('payments').get(source),
        ref.collection('refunds').get(source),
      ]);
      final snap = results[0] as DocumentSnapshot<Map<String, dynamic>>;
      List<Doc> docs(Object r) => [
        for (final d in (r as QuerySnapshot<Map<String, dynamic>>).docs)
          (id: d.id, data: d.data()),
      ];
      final built = buildBookingHistory(booking: snap.data() ?? {},
          events: docs(results[1]), payments: docs(results[2]),
          refunds: docs(results[3]));
      if (!mounted) return;
      setState(() {
        booking = Booking.fromSnapshot(snap);
        entries = built;
      });
    } on FirebaseException catch (e) {
      if (mounted) {
        setState(() => error = e.code == 'permission-denied'
            ? 'You do not have permission to view this booking.'
            : 'Could not load the history (${e.code}). Refresh.');
      }
    } catch (_) {
      if (mounted) setState(() => error = 'Could not load the history.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = booking;
    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const BarTitle('Activity history'),
          actions: [
            IconButton(
                onPressed: loading ? null : load,
                tooltip: 'Refresh',
                icon: const Icon(Icons.refresh_rounded))
          ],
        ),
        body: loading && b == null
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 700),
                child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
                    children: [
                      if (b != null) ...[
                        CorbelGlassPane(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(b.passengerName,
                                  style: const TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                      color: AnrColors.navy)),
                              const SizedBox(height: 3),
                              Text(
                                'Reference ${b.shortRef} · Seats '
                                '${formatSeats(b.seats)} · '
                                '${bookingStatusLabel(b.status)}',
                                style: const TextStyle(
                                    color: AnrColors.muted,
                                    fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      const Padding(
                        padding: EdgeInsets.only(bottom: 10),
                        child: Text(
                          'Newest first. "Recorded a payment/refund" means '
                          'staff recorded money handled outside the app; the app '
                          'does not move money. Older records may show "Not '
                          'recorded" where a name or time was not saved.',
                          style:
                              TextStyle(fontSize: 12.5, color: AnrColors.muted),
                        ),
                      ),
                      if (error != null)
                        Text(error!,
                            style: const TextStyle(color: AnrColors.down)),
                      if (entries.isEmpty && error == null)
                        const CorbelGlassPane(
                          padding: EdgeInsets.all(20),
                          child: Text('No activity recorded.'),
                        ),
                      for (final e in entries) _entryCard(context, e),
                    ]),
              )),
      ),
    );
  }
}

/// Owner-only: activity across all bookings, newest first, 25 at a time.
class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key});

  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  static const pageSize = 25;
  final db = FirebaseFirestore.instance;
  final reference = TextEditingController();
  late DateTime fromDay; // Sri Lankan calendar days (UTC dates)
  late DateTime toDay;
  String? actorUid;
  String? action;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> staff = [];

  final results = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
  DocumentSnapshot? cursor;
  bool done = false;
  bool loading = false;
  String? error;
  int generation = 0;

  /// Bookings matching a reference (reference mode).
  List<Booking>? referenceMatches;

  @override
  void initState() {
    super.initState();
    final today = toSriLanka(DateTime.now());
    toDay = DateTime.utc(today.year, today.month, today.day);
    fromDay = toDay.subtract(const Duration(days: 6));
    loadStaff();
    search();
  }

  @override
  void dispose() {
    reference.dispose();
    super.dispose();
  }

  Future<void> loadStaff() async {
    try {
      final snap = await db.collection('staff').get();
      if (mounted) {
        setState(() => staff = snap.docs.toList()
          ..sort((a, b) => '${a['name'] ?? ''}'.compareTo('${b['name'] ?? ''}')));
      }
    } catch (_) {
      // The staff filter stays empty; the list still works.
    }
  }

  ActivityQuery get query => ActivityQuery(
        actorUid: actorUid,
        action: action,
        from: fromSriLanka(fromDay.year, fromDay.month, fromDay.day, 0, 0),
        to: fromSriLanka(toDay.year, toDay.month, toDay.day + 1, 0, 0),
      );

  Future<void> search() async {
    final text = reference.text.trim();
    setState(() {
      results.clear();
      cursor = null;
      done = false;
      error = null;
      referenceMatches = null;
      generation++;
    });
    if (text.isNotEmpty) {
      await findReference(text);
    } else {
      await loadMore();
    }
  }

  Future<void> findReference(String text) async {
    final token = referenceQueryToken(text);
    if (token == null) {
      setState(() => error = 'Enter the 6-character reference or the full '
          'booking ID.');
      return;
    }
    setState(() => loading = true);
    try {
      final pager = BookingPager(queriesFor(BookingView.all, token: token),
          pageSize: 10);
      final docs = await pager.next(db);
      if (mounted) {
        setState(() => referenceMatches =
            [for (final d in docs) Booking.fromSnapshot(d)]);
      }
    } catch (e) {
      if (mounted) setState(() => error = 'Could not search ($e).');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> loadMore() async {
    if (loading || done) return;
    final myGeneration = generation;
    setState(() => loading = true);
    try {
      final snap = await query.build(db, after: cursor, limit: pageSize)
          .get(const GetOptions(source: Source.server));
      if (!mounted || myGeneration != generation) return;
      setState(() {
        results.addAll(snap.docs);
        done = snap.docs.length < pageSize;
        if (snap.docs.isNotEmpty) cursor = snap.docs.last;
      });
    } on FirebaseException catch (e) {
      if (mounted && myGeneration == generation) {
        setState(() => error = e.code == 'failed-precondition'
            ? 'A database index for this filter is missing or still '
                'building. Deploy firestore.indexes.json and retry.'
            : 'Could not load activity (${e.code}).');
      }
    } finally {
      if (mounted && myGeneration == generation) {
        setState(() => loading = false);
      }
    }
  }

  Future<void> pickDates() async {
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2024),
      lastDate: DateTime(toSriLanka(DateTime.now()).year + 1, 12, 31),
      initialDateRange: DateTimeRange(
          start: DateTime(fromDay.year, fromDay.month, fromDay.day),
          end: DateTime(toDay.year, toDay.month, toDay.day)),
      helpText: 'Dates in Sri Lankan time',
    );
    if (range == null || !mounted) return;
    setState(() {
      fromDay = DateTime.utc(range.start.year, range.start.month,
          range.start.day);
      toDay = DateTime.utc(range.end.year, range.end.month, range.end.day);
    });
    await search();
  }

  void openBooking(String tripId, String bookingId) {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PaymentScreen(tripId: tripId, bookingId: bookingId)));
  }

  String day(DateTime d) => '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}/${d.year}';

  @override
  Widget build(BuildContext context) {
    if (!StaffAccess.of(context).isOwner) {
      return CorbelBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const BarTitle('Activity history'),
          ),
          body: const Center(
              child: Text('Only the owner can view activity '
                  'across all bookings.')),
        ),
      );
    }
    final theme = Theme.of(context);
    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const BarTitle('Activity history'),
          actions: [
            IconButton(
                onPressed: loading ? null : search,
                tooltip: 'Refresh',
                icon: const Icon(Icons.refresh_rounded)),
          ],
        ),
        body: Center(
            child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
              children: [
                CorbelGlassPane(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Booking activity by all staff, newest first, 25 at a '
                        'time. Staff changes are under Staff & Permissions.',
                        style: TextStyle(
                            fontSize: 12.5,
                            color: AnrColors.muted,
                            fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ActionChip(
                              avatar: const Icon(Icons.date_range, size: 18),
                              label: Text(
                                  '${day(fromDay)} – ${day(toDay)} (Sri Lanka)'),
                              onPressed: pickDates,
                            ),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 260),
                              child: DropdownButtonFormField<String?>(
                                isExpanded: true,
                                initialValue: actorUid,
                                decoration: const InputDecoration(
                                    labelText: 'Staff member',
                                    isDense: true,
                                    filled: true,
                                    fillColor: Colors.white),
                                items: [
                                  const DropdownMenuItem(
                                      value: null, child: Text('All staff')),
                                  for (final s in staff)
                                    DropdownMenuItem(
                                        value: s.id,
                                        child: Text(
                                            '${s['name'] ?? s.id}'
                                            '${s['active'] == true ? '' : ' (access off)'}',
                                            overflow: TextOverflow.ellipsis)),
                                ],
                                onChanged: (v) {
                                  setState(() => actorUid = v);
                                  search();
                                },
                              ),
                            ),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 230),
                              child: DropdownButtonFormField<String?>(
                                isExpanded: true,
                                initialValue: action,
                                decoration: const InputDecoration(
                                    labelText: 'Action',
                                    isDense: true,
                                    filled: true,
                                    fillColor: Colors.white),
                                items: [
                                  for (final a in activityActions)
                                    DropdownMenuItem(
                                        value: a.value, child: Text(a.label)),
                                ],
                                onChanged: (v) {
                                  setState(() => action = v);
                                  search();
                                },
                              ),
                            ),
                          ]),
                      const SizedBox(height: 10),
                      Row(children: [
                        Expanded(
                            child: TextField(
                          controller: reference,
                          decoration: const InputDecoration(
                              labelText: 'Booking reference (optional)',
                              hintText: 'e.g. X7K2QD',
                              isDense: true,
                              filled: true,
                              fillColor: Colors.white),
                          onSubmitted: (_) => search(),
                        )),
                        const SizedBox(width: 8),
                        FilledButton(
                            onPressed: loading ? null : search,
                            child: const Text('Show')),
                      ]),
                      const SizedBox(height: 6),
                      Text(
                          'With a booking reference, that booking\'s full history is '
                          'shown and the date, staff and action filters are not used.',
                          style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
          const SizedBox(height: 12),
          if (error != null)
            Text(error!, style: TextStyle(color: theme.colorScheme.error)),
          if (referenceMatches != null) ...[
            Text(referenceMatches!.isEmpty
                ? 'No booking has this reference.'
                : '${referenceMatches!.length} matching booking(s)',
                style: theme.textTheme.titleMedium),
            for (final b in referenceMatches!)
              Card(child: ListTile(
                title: Text('${b.passengerName} · Ref ${b.shortRef}'),
                subtitle: Text('Seats ${formatSeats(b.seats)} · '
                    '${bookingStatusLabel(b.status)}'),
                trailing: const Icon(Icons.history),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => BookingHistoryScreen(tripId: b.tripId,
                        bookingId: b.id))),
              )),
          ] else ...[
            Semantics(
              liveRegion: true,
              child: Text(results.isEmpty && !loading
                  ? 'No activity for these filters.'
                  : 'Showing ${results.length} event'
                      '${results.length == 1 ? '' : 's'}'
                      '${done ? '' : ' so far'}',
                  style: theme.textTheme.titleMedium),
            ),
            for (final doc in results) eventCard(doc),
            if (loading)
              const Padding(padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()))
            else if (!done && error == null)
              OutlinedButton(onPressed: loadMore,
                  child: const Text('Load 25 more'))
            else if (results.isNotEmpty)
              Center(child: Text('End of results',
                  style: theme.textTheme.bodySmall)),
          ],
        ]),
      )),
      ),
    );
  }

  Widget eventCard(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final booking = doc.reference.parent.parent;
    final trip = booking?.parent.parent;
    final e = describeEvent(doc.id, doc.data());
    final name = doc.data()['passengerName'];
    final ref = doc.data()['shortRef'] ??
        (booking == null ? 'not recorded' : Booking.shortRefOf(booking.id));
    return _entryCard(context, e,
        context2: 'Booking: ${name ?? 'passenger not recorded'} · Ref $ref',
        onOpen: booking == null || trip == null
            ? null : () => openBooking(trip.id, booking.id));
  }
}
