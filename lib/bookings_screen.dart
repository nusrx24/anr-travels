import 'dart:async';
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
  Timer? _debounce;

  SearchMode mode = SearchMode.name;
  BookingView view = BookingView.active;
  String? tripId;
  DateTime? day; // Sri Lankan calendar day, stored as a UTC date.
  String? activeToken;
  String activeQueryLabel = '';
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
    if (localTest) checkSearchIndex();
    runSearch();
  }

  @override
  void dispose() {
    _debounce?.cancel();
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
      final snap = await db
          .collection('trips')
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
      final meta = await db
          .collection('app_meta')
          .doc('booking_search')
          .get(const GetOptions(source: Source.server));
      if (mounted) {
        setState(() => searchIndexReady = meta.data()?['version'] == 1);
      }
    } catch (_) {
      if (mounted) setState(() => searchIndexReady = null);
    }
  }

  void _onSearchChanged(String raw) {
    setState(() => inputError = null);
    _debounce?.cancel();
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      if (activeToken != null) {
        _debounce = Timer(const Duration(milliseconds: 200), () {
          if (mounted) runSearch(fromTyping: true);
        });
      }
      return;
    }
    final readyToken = queryToken(mode, trimmed);
    if (readyToken != null) {
      _debounce = Timer(const Duration(milliseconds: 350), () {
        if (mounted) runSearch(fromTyping: true);
      });
    }
  }

  /// Starts a new search from the first page.
  Future<void> runSearch({bool fromTyping = false}) async {
    _debounce?.cancel();
    final text = searchText.text.trim();
    String? token;
    if (text.isNotEmpty) {
      token = queryToken(mode, text);
      if (token == null) {
        if (!fromTyping) {
          setState(() => inputError = switch (mode) {
                SearchMode.name => 'Enter at least 2 letters of the name.',
                SearchMode.phone =>
                  'Enter the full phone number, e.g. 0771234567.',
                SearchMode.reference =>
                  'Enter the 6-character reference or the full booking ID.',
              });
        }
        return;
      }
    }
    setState(() {
      inputError = null;
      activeToken = token;
      activeQueryLabel = token == null ? '' : text;
      pager = BookingPager(
        queriesFor(view, token: token, tripId: tripId, day: dayKey),
        pageSize: pageSize,
      );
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
      final missing = docs
          .map((d) => d.reference.parent.parent!.id)
          .where((id) => !tripCache.containsKey(id))
          .toSet();
      await Future.wait(missing.map((id) async {
        final t = await db
            .collection('trips')
            .doc(id)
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
      var tripsCount = 0;
      var updated = 0;
      while (true) {
        final result = await serverAction('backfillBookingSearch',
                timeout: const Duration(seconds: 130))
            .call({'afterTripId': after});
        final data = Map<String, dynamic>.from(result.data as Map);
        tripsCount += (data['tripsScanned'] as num).toInt();
        updated += (data['bookingsUpdated'] as num).toInt();
        if (!mounted) return;
        setState(() => backfillMessage =
            'Checked $tripsCount trips, updated $updated bookings…');
        if (data['done'] == true) break;
        after = data['nextAfterTripId'] as String;
      }
      if (!mounted) return;
      setState(() => backfillMessage =
          'Search is up to date. Checked $tripsCount trips; updated $updated '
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
    return '${formatTimestamp(t['departureAt'])} · ${route ?? 'Route'}'
        '${bus != null && '$bus'.isNotEmpty ? ' · $bus' : ''}';
  }

  void _showSearchTips() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('How search works'),
        content: const Text(
          '• Searches all bookings on the server, 25 at a time.\n'
          '• Name: starts searching automatically after 2+ letters '
          '(matches start of full name or any word).\n'
          '• Phone: enter the full mobile number (e.g. 0771234567).\n'
          '• Reference: enter the 6-character code (e.g. QCQLW1) or full ID.\n'
          '• Results are sorted by departure time, newest first.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: pageBar('Bookings', actions: [
        IconButton(
          onPressed: _showSearchTips,
          tooltip: 'How search works',
          icon: const Icon(Icons.help_outline),
        ),
        IconButton(
          onPressed: loading ? null : refreshAll,
          tooltip: 'Refresh',
          icon: const Icon(Icons.refresh),
        ),
      ]),
      body: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 980;
        final twoCol = box.maxWidth >= 1040;
        final maxW = wide ? 1320.0 : 760.0;
        final hPad = wide ? 28.0 : 16.0;
        final innerWidth = box.maxWidth.clamp(0, maxW) - (hPad * 2);
        final cardWidth = twoCol ? ((innerWidth - 16) / 2).floorToDouble() : null;

        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxW),
            child: ListView(
              padding: EdgeInsets.fromLTRB(hPad, 20, hPad, 48),
              children: [
                if (localTest && searchIndexReady == false)
                  searchIndexBanner(theme),
                if (localTest &&
                    searchIndexReady == true &&
                    backfillMessage != null)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.check_circle_outline),
                      title: Semantics(
                        liveRegion: true,
                        child: Text(backfillMessage!),
                      ),
                      trailing: IconButton(
                        tooltip: 'Dismiss',
                        icon: const Icon(Icons.close),
                        onPressed: () =>
                            setState(() => backfillMessage = null),
                      ),
                    ),
                  ),
                _commandCard(wide),
                if (tripId != null) ...[
                  const SizedBox(height: 16),
                  tripSummary(tripId!),
                ],
                const SizedBox(height: 18),
                ...resultList(theme, cardWidth),
              ],
            ),
          ),
        );
      }),
    );
  }

  Widget _commandCard(bool wide) {
    final modeButtons = SegmentedButton<SearchMode>(
      segments: const [
        ButtonSegment(
          value: SearchMode.name,
          label: Text('Name'),
          icon: Icon(Icons.person_search_outlined),
        ),
        ButtonSegment(
          value: SearchMode.phone,
          label: Text('Phone'),
          icon: Icon(Icons.phone_outlined),
        ),
        ButtonSegment(
          value: SearchMode.reference,
          label: Text('Ref'),
          icon: Icon(Icons.tag),
        ),
      ],
      selected: {mode},
      onSelectionChanged: (s) {
        setState(() {
          mode = s.first;
          inputError = null;
        });
        if (searchText.text.trim().isNotEmpty) {
          runSearch(fromTyping: true);
        }
      },
    );

    final searchField = TextField(
      controller: searchText,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => runSearch(),
      keyboardType:
          mode == SearchMode.phone ? TextInputType.phone : TextInputType.text,
      decoration: InputDecoration(
        isDense: true,
        prefixIcon: const Icon(Icons.search, color: AnrColors.muted),
        labelText: switch (mode) {
          SearchMode.name => 'Search by passenger name (2+ letters)',
          SearchMode.phone => 'Search by full phone number',
          SearchMode.reference => 'Search by 6-char reference or ID',
        },
        hintText: switch (mode) {
          SearchMode.name => 'Type a name e.g. Nusair, Fathima…',
          SearchMode.phone => 'e.g. 0773457424',
          SearchMode.reference => 'e.g. QCQLW1',
        },
        errorText: inputError,
        suffixIcon: searchText.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.clear),
                onPressed: () {
                  searchText.clear();
                  runSearch();
                },
              ),
      ),
      onChanged: _onSearchChanged,
    );

    final searchButton = FilledButton.icon(
      onPressed: loading ? null : () => runSearch(),
      icon: const Icon(Icons.search, size: 20),
      label: const Text('Search'),
    );

    final viewChips = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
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
      ],
    );

    final scopeFilters = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ActionChip(
          avatar: const Icon(Icons.calendar_today_outlined, size: 17),
          label: Text(
            day == null
                ? 'Any date'
                : 'Departs ${dayKey!.split('-').reversed.join('/')}',
          ),
          onPressed: pickDay,
        ),
        if (day != null)
          IconButton(
            tooltip: 'Clear date',
            icon: const Icon(Icons.close, size: 20),
            onPressed: () {
              setState(() => day = null);
              runSearch();
            },
          ),
        ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: wide ? 240 : 200,
            maxWidth: wide ? 320 : 540,
          ),
          child: DropdownButtonFormField<String?>(
            isExpanded: true,
            initialValue: tripId,
            key: ValueKey('trip-$tripId-${trips.length}'),
            decoration: const InputDecoration(
              labelText: 'Filter by trip',
              isDense: true,
              contentPadding:
                  EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            items: [
              const DropdownMenuItem(value: null, child: Text('All trips')),
              for (final t in trips)
                DropdownMenuItem(
                  value: t.id,
                  child: Text(tripLabel(t.id), overflow: TextOverflow.ellipsis),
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
    );

    return Container(
      padding: EdgeInsets.all(wide ? 18 : 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFDDE4EE)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x120B2545),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                modeButtons,
                const SizedBox(width: 14),
                Expanded(child: searchField),
                const SizedBox(width: 12),
                SizedBox(height: 50, child: searchButton),
              ],
            )
          else ...[
            modeButtons,
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: searchField),
                const SizedBox(width: 8),
                SizedBox(height: 48, child: searchButton),
              ],
            ),
          ],
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1),
          ),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: viewChips),
                const SizedBox(width: 12),
                scopeFilters,
              ],
            )
          else ...[
            viewChips,
            const SizedBox(height: 10),
            scopeFilters,
          ],
        ],
      ),
    );
  }

  Widget searchIndexBanner(ThemeData theme) => Card(
        margin: const EdgeInsets.only(bottom: 14),
        color: theme.colorScheme.tertiaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Older bookings are not searchable yet',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const Text(
                'Bookings made before this search was added do not appear '
                'here until the search update is run once.',
              ),
              const SizedBox(height: 8),
              if (backfillMessage != null) Text(backfillMessage!),
              FilledButton.icon(
                onPressed:
                    backfilling || !StaffAccess.of(context).isOwner
                        ? null
                        : runBackfill,
                icon: const Icon(Icons.manage_search),
                label: Text(backfilling ? 'Updating…' : 'Update search'),
              ),
            ],
          ),
        ),
      );

  Widget tripSummary(String id) {
    final t = tripCache[id];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: const LinearGradient(
          colors: [AnrColors.navy, AnrColors.navyLight],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tripLabel(id),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (t != null)
                Text(
                  'Fare ${formatMoney((t['fareMinor'] as int?) ?? 0)} · '
                  '${t['status'] == 'open' ? 'Open for bookings' : '${t['status']}'}',
                  style: const TextStyle(color: Color(0xFFD6E2F0)),
                ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DefaultTextStyle(
                style: const TextStyle(color: AnrColors.cyan),
                child: SeatAvailability(tripId: id),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: () => openTrip(id),
                icon: const Icon(Icons.event_seat),
                label: const Text('Seat map & new booking'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> resultList(ThemeData theme, double? cardWidth) {
    final widgets = <Widget>[];
    final hasQuery = activeToken != null;
    final hasAnyFilter = hasQuery || tripId != null || day != null;
    final kind = switch (view) {
      BookingView.active => 'active ',
      BookingView.refundPending => 'refund-pending ',
      BookingView.cancelled => 'cancelled ',
      BookingView.all => '',
    };

    final totalShown = results.fold<int>(0, (s, r) => s + r.booking.totalMinor);
    final paidShown = results.fold<int>(0, (s, r) => s + r.booking.paidMinor);
    final balShown = results.fold<int>(0, (s, r) => s + r.booking.balanceMinor);

    widgets.add(
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Semantics(
              liveRegion: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    results.isEmpty && !loading && error == null
                        ? 'No ${kind}bookings ${hasAnyFilter ? 'match' : 'yet'}'
                        : 'Showing ${results.length} $kind'
                            'booking${results.length == 1 ? '' : 's'}'
                            '${pager?.done == true ? '' : ' so far'}',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: AnrColors.navy,
                    ),
                  ),
                  if (hasQuery) ...[
                    const SizedBox(width: 10),
                    InputChip(
                      label: Text('Matching "$activeQueryLabel"'),
                      onDeleted: () {
                        searchText.clear();
                        runSearch();
                      },
                    ),
                  ],
                ],
              ),
            ),
            if (results.isNotEmpty)
              Wrap(
                spacing: 16,
                runSpacing: 4,
                children: [
                  _summaryStat('Total', formatMoney(totalShown), AnrColors.navy),
                  _summaryStat(
                      'Received', formatMoney(paidShown), const Color(0xFF146C43)),
                  if (balShown > 0)
                    _summaryStat('Balance', formatMoney(balShown),
                        theme.colorScheme.error),
                ],
              ),
          ],
        ),
      ),
    );

    if (unreadable > 0) {
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            '$unreadable booking record(s) could not be read and are not shown.',
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ),
      );
    }

    if (results.isEmpty && !loading && error == null) {
      widgets.add(
        Card(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              children: [
                const Icon(Icons.search_off_outlined,
                    size: 44, color: AnrColors.muted),
                const SizedBox(height: 10),
                Text(
                  hasQuery
                      ? 'No $kind bookings matched "$activeQueryLabel".'
                      : 'No $kind bookings found for the selected filters.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AnrColors.navy,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Try checking All (active + cancelled) or clearing a date/trip filter.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AnrColors.muted),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    if (view != BookingView.all)
                      FilledButton.tonal(
                        onPressed: () {
                          setState(() => view = BookingView.all);
                          runSearch();
                        },
                        child: const Text('Search in All bookings'),
                      ),
                    if (hasAnyFilter)
                      OutlinedButton(
                        onPressed: () {
                          setState(() {
                            searchText.clear();
                            day = null;
                            tripId = null;
                          });
                          runSearch();
                        },
                        child: const Text('Clear all filters'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    } else if (view == BookingView.all && cardWidth != null) {
      final activeItems = results.where((r) => r.phase == 0).toList();
      final cancelledItems = results.where((r) => r.phase != 0).toList();
      for (final (label, group) in [
        ('Active bookings', activeItems),
        ('Cancelled history', cancelledItems),
      ]) {
        if (group.isEmpty) continue;
        widgets.add(Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 10),
          child: Text(
            label,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: AnrColors.muted,
            ),
          ),
        ));
        widgets.add(
          Wrap(
            spacing: 16,
            runSpacing: 14,
            children: [
              for (final r in group)
                SizedBox(
                  width: cardWidth,
                  child: resultCard(r.booking, theme),
                ),
            ],
          ),
        );
      }
    } else if (cardWidth == null) {
      int? lastPhase;
      for (final r in results) {
        if (view == BookingView.all && r.phase != lastPhase) {
          widgets.add(Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 8),
            child: Text(
              r.phase == 0 ? 'Active bookings' : 'Cancelled history',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: AnrColors.muted,
              ),
            ),
          ));
          lastPhase = r.phase;
        }
        widgets.add(resultCard(r.booking, theme));
      }
    } else {
      widgets.add(
        Wrap(
          spacing: 16,
          runSpacing: 14,
          children: [
            for (final r in results)
              SizedBox(
                width: cardWidth,
                child: resultCard(r.booking, theme),
              ),
          ],
        ),
      );
    }

    if (error != null) {
      widgets.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(error!, style: TextStyle(color: theme.colorScheme.error)),
      ));
    }
    if (loading) {
      widgets.add(const Padding(
        padding: EdgeInsets.all(20),
        child: Center(child: CircularProgressIndicator()),
      ));
    } else if (error != null) {
      widgets.add(OutlinedButton(onPressed: loadMore, child: const Text('Retry')));
    } else if (pager != null && !pager!.done) {
      widgets.add(Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Center(
          child: OutlinedButton.icon(
            onPressed: loadMore,
            icon: const Icon(Icons.expand_more),
            label: Text('Load $pageSize more'),
          ),
        ),
      ));
    } else if (results.isNotEmpty) {
      widgets.add(Padding(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: Text('End of results', style: theme.textTheme.bodySmall),
        ),
      ));
    }
    return widgets;
  }

  Widget _summaryStat(String label, String value, Color color) => Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(label,
              style: const TextStyle(fontSize: 11, color: AnrColors.muted)),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 14,
              color: color,
            ),
          ),
        ],
      );

  Widget resultCard(Booking b, ThemeData theme) {
    final seatBadge = b.seats.map((n) => n.toString().padLeft(2, '0')).join(', ');
    final accentBg = b.isCancelled
        ? const Color(0xFFF3F5F8)
        : b.balanceMinor == 0
            ? const Color(0xFFEDF7F1)
            : const Color(0xFFFFF7E8);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: b.isCancelled ? const Color(0xFFF8FAFC) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: b.isCancelled
              ? const Color(0xFFD5DCE6)
              : const Color(0xFFD6E0EC),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D0B2545),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header row: Seats pill + Passenger Name + Status badge
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: b.isCancelled ? AnrColors.muted : AnrColors.navy,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'Seat${b.seats.length > 1 ? 's' : ''} $seatBadge',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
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
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: AnrColors.navy,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${b.phone} · Ref ${b.shortRef}'
                        '${b.boarded ? ' · Boarded' : ''}',
                        style: const TextStyle(
                          color: AnrColors.muted,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                StatusPill(bookingStatusLabel(b.status), good: b.isConfirmed),
              ],
            ),
            const SizedBox(height: 12),

            // Trip & Boarding Info Strip
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFF5F8FC),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.directions_bus_outlined,
                          size: 16, color: AnrColors.navy),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          tripLabel(b.tripId),
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                            color: AnrColors.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (b.boardingSummary != null || b.dropOffPoint != null) ...[
                    const SizedBox(height: 4),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.place_outlined,
                            size: 16, color: AnrColors.blue),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            [
                              if (b.boardingSummary != null) b.boardingSummary!,
                              if (b.dropOffPoint != null)
                                'Drop-off: ${b.dropOffPoint}',
                            ].join(' · '),
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AnrColors.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (b.hasCancelledSeats) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Cancelled seats ${b.cancelledSeats.join(', ')} (released)',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AnrColors.muted,
                      ),
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(height: 12),

            // Financial metrics row
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: accentBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: b.isConfirmed
                  ? Row(
                      children: [
                        Expanded(
                          child: _metricCell(
                              'Total', formatMoney(b.totalMinor), AnrColors.navy),
                        ),
                        Expanded(
                          child: _metricCell('Received',
                              formatMoney(b.paidMinor), const Color(0xFF146C43)),
                        ),
                        Expanded(
                          child: _metricCell(
                            'Balance',
                            formatMoney(b.balanceMinor),
                            b.balanceMinor > 0
                                ? theme.colorScheme.error
                                : const Color(0xFF146C43),
                          ),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Cancelled ${formatTimestamp(b.cancelledAt)} · '
                          '${b.cancellationReason ?? 'No reason recorded'}',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          b.refundSummary,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            color: b.refundPending
                                ? theme.colorScheme.error
                                : AnrColors.navy,
                          ),
                        ),
                      ],
                    ),
            ),

            if (b.isConfirmed && b.refundDueMinor > 0) ...[
              const SizedBox(height: 6),
              Text(
                b.refundSummary,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 12.5,
                  color: b.refundPending
                      ? theme.colorScheme.error
                      : AnrColors.navy,
                ),
              ),
            ],

            const SizedBox(height: 12),

            // Action row
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () => openDetails(b),
                  icon: const Icon(Icons.receipt_long_outlined, size: 18),
                  label: Text(
                    b.refundPending
                        ? 'Details & record refund'
                        : 'Details & payments',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => openTrip(b.tripId),
                  icon: const Icon(Icons.event_seat_outlined, size: 18),
                  label: Text(
                    b.isConfirmed ? 'Trip seats & edit' : 'Trip seat map',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _metricCell(String label, String value, Color color) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(fontSize: 11.5, color: AnrColors.muted)),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 13.5,
              color: color,
            ),
          ),
        ],
      );
}
