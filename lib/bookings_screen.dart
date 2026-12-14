import 'dart:async';
import 'dart:ui';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'booking_screen.dart';
import 'common/anr_theme.dart';
import 'common/format.dart';
import 'common/seat_availability.dart';
import 'common/server.dart';
import 'edit_booking_dialog.dart';
import 'messages/whatsapp_share.dart';
import 'models/booking.dart';
import 'payment_screen.dart';
import 'search/booking_search.dart';
import 'staff/staff_access.dart';

/// The Bookings tab: Corbel-styled Ocean Blue operations workspace with
/// live search, summary tiles, glass table, and slide-over detail sheet.
class BookingsScreen extends StatefulWidget {
  const BookingsScreen({super.key, required this.visit, this.requestedView});
  final int visit;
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
  DateTime? day;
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
      // Trip filter remains unavailable; search still works.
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
    if (queryToken(mode, trimmed) != null) {
      _debounce = Timer(const Duration(milliseconds: 350), () {
        if (mounted) runSearch(fromTyping: true);
      });
    }
  }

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
                  'building. (${e.message})',
            _ => 'Could not load bookings (${e.code}). Press Retry.',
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
          'older bookings.');
      await checkSearchIndex();
      await runSearch();
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        setState(() => backfillMessage =
            'Search update stopped: ${e.message ?? e.code}.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => backfillMessage = 'Search update result unknown.');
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

  Future<void> _editBookingFromSheet(Booking b) async {
    final t = tripCache[b.tripId];
    final routeMap =
        t != null && t['route'] is Map ? t['route'] as Map : const {};
    final stops = routeMap['stops'] is List
        ? (routeMap['stops'] as List).whereType<String>().toList()
        : <String>[];
    final rawOffsets = routeMap['stopOffsets'];
    final offsets = rawOffsets is List &&
            rawOffsets.length == stops.length &&
            rawOffsets.every((m) => m is int && m >= 0 && m <= 2880)
        ? List<int>.from(rawOffsets)
        : <int>[];
    final dep = t?['departureAt'];
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => EditBookingDetailsDialog(
        tripId: b.tripId,
        booking: b,
        routeStops: stops,
        routeStopOffsets: offsets,
        departureAt: dep is Timestamp ? dep : null,
      ),
    );
    if (changed == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Updated booking ${b.shortRef}')),
      );
      await runSearch();
    }
  }

  Future<void> _openBookingSheet(Booking b) async {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Booking details',
      barrierColor: const Color(0x470E1820),
      transitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (ctx, anim, _) => _BookingSideSheet(
        booking: b,
        trip: tripCache[b.tripId],
        canEdit: StaffAccess.of(context).can(StaffAccess.createBookings) &&
            b.isConfirmed,
        onPayments: () {
          Navigator.of(ctx).pop();
          openDetails(b);
        },
        onEditDetails: () async {
          Navigator.of(ctx).pop();
          await _editBookingFromSheet(b);
        },
        onOpenTrip: () {
          Navigator.of(ctx).pop();
          openTrip(b.tripId);
        },
        onWhatsApp: canSendWhatsApp(StaffAccess.of(context))
            ? () {
                Navigator.of(ctx).pop();
                shareBookingOnWhatsApp(
                  context,
                  tripId: b.tripId,
                  bookingId: b.id,
                  title: 'Send booking on WhatsApp',
                );
              }
            : null,
      ),
      transitionBuilder: (ctx, anim, _, child) {
        final slide = Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic));
        return BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: 4 * anim.value,
            sigmaY: 4 * anim.value,
          ),
          child: SlideTransition(position: slide, child: child),
        );
      },
    );
  }

  String tripRoute(String id) {
    final t = tripCache[id];
    if (t == null) return 'Trip $id';
    final route = t['route'] is Map ? (t['route'] as Map)['name'] : null;
    return '${route ?? 'Route'}';
  }

  String tripMeta(String id) {
    final t = tripCache[id];
    if (t == null) return id;
    final bus = t['bus'] is Map ? (t['bus'] as Map)['registration'] : null;
    return '${formatTimestamp(t['departureAt'])}'
        '${bus != null && '$bus'.isNotEmpty ? ' · $bus' : ''}';
  }

  String tripLabel(String id) {
    final t = tripCache[id];
    if (t == null) return 'Trip $id';
    return '${formatTimestamp(t['departureAt'])} · ${tripRoute(id)}';
  }

  void _showSearchTips() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('How search works'),
        content: const Text(
          '• Searches all bookings on the server, 25 at a time.\n'
          '• Name: filters automatically as you type (2+ letters).\n'
          '• Phone: enter the full mobile number (e.g. 0771234567).\n'
          '• Reference: enter the 6-character code (e.g. QCQLW1) or full ID.\n'
          '• Tap any row to open the booking details drawer.',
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

  ({String label, Color dot, Color bg, Color fg}) _statusBadge(Booking b) {
    if (b.isCancelled) {
      return (
        label: b.refundPending ? 'Refund due' : 'Cancelled',
        dot: AnrColors.down,
        bg: AnrColors.downSoft,
        fg: AnrColors.down,
      );
    }
    if (b.refundPending) {
      return (
        label: 'Partial refund',
        dot: AnrColors.warn,
        bg: AnrColors.warnSoft,
        fg: AnrColors.warn,
      );
    }
    if (b.balanceMinor == 0) {
      return (
        label: 'Paid',
        dot: AnrColors.up,
        bg: AnrColors.upSoft,
        fg: AnrColors.up,
      );
    }
    return (
      label: b.paidMinor > 0 ? 'Advance' : 'Confirmed',
      dot: AnrColors.blue,
      bg: AnrColors.cyanSoft,
      fg: AnrColors.ocean,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 900;
        final hPad = wide ? 28.0 : 16.0;
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1400),
            child: ListView(
              padding: EdgeInsets.fromLTRB(hPad, wide ? 14 : 12, hPad, 40),
              children: [
                // Corbel Page Head
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Bookings',
                            style: TextStyle(
                              fontSize: wide ? 30 : 25,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.7,
                              color: AnrColors.ink,
                            ),
                          ),
                          const Text(
                            'Search reservations, balances, and boarding details',
                            style: TextStyle(
                              color: AnrColors.muted,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _circleIconBtn(
                      icon: Icons.help_outline_rounded,
                      tooltip: 'How search works',
                      onTap: _showSearchTips,
                    ),
                    const SizedBox(width: 8),
                    _circleIconBtn(
                      icon: Icons.refresh_rounded,
                      tooltip: 'Refresh',
                      onTap: loading ? null : refreshAll,
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                if (localTest && searchIndexReady == false)
                  searchIndexBanner(theme),
                if (localTest &&
                    searchIndexReady == true &&
                    backfillMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: CorbelGlassPane(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle_outline,
                              color: AnrColors.up),
                          const SizedBox(width: 10),
                          Expanded(child: Text(backfillMessage!)),
                          IconButton(
                            onPressed: () =>
                                setState(() => backfillMessage = null),
                            icon: const Icon(Icons.close, size: 18),
                          ),
                        ],
                      ),
                    ),
                  ),

                // Corbel Top 4 KPI Tiles
                _kpiStrip(box.maxWidth),
                const SizedBox(height: 16),

                // Corbel Filter Bar (Segmented tabs + mode pills + rounded search)
                _filterBar(wide),
                if (tripId != null) ...[
                  const SizedBox(height: 14),
                  tripSummary(tripId!),
                ],
                const SizedBox(height: 16),

                // Table (Desktop) or Cards (Mobile)
                ..._resultsSection(theme, wide),
              ],
            ),
          ),
        );
      }),
    );
  }

  Widget _circleIconBtn({
    required IconData icon,
    required String tooltip,
    VoidCallback? onTap,
  }) =>
      Tooltip(
        message: tooltip,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AnrColors.glassStrong,
              shape: BoxShape.circle,
              border: Border.all(color: AnrColors.glassRim),
            ),
            child: Icon(
              icon,
              size: 19,
              color: onTap == null ? AnrColors.faint : AnrColors.ink,
            ),
          ),
        ),
      );

  Widget _kpiStrip(double maxWidth) {
    final totalShown = results.fold<int>(0, (s, r) => s + r.booking.totalMinor);
    final paidShown = results.fold<int>(0, (s, r) => s + r.booking.paidMinor);
    final balShown = results.fold<int>(0, (s, r) => s + r.booking.balanceMinor);
    final seatShown =
        results.fold<int>(0, (s, r) => s + r.booking.seats.length);
    final refundDueShown = results.fold<int>(
        0,
        (s, r) =>
            s + (r.booking.refundPending ? r.booking.refundOutstandingMinor : 0));

    final stats = [
      (
        label: activeToken != null ? 'Matching bookings' : 'Bookings shown',
        value: '${results.length}',
        meta: '$seatShown seats · page size $pageSize',
        sky: true,
      ),
      (
        label: 'Booking value',
        value: formatMoney(totalShown),
        meta: 'Across listed bookings',
        sky: false,
      ),
      (
        label: 'Collected',
        value: formatMoney(paidShown),
        meta: 'Received so far',
        sky: false,
      ),
      (
        label: refundDueShown > 0 ? 'Refund owed' : 'Balance due',
        value: formatMoney(refundDueShown > 0 ? refundDueShown : balShown),
        meta: refundDueShown > 0 ? 'Pending return' : 'To collect at boarding',
        sky: false,
      ),
    ];

    final cols = maxWidth >= 960 ? 4 : 2;
    final tileW =
        ((maxWidth.clamp(0, 1400) - (maxWidth >= 900 ? 56 : 32) - 14 * (cols - 1)) /
                cols)
            .floorToDouble();

    return Wrap(
      spacing: 14,
      runSpacing: 12,
      children: [
        for (final s in stats)
          SizedBox(
            width: tileW,
            child: s.sky
                ? CorbelTile(
                    color: AnrColors.tileSky,
                    padding: const EdgeInsets.fromLTRB(18, 15, 18, 14),
                    child: _kpiContent(s.label, s.value, s.meta),
                  )
                : CorbelGlassPane(
                    padding: const EdgeInsets.fromLTRB(18, 15, 18, 14),
                    child: _kpiContent(s.label, s.value, s.meta),
                  ),
          ),
      ],
    );
  }

  Widget _kpiContent(String label, String value, String meta) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: AnrColors.muted,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
                color: AnrColors.ink,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            meta,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AnrColors.faint,
              fontSize: 12,
            ),
          ),
        ],
      );

  Widget _filterBar(bool wide) {
    final segmented = CorbelSegmented<BookingView>(
      items: const [
        (id: BookingView.active, label: 'Active'),
        (id: BookingView.refundPending, label: 'Refund pending'),
        (id: BookingView.cancelled, label: 'Cancelled'),
        (id: BookingView.all, label: 'All'),
      ],
      value: view,
      counts: {view: results.length},
      onChanged: (v) {
        setState(() => view = v);
        runSearch();
      },
    );

    final modePills = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (m, label) in const [
          (SearchMode.name, 'Name'),
          (SearchMode.phone, 'Phone'),
          (SearchMode.reference, 'Ref'),
        ])
          GestureDetector(
            onTap: () {
              setState(() {
                mode = m;
                inputError = null;
              });
              if (searchText.text.trim().isNotEmpty) {
                runSearch(fromTyping: true);
              }
            },
            child: Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: mode == m ? AnrColors.navy : AnrColors.glassStrong,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: mode == m ? AnrColors.navy : AnrColors.line,
                ),
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: mode == m ? Colors.white : AnrColors.muted,
                ),
              ),
            ),
          ),
        GestureDetector(
          onTap: pickDay,
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: day != null ? AnrColors.tileSky : AnrColors.glassStrong,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: AnrColors.line),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.calendar_today_outlined,
                    size: 14, color: AnrColors.ink),
                const SizedBox(width: 6),
                Text(
                  day == null
                      ? 'Any date'
                      : dayKey!.split('-').reversed.join('/'),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AnrColors.ink,
                  ),
                ),
                if (day != null) ...[
                  const SizedBox(width: 4),
                  GestureDetector(
                    onTap: () {
                      setState(() => day = null);
                      runSearch();
                    },
                    child: const Icon(Icons.close, size: 14),
                  ),
                ],
              ],
            ),
          ),
        ),
        SizedBox(
          width: wide ? 250 : 210,
          height: 36,
          child: DropdownButtonFormField<String?>(
            isExpanded: true,
            initialValue: tripId,
            key: ValueKey('trip-$tripId-${trips.length}'),
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: AnrColors.ink,
            ),
            decoration: InputDecoration(
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              filled: true,
              fillColor: AnrColors.glassStrong,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(999),
                borderSide: const BorderSide(color: AnrColors.line),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(999),
                borderSide: const BorderSide(color: AnrColors.line),
              ),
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

    final searchBox = SizedBox(
      width: wide ? 340 : double.infinity,
      child: TextField(
        controller: searchText,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => runSearch(),
        keyboardType:
            mode == SearchMode.phone ? TextInputType.phone : TextInputType.text,
        onChanged: _onSearchChanged,
        decoration: InputDecoration(
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          prefixIcon: const Icon(Icons.search, size: 18, color: AnrColors.faint),
          hintText: switch (mode) {
            SearchMode.name => 'Passenger name (e.g. Nusair)…',
            SearchMode.phone => 'Phone (e.g. 0771234567)…',
            SearchMode.reference => 'Ref (e.g. QCQLW1)…',
          },
          errorText: inputError,
          filled: true,
          fillColor: AnrColors.glassStrong,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999),
            borderSide: const BorderSide(color: AnrColors.line),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999),
            borderSide: const BorderSide(color: AnrColors.line),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999),
            borderSide: const BorderSide(color: AnrColors.ink, width: 1.5),
          ),
          suffixIcon: searchText.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear',
                  icon: const Icon(Icons.clear, size: 17),
                  onPressed: () {
                    searchText.clear();
                    runSearch();
                  },
                ),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide)
          Row(
            children: [
              segmented,
              const Spacer(),
              if (activeToken != null) ...[
                InputChip(
                  label: Text('"$activeQueryLabel"'),
                  onDeleted: () {
                    searchText.clear();
                    runSearch();
                  },
                ),
                const SizedBox(width: 8),
              ],
            ],
          )
        else
          segmented,
        const SizedBox(height: 10),
        if (wide)
          Row(
            children: [
              Expanded(child: modePills),
              const SizedBox(width: 12),
              searchBox,
            ],
          )
        else ...[
          modePills,
          const SizedBox(height: 10),
          searchBox,
        ],
      ],
    );
  }

  Widget searchIndexBanner(ThemeData theme) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: CorbelGlassPane(
          color: AnrColors.warnSoft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Older bookings are not searchable yet',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              const Text(
                'Run the search index update once for older local test records.',
              ),
              const SizedBox(height: 8),
              if (backfillMessage != null) Text(backfillMessage!),
              FilledButton.icon(
                onPressed: backfilling || !StaffAccess.of(context).isOwner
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
    return CorbelTile(
      color: AnrColors.ocean,
      dark: true,
      padding: const EdgeInsets.all(16),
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
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (t != null)
                Text(
                  'Fare ${formatMoney((t['fareMinor'] as int?) ?? 0)} · '
                  '${t['status'] == 'open' ? 'Open for bookings' : '${t['status']}'}',
                  style: const TextStyle(color: Color(0xFFD6E6F4)),
                ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DefaultTextStyle(
                style: const TextStyle(color: AnrColors.tileMint),
                child: SeatAvailability(tripId: id),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AnrColors.tileSky,
                  foregroundColor: AnrColors.ink,
                ),
                onPressed: () => openTrip(id),
                icon: const Icon(Icons.event_seat, size: 17),
                label: const Text('Seat map & book'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _resultsSection(ThemeData theme, bool wide) {
    final widgets = <Widget>[];
    final hasQuery = activeToken != null;
    final hasAnyFilter = hasQuery || tripId != null || day != null;

    if (unreadable > 0) {
      widgets.add(Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(
          '$unreadable booking record(s) could not be read.',
          style: const TextStyle(color: AnrColors.down),
        ),
      ));
    }

    if (results.isEmpty && !loading && error == null) {
      widgets.add(
        CorbelGlassPane(
          padding: const EdgeInsets.all(36),
          child: Column(
            children: [
              const Icon(Icons.search_off_rounded,
                  size: 40, color: AnrColors.faint),
              const SizedBox(height: 10),
              Text(
                hasQuery
                    ? 'No bookings matched "$activeQueryLabel"'
                    : 'No bookings here',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AnrColors.ink,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Try another status tab or clear your search/filters.',
                style: TextStyle(color: AnrColors.muted),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (view != BookingView.all)
                    FilledButton(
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
                      child: const Text('Clear filters'),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    } else if (results.isNotEmpty) {
      if (wide) {
        widgets.add(_desktopTable());
      } else {
        for (final r in results) {
          widgets.add(_mobileCard(r.booking));
        }
      }
    }

    if (error != null) {
      widgets.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(error!, style: const TextStyle(color: AnrColors.down)),
      ));
    }
    if (loading) {
      widgets.add(const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      ));
    } else if (error != null) {
      widgets.add(
        Center(child: OutlinedButton(onPressed: loadMore, child: const Text('Retry'))),
      );
    } else if (pager != null && !pager!.done) {
      widgets.add(Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Center(
          child: OutlinedButton.icon(
            onPressed: loadMore,
            icon: const Icon(Icons.expand_more),
            label: Text('Load $pageSize more'),
          ),
        ),
      ));
    }
    return widgets;
  }

  /// Corbel signature glass table with avatar, boarding stand, seats, total,
  /// status dot, and slide-over sheet trigger.
  Widget _desktopTable() {
    const hStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: AnrColors.muted,
    );
    return CorbelGlassPane(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(21),
        child: Column(
          children: [
            Container(
              color: const Color(0x8CFFFFFF),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: const Row(
                children: [
                  SizedBox(width: 82, child: Text('Ref', style: hStyle)),
                  Expanded(
                      flex: 3, child: Text('Passenger', style: hStyle)),
                  Expanded(
                      flex: 3, child: Text('Trip & departure', style: hStyle)),
                  Expanded(
                      flex: 3,
                      child: Text('Boarding & drop-off', style: hStyle)),
                  SizedBox(
                      width: 84,
                      child:
                          Text('Seats', textAlign: TextAlign.right, style: hStyle)),
                  SizedBox(
                      width: 125,
                      child:
                          Text('Total / Due', textAlign: TextAlign.right, style: hStyle)),
                  SizedBox(width: 18),
                  SizedBox(width: 112, child: Text('Status', style: hStyle)),
                ],
              ),
            ),
            const Divider(height: 1),
            for (final (idx, r) in results.indexed) ...[
              if (idx > 0) const Divider(height: 1),
              _desktopRow(r.booking),
            ],
          ],
        ),
      ),
    );
  }

  Widget _desktopRow(Booking b) {
    final badge = _statusBadge(b);
    final seatsTxt = b.seats.map((n) => n.toString().padLeft(2, '0')).join(', ');
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _openBookingSheet(b),
        hoverColor: const Color(0x88FFFFFF),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(
            children: [
              SizedBox(
                width: 82,
                child: Text(
                  '#${b.shortRef}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: AnrColors.ink,
                  ),
                ),
              ),
              Expanded(
                flex: 3,
                child: Row(
                  children: [
                    CorbelAvatar(name: b.passengerName, size: 30),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            b.passengerName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13.5,
                              color: AnrColors.ink,
                            ),
                          ),
                          Text(
                            b.phone,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AnrColors.faint,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                flex: 3,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tripRoute(b.tripId),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        tripMeta(b.tripId),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AnrColors.faint,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                flex: 3,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        b.boardingSummary ?? 'Boarding not set',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: b.boardingSummary != null
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: b.boardingSummary != null
                              ? AnrColors.ink
                              : AnrColors.faint,
                        ),
                      ),
                      if (b.dropOffPoint != null)
                        Text(
                          'To: ${b.dropOffPoint}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AnrColors.faint,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: 84,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AnrColors.tileIce,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      seatsTxt,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                        color: AnrColors.ocean,
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: 125,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      formatMoney(b.totalMinor),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                    if (b.isConfirmed && b.balanceMinor > 0)
                      Text(
                        'Due ${formatMoney(b.balanceMinor)}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AnrColors.down,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 18),
              SizedBox(
                width: 112,
                child: CorbelStatusDot(
                  label: badge.label,
                  dotColor: badge.dot,
                  backgroundColor: badge.bg,
                  textColor: badge.fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _mobileCard(Booking b) {
    final badge = _statusBadge(b);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: CorbelGlassPane(
        padding: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () => _openBookingSheet(b),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CorbelAvatar(name: b.passengerName, size: 32),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            b.passengerName,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                          Text(
                            '#${b.shortRef} · ${b.phone}',
                            style: const TextStyle(
                                color: AnrColors.faint, fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                    CorbelStatusDot(
                      label: badge.label,
                      dotColor: badge.dot,
                      backgroundColor: badge.bg,
                      textColor: badge.fg,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '${tripRoute(b.tripId)} · ${tripMeta(b.tripId)}',
                  style: const TextStyle(
                      fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                if (b.boardingSummary != null)
                  Text(b.boardingSummary!,
                      style: const TextStyle(
                          fontSize: 12.5, color: AnrColors.muted)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Seats ${b.seats.join(', ')}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: AnrColors.ocean,
                      ),
                    ),
                    Text(
                      b.isConfirmed && b.balanceMinor > 0
                          ? '${formatMoney(b.totalMinor)} (Due ${formatMoney(b.balanceMinor)})'
                          : formatMoney(b.totalMinor),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Corbel-styled floating right slide-over booking detail sheet (`OrderSheet`).
class _BookingSideSheet extends StatelessWidget {
  const _BookingSideSheet({
    required this.booking,
    required this.trip,
    required this.canEdit,
    required this.onPayments,
    required this.onEditDetails,
    required this.onOpenTrip,
    this.onWhatsApp,
  });

  final Booking booking;
  final Map<String, dynamic>? trip;
  final bool canEdit;
  final VoidCallback onPayments;
  final VoidCallback onEditDetails;
  final VoidCallback onOpenTrip;
  final VoidCallback? onWhatsApp;

  @override
  Widget build(BuildContext context) {
    final routeName = trip != null && trip!['route'] is Map
        ? ((trip!['route'] as Map)['name'] ?? 'Route').toString()
        : 'Trip ${booking.tripId}';
    final busReg = trip != null && trip!['bus'] is Map
        ? ((trip!['bus'] as Map)['registration'] ?? '').toString()
        : '';
    final isMobile = MediaQuery.sizeOf(context).width < 600;
    final localPhone = formatLocalSriLankanPhone(booking.phone);
    // Strip redundant leading "Boarding: " when displaying beside the Boarding label.
    final cleanBoarding = booking.boardingSummary
        ?.replaceFirst(RegExp(r'^Boarding:\s*', caseSensitive: false), '');

    return Align(
      alignment: Alignment.centerRight,
      child: Material(
        color: Colors.transparent,
        child: Container(
          margin: isMobile ? EdgeInsets.zero : const EdgeInsets.all(12),
          width: isMobile ? double.infinity : 460,
          height: double.infinity,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: const Color(0xFFF6FAFF),
            borderRadius:
                isMobile ? BorderRadius.zero : BorderRadius.circular(28),
            boxShadow: const [
              BoxShadow(
                color: Color(0x55142838),
                blurRadius: 48,
                offset: Offset(-8, 16),
              ),
            ],
          ),
          child: Column(
            children: [
              // Royal Blue Header
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [AnrColors.navy, AnrColors.ocean, Color(0xFF1A5CB8)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 12, 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Booking #${booking.shortRef}',
                                style: const TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.3,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Booked ${formatTimestamp(booking.createdAt)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AnrColors.tileSky,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        StatusPill(
                          bookingStatusLabel(booking.status),
                          good: booking.isConfirmed,
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close_rounded,
                              color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Body
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
                  children: [
                    // Passenger Card with 1-tap Call
                    CorbelGlassPane(
                      color: Colors.white,
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          CorbelAvatar(name: booking.passengerName, size: 44),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  booking.passengerName,
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: AnrColors.navy,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  localPhone.isEmpty
                                      ? booking.phone
                                      : localPhone,
                                  style: const TextStyle(
                                    color: AnrColors.muted,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13.5,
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
                              onPressed: () async {
                                try {
                                  await launchUrl(Uri(
                                      scheme: 'tel',
                                      path: localPhone.replaceAll(' ', '')));
                                } catch (_) {}
                              },
                              icon: const Icon(Icons.call_rounded, size: 19),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Trip & Seats Info Card
                    CorbelGlassPane(
                      color: Colors.white,
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: AnrColors.tileSky,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                    Icons.directions_bus_rounded,
                                    size: 18,
                                    color: AnrColors.ocean),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      routeName,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 15.5,
                                        color: AnrColors.navy,
                                      ),
                                    ),
                                    Text(
                                      '${trip != null ? formatTimestamp(trip!['departureAt']) : ''}'
                                      '${busReg.isNotEmpty ? ' · $busReg' : ''}',
                                      style: const TextStyle(
                                        color: AnrColors.muted,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 20),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final s in booking.seats)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: AnrColors.tileSky,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    'Seat ${s.toString().padLeft(2, '0')}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: AnrColors.navy,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          if (booking.hasCancelledSeats)
                            _sheetRow('Released',
                                booking.cancelledSeats.join(', ')),
                          if (cleanBoarding != null && cleanBoarding.isNotEmpty)
                            _sheetRow('Boarding', cleanBoarding),
                          if (booking.dropOffPoint != null)
                            _sheetRow('Drop-off', booking.dropOffPoint!),
                          if (booking.notes != null)
                            _sheetRow('Staff notes', booking.notes!),
                          if (booking.boarded)
                            _sheetRow('Status', 'Boarded ✓'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Financial breakdown Card
                    CorbelGlassPane(
                      color: Colors.white,
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Payment summary',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: AnrColors.navy,
                            ),
                          ),
                          const SizedBox(height: 10),
                          _moneyRow(
                              'Booking total', formatMoney(booking.totalMinor)),
                          _moneyRow('Received', formatMoney(booking.paidMinor)),
                          const Divider(height: 16),
                          if (booking.isConfirmed)
                            _moneyRow(
                              'Balance due',
                              formatMoney(booking.balanceMinor),
                              bold: true,
                              color: booking.balanceMinor > 0
                                  ? AnrColors.down
                                  : AnrColors.up,
                            )
                          else
                            _moneyRow(
                              'Refund status',
                              booking.refundSummary,
                              bold: true,
                              color: booking.refundPending
                                  ? AnrColors.down
                                  : AnrColors.ink,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Clean, balanced Footer CTAs (never staggered)
              Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: AnrColors.line)),
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x100A2240),
                      blurRadius: 14,
                      offset: Offset(0, -4),
                    ),
                  ],
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton.icon(
                          onPressed: onPayments,
                          style: FilledButton.styleFrom(
                            backgroundColor: booking.refundPending
                                ? AnrColors.down
                                : AnrColors.blue,
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(46),
                          ),
                          icon: const Icon(Icons.payments_outlined, size: 18),
                          label: Text(
                            booking.refundPending
                                ? 'Record refund'
                                : 'Payments & receipt',
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            if (onWhatsApp != null) ...[
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: onWhatsApp,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFF15803D),
                                    side: const BorderSide(
                                        color: Color(0x5515803D)),
                                    minimumSize: const Size(0, 42),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8),
                                  ),
                                  icon:
                                      const Icon(Icons.chat_outlined, size: 16),
                                  label: const Text(
                                    'WhatsApp',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: onOpenTrip,
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 42),
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 8),
                                ),
                                icon: const Icon(Icons.event_seat_outlined,
                                    size: 16),
                                label: const Text(
                                  'Seats',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            if (canEdit) ...[
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: onEditDetails,
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 42),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8),
                                  ),
                                  icon:
                                      const Icon(Icons.edit_outlined, size: 16),
                                  label: const Text(
                                    'Edit',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sheetRow(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 110,
              child: Text(
                label,
                style: const TextStyle(color: AnrColors.muted, fontSize: 13),
              ),
            ),
            Expanded(
              child: Text(
                value,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: AnrColors.ink,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _moneyRow(
    String label,
    String value, {
    bool bold = false,
    Color? color,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: TextStyle(
                color: bold ? AnrColors.ink : AnrColors.muted,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                fontSize: bold ? 15 : 13.5,
              ),
            ),
            Text(
              value,
              style: TextStyle(
                color: color ?? AnrColors.ink,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
                fontSize: bold ? 15 : 13.5,
              ),
            ),
          ],
        ),
      );
}
