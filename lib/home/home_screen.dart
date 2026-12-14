import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../booking_screen.dart';
import '../common/app_environment.dart';
import '../common/format.dart';
import '../fleet/maintenance_screen.dart';
import '../fleet/trip_finance_screen.dart';
import '../messages/message_queue_screen.dart';
import '../models/booking.dart';
import '../reports/report_models.dart';
import '../search/booking_search.dart';
import '../staff/staff_access.dart';
import 'home_dashboard.dart';
import '../common/server.dart';

/// The staff homepage with live data ([HomeDashboard] draws it). Every
/// figure comes from reads the app already makes elsewhere (Trips, seat
/// counts, the Bookings tab's day and "Refund pending" lists, the daily
/// cash report, the message queue, maintenance); each is read only when
/// this person may see it. Reloads whenever Home is opened, after
/// returning from a screen opened here, and on Refresh.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.visit, required this.onOpenTrips,
      required this.onOpenBookings, this.onOpenTool});

  /// Increases each time the Home tab is opened.
  final int visit;
  final VoidCallback onOpenTrips;
  final ValueChanged<BookingView> onOpenBookings;
  final ValueChanged<String>? onOpenTool;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  HomeSnapshot? snapshot;
  String? error;
  bool loading = false;
  int loadSeq = 0;
  String? accessKey;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // First build, and whenever this person's permissions change.
    final a = StaffAccess.of(context);
    final key = '${a.uid}|${a.role}|${a.active}|${a.permissions}';
    if (key != accessKey) {
      accessKey = key;
      WidgetsBinding.instance.addPostFrameCallback((_) => load());
    }
  }

  @override
  void didUpdateWidget(HomeScreen old) {
    super.didUpdateWidget(old);
    if (widget.visit != old.visit) load();
  }

  Future<void> load() async {
    if (!mounted) return;
    final seq = ++loadSeq;
    final access = StaffAccess.read(context);
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final s = await loadHomeSnapshot(access);
      if (mounted && seq == loadSeq) setState(() => snapshot = s);
    } catch (_) {
      if (mounted && seq == loadSeq) {
        setState(() => error = 'Could not load the homepage. Check the '
            'connection, then press Refresh.');
      }
    } finally {
      if (mounted && seq == loadSeq) setState(() => loading = false);
    }
  }

  Future<void> open(Widget screen) async {
    await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => screen));
    if (mounted) await load();
  }

  void attention(AttentionItem item) {
    switch (item.kind) {
      case AttentionKind.unpaidTonight:
        // The soonest trip with money owed: its booking cards show it.
        item.tripId == null ? widget.onOpenTrips()
            : open(BookingScreen(tripId: item.tripId!));
      case AttentionKind.refundsPending:
        widget.onOpenBookings(BookingView.refundPending);
      case AttentionKind.messagesToCheck:
        open(const MessageQueueScreen(initialFilter: 'unknown'));
      case AttentionKind.busUnavailable:
        item.busId == null ? widget.onOpenTrips() : open(MaintenanceScreen(
            busId: item.busId!, registration: item.busRegistration ?? ''));
      case AttentionKind.draftsWaiting:
        widget.onOpenTrips();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = snapshot;
    if (s == null) {
      return Center(child: error == null
          ? const CircularProgressIndicator()
          : Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(error!, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(onPressed: loading ? null : load,
                    child: const Text('Retry')),
              ]),
            ));
    }
    return RefreshIndicator(
      onRefresh: load,
      child: HomeDashboard(
        snapshot: s,
        onBookSeats: widget.onOpenTrips,
        onFindBooking: () => widget.onOpenBookings(BookingView.active),
        onOpenTrip: (d) => open(BookingScreen(tripId: d.tripId)),
        onOpenTripFinance: (d) => open(TripFinanceScreen(tripId: d.tripId)),
        onOpenTool: widget.onOpenTool,
        onAllTrips: widget.onOpenTrips,
        onAttention: attention,
        onRefresh: loading ? null : load,
      ),
    );
  }
}

/// Reads everything the homepage shows for [access]. A part that cannot be
/// read is named in [HomeSnapshot.unavailable]; the rest still shows.
Future<HomeSnapshot> loadHomeSnapshot(StaffAccess access) async {
  final db = FirebaseFirestore.instance;
  const server = GetOptions(source: Source.server);
  final now = DateTime.now();
  final sl = toSriLanka(now);
  final today = dayKey(DateTime.utc(sl.year, sl.month, sl.day));
  final unavailable = <String>[];
  Future<T?> part<T>(String name, Future<T> Function() read) async {
    try {
      return await read();
    } catch (_) {
      unavailable.add(name);
      return null;
    }
  }

  // Started together; each only when this person may see it.
  final draftsF = access.canSeeTrips ? part('trips', () => db
      .collection('trip_drafts').orderBy('departureAt', descending: true)
      .limit(50).get(server)) : Future.value(null);
  final todayF = access.can(StaffAccess.viewBookings)
      ? part("today's bookings", () => queriesFor(BookingView.active,
          day: today).first.build(db, limit: 300).get(server))
      : Future.value(null);
  final cashF = access.can(StaffAccess.viewReports)
      ? part("today's money", () => serverAction('cashReport',
              timeout: const Duration(seconds: 60))
          .call({'fromDay': today, 'toDay': today}))
      : Future.value(null);
  final refundsF = access.can(StaffAccess.recordRefunds)
      ? part('refunds', () => queriesFor(BookingView.refundPending).first
          .build(db, limit: 100).get(server))
      : Future.value(null);
  final messagesF = access.isOwner ? part('text messages', () => db
      .collection('message_outbox').where('status', isEqualTo: 'unknown')
      .count().get()) : Future.value(null);
  final usageF = access.isOwner ? part('text message use', () =>
      serverAction('smsSettingsStatus').call()) : Future.value(null);
  final maintenanceF = access.can(StaffAccess.manageFleet)
      ? part('maintenance', () => db.collection('bus_maintenance')
          .where('status', isEqualTo: 'active').get(server))
      : Future.value(null);

  // Next departures: open trips still to depart, soonest first.
  final departures = <HomeDeparture>[];
  var draftsWaiting = 0;
  final drafts = await draftsF;
  if (drafts != null) {
    DateTime? at(QueryDocumentSnapshot<Map<String, dynamic>> d) =>
        (d.data()['departureAt'] as Timestamp?)?.toDate();
    final upcoming = drafts.docs.where((d) => at(d)?.isAfter(now) ?? false)
        .toList()..sort((a, b) => at(a)!.compareTo(at(b)!));
    draftsWaiting = upcoming.where((d) => d.data()['status'] == 'draft')
        .length;
    final open = upcoming.where((d) => d.data()['status'] == 'open').take(4);
    final loaded = await part('next departures',
        () => Future.wait(open.map((d) => _departure(db, d.id))));
    departures.addAll((loaded ?? const []).whereType<HomeDeparture>());
  }
  String place(String tripId) {
    final d = departures.where((x) => x.tripId == tripId).firstOrNull;
    return d == null ? 'another departure'
        : '${d.route} ${sriLankaClock(d.departure)}';
  }

  // Today's departures: active bookings, seats, balances still owed.
  var bookings = 0;
  var seats = 0;
  final owed = <({Booking b, DateTime departure})>[];
  for (final doc in (await todayF)?.docs ?? const <QueryDocumentSnapshot<
      Map<String, dynamic>>>[]) {
    final Booking b;
    try {
      b = Booking.fromSnapshot(doc);
    } on FormatException {
      continue;
    }
    if (!b.inThisEnvironment || !b.isConfirmed) continue;
    bookings++;
    seats += b.seats.length;
    final dep = (doc.data()['departureAt'] as Timestamp?)?.toDate();
    if (b.balanceMinor > 0 && dep != null && dep.isAfter(now)) {
      owed.add((b: b, departure: dep));
    }
  }
  owed.sort((x, y) => x.departure.compareTo(y.departure));

  TodayMoney? money;
  final cash = await cashF;
  if (cash != null) {
    final t = CashReport(Map<String, dynamic>.from(cash.data as Map)).totals;
    money = TodayMoney(
      receivedMinor: t.received,
      cashMinor: t.receivedCash,
      bankMinor: t.receivedBank,
      returnedMinor: t.returned,
      refunds: t.refunds,
      expensesMinor: t.expenses,
      crewExpensesMinor: t.crewExpenses,
      otherExpensesMinor: t.otherExpenses,
      netProfitMinor: t.netProfit,
    );
  }
  TextMessageUsage? usage;
  if ((await usageF)?.data case final Map<Object?, Object?> d) {
    int n(String k) => (d[k] as num?)?.toInt() ?? 0;
    usage = TextMessageUsage(mode: '${d['mode']}', sentToday: n('sentToday'),
        dailyLimit: n('dailyLimit'), monthMessages: n('monthMessages'),
        monthParts: n('monthParts'));
  }

  final attention = <AttentionItem>[];
  if (owed.isNotEmpty) {
    final trips = {for (final o in owed) o.b.tripId};
    attention.add(AttentionItem(AttentionKind.unpaidTonight,
        count: owed.length,
        amountMinor: owed.fold<int>(0, (n, o) => n + o.b.balanceMinor),
        detail: trips.map(place).join(' and '),
        tripId: owed.first.b.tripId));
  }
  final refunds = <Booking>[
    for (final doc in (await refundsF)?.docs ?? const <QueryDocumentSnapshot<
        Map<String, dynamic>>>[])
      if (_parse(doc) case final b? when b.inThisEnvironment && b.refundPending)
        b,
  ];
  if (refunds.isNotEmpty) {
    attention.add(AttentionItem(AttentionKind.refundsPending,
        count: refunds.length,
        amountMinor: refunds.fold<int>(0,
            (n, b) => n + b.refundOutstandingMinor),
        detail: 'From cancelled bookings'));
  }
  final unknown = (await messagesF)?.count ?? 0;
  if (unknown > 0) {
    attention.add(AttentionItem(AttentionKind.messagesToCheck,
        count: unknown,
        detail: 'Outcome unknown: check before sending again'));
  }
  final holds = [
    for (final doc in (await maintenanceF)?.docs ?? const <QueryDocumentSnapshot<
        Map<String, dynamic>>>[])
      MaintenanceBlock(doc.id, doc.data()),
  ].where((b) => b.active && (b.end == null || b.end!.isAfter(now))).toList();
  if (holds.isNotEmpty) {
    final buses = holds.map((b) => '${b.d['busId']}').toSet();
    final paused = holds.expand((b) => b.affectedTripIds).toSet().length;
    final first = holds.first;
    final reg = '${first.d['busRegistration'] ?? first.d['busId']}';
    attention.add(AttentionItem(AttentionKind.busUnavailable,
        count: buses.length,
        detail: '${buses.length == 1 ? '$reg · ${first.reason} · ' : ''}'
            '$paused ${paused == 1 ? 'trip has' : 'trips have'} new '
            'bookings paused',
        busId: '${first.d['busId']}', busRegistration: reg));
  }
  if (draftsWaiting > 0) {
    attention.add(AttentionItem(AttentionKind.draftsWaiting,
        count: draftsWaiting,
        detail: 'Review the seat layout, then open bookings'));
  }

  return HomeSnapshot(
    now: now,
    today: TodaySummary(bookings: bookings, seats: seats, money: money,
        messages: usage),
    departures: departures,
    attention: attention,
    unavailable: unavailable,
  );
}

Booking? _parse(DocumentSnapshot<Map<String, dynamic>> doc) {
  try {
    return Booking.fromSnapshot(doc);
  } on FormatException {
    return null;
  }
}

/// One open trip as the homepage shows it (seat count as on the Trips
/// screen; a maintenance hold pauses new bookings).
Future<HomeDeparture?> _departure(FirebaseFirestore db, String id) async {
  final ref = db.collection('trips').doc(id);
  final results = await Future.wait([
    ref.get(const GetOptions(source: Source.server)),
    ref.collection('seat_reservations').count().get(),
  ]);
  final t = (results[0] as DocumentSnapshot<Map<String, dynamic>>).data();
  final dep = t?['departureAt'];
  if (t == null || t['status'] != 'open' || !belongsHere(t['testOnly']) ||
      dep is! Timestamp) {
    return null;
  }
  final total = (t['seatCount'] as int?) ?? 0;
  final booked = (results[1] as AggregateQuerySnapshot).count ?? 0;
  final route = t['route'] is Map ? t['route'] as Map : const {};
  final bus = t['bus'] is Map ? t['bus'] as Map : const {};
  final hold = await activeMaintenanceBlock(t);
  final fin = t['financeSummary'] is Map
      ? t['financeSummary'] as Map
      : const {};
  final att = t['attendanceSummary'] is Map
      ? t['attendanceSummary'] as Map
      : const {};
  String? attStatus(String role) {
    final entry = att[role];
    return entry is Map && entry['status'] is String
        ? entry['status'] as String
        : null;
  }

  return HomeDeparture(
    tripId: id,
    route: '${route['name'] ?? 'Route'}',
    departure: dep.toDate(),
    bus: '${bus['registration'] ?? ''}',
    isAc: bus['isAc'] == true,
    fareMinor: (t['fareMinor'] as int?) ?? 0,
    available: total - booked,
    total: total,
    hold: hold == null ? null
        : 'bus ${bus['registration'] ?? ''} is in maintenance '
            '(${hold.reason})',
    crewSpendMinor: (fin['crewSpendMinor'] as num?)?.toInt() ?? 0,
    totalExpenseMinor: (fin['totalExpenseMinor'] as num?)?.toInt() ?? 0,
    driverStatus: attStatus('driver'),
    conductorStatus: attStatus('conductor'),
  );
}
