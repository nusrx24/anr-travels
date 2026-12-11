import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'booking_screen.dart';
import 'common/anr_theme.dart';
import 'common/format.dart';
import 'common/seat_availability.dart';
import 'models/booking.dart';
import 'payment_screen.dart';
import 'search/booking_search.dart';
import 'staff/staff_access.dart';
import 'common/server.dart';

/// The Bookings tab: search and filter bookings across all trips.
///
/// Every list is a bounded server query (25 at a time). Nothing is searched
/// on the device, so results never depend on what happened to be loaded.
class BookingsScreen extends StatefulWidget {
  /// [visit] increases each time the tab is opened; the tab then reloads,
  /// so it never shows results from before the latest bookings were made.
  /// Nothing is queried while [visit] is 0 (tab not opened yet).
  const BookingsScreen({super.key, required this.visit, this.requestedView});
  final int visit;

  /// The list to show on this visit (from Home: e.g. "Refund pending");
  /// null keeps the current choice.
  final BookingView? requestedView;

  @override
  State<BookingsScreen> createState() => _BookingsScreenState();
}

class _Result {
  const _Result(this.booking, this.phase);
  final Booking booking;
  final int phase;
}

class _BookingsScreenState extends State<BookingsScreen> {
  static const pageSize = 25;
  static const localTest = bool.fromEnvironment('USE_FIREBASE_EMULATORS');
  final db = FirebaseFirestore.instance;
  final searchText = TextEditingController();

  SearchMode mode = SearchMode.name;
  BookingView view = BookingView.active;
  String? tripId;
  DateTime? day; // Sri Lankan calendar day, stored as a UTC date.
  String? activeToken;
  String? inputError;

  BookingPager? pager;
  final results = <_Result>[];
  int unreadable = 0;
  bool loading = false;
  String? error;
  int generation = 0;

  List<QueryDocumentSnapshot<Map<String, dynamic>>> trips = [];
  final tripCache = <String, Map<String, dynamic>>{};
  bool? searchIndexReady;
  bool backfilling = false;
  String? backfillMessage;

  @override
  void initState() {
    super.initState();
    if (widget.visit > 0) refreshAll();
  }

  @override
  void didUpdateWidget(BookingsScreen old) {
    super.didUpdateWidget(old);
    if (widget.visit != old.visit) {
      if (widget.requestedView != null) view = widget.requestedView!;
      refreshAll();
    }
  }

  void refreshAll() {
    loadTrips();
    checkSearchIndex();
    runSearch();
  }

  @override
  void dispose() {
    searchText.dispose();
    super.dispose();
  }

  String? get dayKey => day == null
      ? null
      : '${day!.year.toString().padLeft(4, '0')}-'
          '${day!.month.toString().padLeft(2, '0')}-'
          '${day!.day.toString().padLeft(2, '0')}';

  Future<void> loadTrips() async {
    try {
      final snap = await db.collection('trips')
          .orderBy('departureAt', descending: true)
          .limit(50)
          .get(const GetOptions(source: Source.server));
      if (!mounted) return;
      setState(() {
        trips = snap.docs;
        for (final t in snap.docs) {
          tripCache[t.id] = t.data();
        }
      });
    } catch (_) {
      // The trip filter stays unavailable; search still works.
    }
  }

  Future<void> checkSearchIndex() async {
    try {
      final meta = await db.collection('app_meta').doc('booking_search')
          .get(const GetOptions(source: Source.server));
      if (mounted) {
        setState(() => searchIndexReady = meta.data()?['version'] == 1);
      }
    } catch (_) {
      if (mounted) setState(() => searchIndexReady = null);
    }
  }

  /// Starts a new search from the first page.
  Future<void> runSearch() async {
    final text = searchText.text.trim();
    String? token;
    if (text.isNotEmpty) {
      token = queryToken(mode, text);
      if (token == null) {
        setState(() => inputError = switch (mode) {
              SearchMode.name => 'Enter at least 2 letters of the name.',
              SearchMode.phone =>
                'Enter the full phone number, e.g. 0771234567.',
              SearchMode.reference =>
                'Enter the 6-character reference or the full booking ID.',
            });
        return;
      }
    }
    setState(() {
      inputError = null;
      activeToken = token;
      pager = BookingPager(
          queriesFor(view, token: token, tripId: tripId, day: dayKey),
          pageSize: pageSize);
      results.clear();
      unreadable = 0;
      error = null;
      generation++;
    });
    await loadMore();
  }

  Future<void> loadMore() async {
    final current = pager;
    if (current == null || current.done || loading) return;
    final myGeneration = generation;
    setState(() => loading = true);
    try {
      final docs = await current.next(db);
      final phases = List<int>.from(current.lastPhases);
      final missing = docs.map((d) => d.reference.parent.parent!.id)
          .where((id) => !tripCache.containsKey(id)).toSet();
      await Future.wait(missing.map((id) async {
        final t = await db.collection('trips').doc(id)
            .get(const GetOptions(source: Source.server));
        if (t.exists) tripCache[id] = t.data()!;
      }));
      if (!mounted || myGeneration != generation) return;
      setState(() {
        for (var i = 0; i < docs.length; i++) {
          try {
            results.add(_Result(Booking.fromSnapshot(docs[i]), phases[i]));
          } on FormatException {
            unreadable++;
          }
        }
      });
    } on FirebaseException catch (e) {
      if (!mounted || myGeneration != generation) return;
      setState(() => error = switch (e.code) {
            'permission-denied' =>
              'You do not have permission to view bookings.',
            'failed-precondition' =>
              'The database index for this search is missing or still '
                  'building. Deploy firestore.indexes.json, wait a few '
                  'minutes and retry. (${e.message})',
            _ => 'Could not load bookings (${e.code}). Check the connection '
                'and press Retry.',
          });
    } catch (e) {
      if (mounted && myGeneration == generation) {
        setState(() => error = 'Could not load bookings. Press Retry. ($e)');
      }
    } finally {
      if (mounted && myGeneration == generation) {
        setState(() => loading = false);
      }
    }
  }

  Future<void> runBackfill() async {
    if (backfilling) return;
    setState(() {
      backfilling = true;
      backfillMessage = 'Updating search for older bookings…';
    });
    try {
      String? after;
      var trips = 0;
      var updated = 0;
      while (true) {
        final result = await serverAction('backfillBookingSearch',
                timeout: const Duration(seconds: 130))
            .call({'afterTripId': after});
        final data = Map<String, dynamic>.from(result.data as Map);
        trips += (data['tripsScanned'] as num).toInt();
        updated += (data['bookingsUpdated'] as num).toInt();
        if (!mounted) return;
        setState(() => backfillMessage =
            'Checked $trips trips, updated $updated bookings…');
        if (data['done'] == true) break;
        after = data['nextAfterTripId'] as String;
      }
      if (!mounted) return;
      setState(() => backfillMessage =
          'Search is up to date. Checked $trips trips; updated $updated '
          'older bookings. No money, seats or history were changed.');
      await checkSearchIndex();
      await runSearch();
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        setState(() => backfillMessage = 'Search update stopped: '
            '${e.message ?? e.code}. It is safe to run it again.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => backfillMessage = 'Search update result unknown. It '
            'is safe to run it again.');
      }
    } finally {
      if (mounted) setState(() => backfilling = false);
    }
  }

  Future<void> pickDay() async {
    final today = toSriLanka(DateTime.now());
    final shown = day ?? today;
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(shown.year, shown.month, shown.day),
      firstDate: DateTime(today.year - 2),
      lastDate: DateTime(today.year + 3, 12, 31),
      helpText: 'Departure date — Sri Lanka',
    );
    if (picked == null || !mounted) return;
    setState(() {
      day = DateTime.utc(picked.year, picked.month, picked.day);
      tripId = null;
    });
    await runSearch();
  }

  Future<void> openDetails(Booking b) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PaymentScreen(tripId: b.tripId, bookingId: b.id),
    ));
    if (mounted) await runSearch();
  }

  Future<void> openTrip(String id) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => BookingScreen(tripId: id),
    ));
    if (mounted) await runSearch();
  }

  String tripLabel(String id) {
    final t = tripCache[id];
    if (t == null) return 'Trip $id';
    final route = t['route'] is Map ? (t['route'] as Map)['name'] : null;
    final bus = t['bus'] is Map ? (t['bus'] as Map)['registration'] : null;
    return '${formatTimestamp(t['departureAt'])} · ${route ?? 'Route'} · '
        '${bus ?? ''}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: pageBar('Bookings', actions: [
        IconButton(
          onPressed: loading ? null : refreshAll,
          tooltip: 'Refresh',
          icon: const Icon(Icons.refresh),
        ),
      ]),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
            children: [
              if (searchIndexReady == false) searchIndexBanner(theme),
              if (searchIndexReady == true && backfillMessage != null)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.check_circle_outline),
                    title: Semantics(liveRegion: true,
                        child: Text(backfillMessage!)),
                    trailing: IconButton(
                      tooltip: 'Dismiss',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => backfillMessage = null),
                    ),
                  ),
                ),
              searchBox(),
              const SizedBox(height: 12),
              filters(),
              const SizedBox(height: 8),
              Text(
                'Searches every booking on the server, $pageSize at a time. '
                'Name matches the start of the full name or of any one word '
                '(at least 2 letters). Phone needs the full number. '
                'Reference is the 6-character code or the full booking ID. '
                'Sorted by departure, latest first.',
                style: theme.textTheme.bodySmall,
              ),
              if (tripId != null) ...[
                const SizedBox(height: 12),
                tripSummary(tripId!),
              ],
              const SizedBox(height: 12),
              ...resultList(theme),
            ],
          ),
        ),
      ),
    );
  }

  Widget searchIndexBanner(ThemeData theme) => Card(
        color: theme.colorScheme.tertiaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Older bookings are not searchable yet',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const Text('Bookings made before this search was added do not '
                  'appear here until the search update is run once. It only '
                  'adds search information; it does not change money, seats '
                  'or history, and it is safe to repeat.'),
              const SizedBox(height: 8),
              if (backfillMessage != null) Text(backfillMessage!),
              if (!StaffAccess.of(context).isOwner)
                const Text('Only the owner can run the search update. '
                    'Ask the owner.'),
              FilledButton.icon(
                onPressed: backfilling || !localTest ||
                        !StaffAccess.of(context).isOwner
                    ? null : runBackfill,
                icon: const Icon(Icons.manage_search),
                label: Text(backfilling ? 'Updating…' : 'Update search'),
              ),
            ],
          ),
        ),
      );

  Widget searchBox() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedButton<SearchMode>(
            segments: const [
              ButtonSegment(value: SearchMode.name, label: Text('Name'),
                  icon: Icon(Icons.person_search)),
              ButtonSegment(value: SearchMode.phone, label: Text('Phone'),
                  icon: Icon(Icons.phone)),
              ButtonSegment(value: SearchMode.reference,
                  label: Text('Reference'), icon: Icon(Icons.tag)),
            ],
            selected: {mode},
            onSelectionChanged: (s) => setState(() {
              mode = s.first;
              inputError = null;
            }),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TextField(
                controller: searchText,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => runSearch(),
                keyboardType: mode == SearchMode.phone
                    ? TextInputType.phone : TextInputType.text,
                decoration: InputDecoration(
                  labelText: switch (mode) {
                    SearchMode.name => 'Passenger name',
                    SearchMode.phone => 'Phone number',
                    SearchMode.reference => 'Booking reference',
                  },
                  hintText: switch (mode) {
                    SearchMode.name => 'e.g. Fathima',
                    SearchMode.phone => 'e.g. 0771234567',
                    SearchMode.reference => 'e.g. X7K2QD',
                  },
                  errorText: inputError,
                  border: const OutlineInputBorder(),
                  suffixIcon: searchText.text.isEmpty ? null : IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      searchText.clear();
                      runSearch();
                    },
                  ),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: loading ? null : runSearch,
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text('Search'),
              ),
            ),
          ]),
        ],
      );

  Widget filters() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (v, label) in const [
              (BookingView.active, 'Active'),
              (BookingView.refundPending, 'Refund pending'),
              (BookingView.cancelled, 'Cancelled'),
              (BookingView.all, 'All (active first)'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: view == v,
                onSelected: (_) {
                  setState(() => view = v);
                  runSearch();
                },
              ),
          ]),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ActionChip(
                avatar: const Icon(Icons.today, size: 18),
                label: Text(day == null
                    ? 'Any departure date'
                    : 'Departs ${dayKey!.split('-').reversed.join('/')}'),
                onPressed: pickDay,
              ),
              if (day != null)
                IconButton(
                  tooltip: 'Clear date',
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    setState(() => day = null);
                    runSearch();
                  },
                ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: DropdownButtonFormField<String?>(
                  isExpanded: true,
                  initialValue: tripId,
                  key: ValueKey('trip-$tripId-${trips.length}'),
                  decoration: const InputDecoration(
                    labelText: 'Trip',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem(
                        value: null, child: Text('Any trip')),
                    for (final t in trips)
                      DropdownMenuItem(
                        value: t.id,
                        child: Text(tripLabel(t.id),
                            overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (value) {
                    setState(() {
                      tripId = value;
                      if (value != null) day = null;
                    });
                    runSearch();
                  },
                ),
              ),
            ],
          ),
          if (trips.length == 50)
            Text('The trip list shows the latest 50 trips. Use the date '
                'filter for older trips.',
                style: Theme.of(context).textTheme.bodySmall),
        ],
      );

  Widget tripSummary(String id) {
    final t = tripCache[id];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tripLabel(id),
                style: Theme.of(context).textTheme.titleMedium),
            if (t != null)
              Text('Fare per seat ${formatMoney((t['fareMinor'] as int?) ?? 0)}'
                  ' · ${t['status'] == 'open' ? 'Open' : '${t['status']}'}'),
            SeatAvailability(tripId: id),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => openTrip(id),
              icon: const Icon(Icons.event_seat),
              label: const Text('Seat map & new booking'),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> resultList(ThemeData theme) {
    final widgets = <Widget>[];
    final hasSearch = activeToken != null || tripId != null || day != null;
    final kind = switch (view) {
      BookingView.active => 'active ',
      BookingView.refundPending => 'refund-pending ',
      BookingView.cancelled => 'cancelled ',
      BookingView.all => '',
    };
    // Live region: result counts are announced by screen readers.
    widgets.add(Semantics(
      liveRegion: true,
      child: Text(
        results.isEmpty && !loading && error == null
            ? 'No ${kind}bookings ${hasSearch ? 'match' : 'yet'}.'
            : 'Showing ${results.length} $kind'
                'booking${results.length == 1 ? '' : 's'}'
                '${pager?.done == true ? '' : ' so far'}',
        style: theme.textTheme.titleMedium,
      ),
    ));
    if (searchIndexReady == false && results.isEmpty && !loading) {
      widgets.add(const Text('Older bookings will appear after the search '
          'update above.'));
    }
    if (unreadable > 0) {
      widgets.add(Text('$unreadable booking record(s) could not be read and '
          'are not shown. Report this.',
          style: TextStyle(color: theme.colorScheme.error)));
    }
    int? lastPhase;
    for (final r in results) {
      if (view == BookingView.all && r.phase != lastPhase) {
        widgets.add(Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 4),
          child: Text(r.phase == 0 ? 'Active' : 'Cancelled history',
              style: theme.textTheme.titleSmall),
        ));
        lastPhase = r.phase;
      }
      widgets.add(resultCard(r.booking, theme));
    }
    if (error != null) {
      widgets.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(error!, style: TextStyle(color: theme.colorScheme.error)),
      ));
    }
    if (loading) {
      widgets.add(const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      ));
    } else if (error != null) {
      widgets.add(OutlinedButton(onPressed: loadMore,
          child: const Text('Retry')));
    } else if (pager != null && !pager!.done) {
      widgets.add(OutlinedButton(
        onPressed: loadMore,
        child: Text('Load $pageSize more'),
      ));
    } else if (results.isNotEmpty) {
      widgets.add(Padding(
        padding: const EdgeInsets.all(12),
        child: Center(child: Text('End of results',
            style: theme.textTheme.bodySmall)),
      ));
    }
    return widgets;
  }

  Widget resultCard(Booking b, ThemeData theme) {
    return Card(
      color: b.isCancelled ? theme.colorScheme.surfaceContainerHighest : null,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(child: Text(b.passengerName,
                  style: theme.textTheme.titleMedium)),
              Chip(label: Text(bookingStatusLabel(b.status))),
            ]),
            Text(tripLabel(b.tripId)),
            Text('Seats ${b.seats.join(', ')} · ${b.phone} · '
                'Ref ${b.shortRef}'),
            if (b.boardingSummary != null) Text(b.boardingSummary!),
            if (b.dropOffPoint != null) Text('Drop-off: ${b.dropOffPoint}'),
            if (b.notes != null)
              Text('Notes: ${b.notes}',
                  style: const TextStyle(color: AnrColors.muted)),
            if (b.hasCancelledSeats)
              Text('Cancelled seats ${b.cancelledSeats.join(', ')} '
                  '(released)'),
            if (b.isConfirmed)
              Text('Total ${formatMoney(b.totalMinor)} · Received '
                  '${formatMoney(b.paidMinor)} · Balance '
                  '${formatMoney(b.balanceMinor)}'),
            if (b.isConfirmed && b.refundDueMinor > 0)
              Text(b.refundSummary, style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: b.refundPending ? theme.colorScheme.error : null)),
            if (b.isCancelled) ...[
              Text('Cancelled ${formatTimestamp(b.cancelledAt)} · '
                  '${b.cancellationReason ?? 'No reason recorded'}'),
              Text(b.refundSummary, style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: b.refundPending ? theme.colorScheme.error : null)),
            ],
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.tonalIcon(
                onPressed: () => openDetails(b),
                icon: const Icon(Icons.receipt_long),
                label: Text(b.refundPending
                    ? 'Details & record refund'
                    : 'Details & payments'),
              ),
              OutlinedButton.icon(
                onPressed: () => openTrip(b.tripId),
                icon: const Icon(Icons.event_seat),
                label: Text(b.isConfirmed
                    ? 'Trip seats & cancel' : 'Trip seat map'),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}
