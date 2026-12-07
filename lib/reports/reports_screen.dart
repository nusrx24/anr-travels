import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import '../common/format.dart';
import '../history/booking_history.dart';
import '../staff/staff_access.dart';
import 'report_models.dart';

/// Reports for people with "View reports". Figures are computed by Cloud
/// Functions from the existing receipts and bookings; the server checks the
/// permission again on every request.
class ReportsScreen extends StatelessWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final access = StaffAccess.of(context);
    if (!access.can(StaffAccess.viewReports)) {
      return Scaffold(
        appBar: AppBar(title: const Text('Reports')),
        body: Center(child: Text(access.deny(StaffAccess.viewReports)!)),
      );
    }
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Reports'),
          bottom: const TabBar(tabs: [
            Tab(text: 'Cash movement'),
            Tab(text: 'Trips'),
          ]),
        ),
        body: const TabBarView(children: [
          _ReportTab(kind: _Kind.cash),
          _ReportTab(kind: _Kind.trips),
        ]),
      ),
    );
  }
}

enum _Kind { cash, trips }

class _ReportTab extends StatefulWidget {
  const _ReportTab({required this.kind});
  final _Kind kind;

  @override
  State<_ReportTab> createState() => _ReportTabState();
}

class _ReportTabState extends State<_ReportTab>
    with AutomaticKeepAliveClientMixin {
  static const pageSize = 25;
  late DateTime fromDay; // Sri Lankan calendar days, as UTC dates
  late DateTime toDay;
  String? tripId;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> trips = [];
  bool loading = false;
  String? error;
  CashReport? cash;
  TripReport? tripReport;
  int shownRows = pageSize;

  bool get isCash => widget.kind == _Kind.cash;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final now = toSriLanka(DateTime.now());
    final today = DateTime.utc(now.year, now.month, now.day);
    // Cash: the last 7 days. Trips: departures from today for 7 days.
    fromDay = isCash ? today.subtract(const Duration(days: 6)) : today;
    toDay = isCash ? today : today.add(const Duration(days: 6));
    loadTrips();
    run();
  }

  Future<void> loadTrips() async {
    try {
      final snap = await FirebaseFirestore.instance.collection('trips')
          .orderBy('departureAt', descending: true).limit(50).get();
      if (mounted) setState(() => trips = snap.docs);
    } catch (_) {
      // The trip filter stays empty; the report still works.
    }
  }

  Future<void> run() async {
    setState(() {
      loading = true;
      error = null;
      shownRows = pageSize;
      // Never leave earlier totals on screen under the new range: if this
      // request fails (e.g. the range is too long), no totals are shown.
      if (isCash) {
        cash = null;
      } else {
        tripReport = null;
      }
    });
    try {
      final result = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable(isCash ? 'cashReport' : 'tripReport',
              options: HttpsCallableOptions(
                  timeout: const Duration(seconds: 130)))
          .call({'fromDay': dayKey(fromDay), 'toDay': dayKey(toDay),
            'tripId': tripId});
      final data = Map<String, dynamic>.from(result.data as Map);
      if (!mounted) return;
      setState(() {
        if (isCash) {
          cash = CashReport(data);
        } else {
          tripReport = TripReport(data);
        }
      });
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        setState(() => error = e.code == 'permission-denied'
            ? 'You do not have permission to view reports.'
            : '${e.message ?? 'The report could not be created'} '
                'No totals are shown for this range. (${e.code})');
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'The report could not be loaded. Check the '
            'connection and try again.');
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> pickDates() async {
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2024),
      lastDate: DateTime(toSriLanka(DateTime.now()).year + 2, 12, 31),
      initialDateRange: DateTimeRange(
          start: DateTime(fromDay.year, fromDay.month, fromDay.day),
          end: DateTime(toDay.year, toDay.month, toDay.day)),
      helpText: isCash ? 'Payment/refund dates (Sri Lanka)'
          : 'Departure dates (Sri Lanka)',
    );
    if (range == null || !mounted) return;
    setState(() {
      fromDay = DateTime.utc(range.start.year, range.start.month,
          range.start.day);
      toDay = DateTime.utc(range.end.year, range.end.month, range.end.day);
    });
    await run();
  }

  String tripLabel(QueryDocumentSnapshot<Map<String, dynamic>> t) {
    final d = t.data();
    final route = d['route'] is Map ? (d['route'] as Map)['name'] : null;
    return '${formatTimestamp(d['departureAt'])} · ${route ?? 'Route'}';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    return Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 860),
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          color: theme.colorScheme.secondaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Semantics(
              liveRegion: true,
              child: Text(isCash
                  ? 'Basis: PAYMENT AND REFUND DATES — money actually '
                      'received or returned on each Sri Lankan day, '
                      'whatever the trip date. A cancellation counts only '
                      'when its refund is recorded.'
                  : 'Basis: TRIP DEPARTURE DATES — trips departing on these '
                      'Sri Lankan days. Money figures are totals for those '
                      'trips\' bookings, whenever the money moved.',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center, children: [
          ActionChip(
            avatar: const Icon(Icons.date_range, size: 18),
            label: Text('${dayLabel(dayKey(fromDay))} – '
                '${dayLabel(dayKey(toDay))}'),
            onPressed: loading ? null : pickDates,
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: DropdownButtonFormField<String?>(
              isExpanded: true,
              initialValue: tripId,
              key: ValueKey('trip-$tripId-${trips.length}'),
              decoration: const InputDecoration(labelText: 'Trip',
                  isDense: true, border: OutlineInputBorder()),
              items: [
                const DropdownMenuItem(value: null, child: Text('All trips')),
                for (final t in trips)
                  DropdownMenuItem(value: t.id, child: Text(tripLabel(t),
                      overflow: TextOverflow.ellipsis)),
              ],
              onChanged: loading ? null : (v) {
                setState(() => tripId = v);
                run();
              },
            ),
          ),
          IconButton(onPressed: loading ? null : run, tooltip: 'Refresh',
              icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 8),
        if (error != null)
          Text(error!, style: TextStyle(color: theme.colorScheme.error)),
        if (loading) const LinearProgressIndicator(),
        if (isCash && cash != null) ...cashBody(cash!, theme),
        if (!isCash && tripReport != null) ...tripBody(tripReport!, theme),
      ]),
    ));
  }

  Widget figure(String label, String value, {bool strong = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(label)),
          Text(value, style: strong
              ? const TextStyle(fontWeight: FontWeight.w700) : null),
        ]),
      );

  List<Widget> cashBody(CashReport r, ThemeData theme) {
    final t = r.totals;
    String split(int cash, int bank, int other) => 'cash ${formatMoney(cash)}'
        ' · bank ${formatMoney(bank)}'
        '${other != 0 ? ' · other ${formatMoney(other)}' : ''}';
    return [
      Card(child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Period total', style: theme.textTheme.titleMedium),
          figure('Received (${t.payments} payments)', formatMoney(t.received)),
          Text(split(t.receivedCash, t.receivedBank, t.receivedOther),
              style: theme.textTheme.bodySmall),
          figure('Returned (${t.refunds} refunds)', formatMoney(t.returned)),
          Text(split(t.returnedCash, t.returnedBank, t.returnedOther),
              style: theme.textTheme.bodySmall),
          const Divider(),
          figure('Net collected (received − returned)', formatMoney(t.net),
              strong: true),
          Text('Cash movement only. This is not profit: costs such as fuel, '
              'wages and repairs are not included.',
              style: theme.textTheme.bodySmall),
        ]),
      )),
      const SizedBox(height: 8),
      Text('By day (Sri Lankan time)', style: theme.textTheme.titleMedium),
      for (final d in r.days)
        Card(child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(dayLabel(d.day),
                style: const TextStyle(fontWeight: FontWeight.w600)),
            if (d.isEmpty)
              const Text('No payments or refunds recorded.')
            else ...[
              figure('Received', formatMoney(d.received)),
              Text(split(d.receivedCash, d.receivedBank, d.receivedOther),
                  style: theme.textTheme.bodySmall),
              figure('Returned', formatMoney(d.returned)),
              figure('Net collected', formatMoney(d.net), strong: true),
            ],
          ]),
        )),
    ];
  }

  List<Widget> tripBody(TripReport r, ThemeData theme) {
    final t = r.totals;
    final rows = r.rows.take(shownRows).toList();
    return [
      Card(child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Totals for all ${r.rows.length} trip'
              '${r.rows.length == 1 ? '' : 's'}',
              style: theme.textTheme.titleMedium),
          figure('Confirmed bookings', '${t.confirmed}'),
          figure('Seats occupied', '${t.occupiedSeats} of ${t.seatCount}'),
          figure('Cancelled bookings (shown separately)', '${t.cancelled}'),
          figure('Active booking value', formatMoney(t.activeValue)),
          figure('Customers still owe (confirmed only)',
              formatMoney(t.outstanding), strong: true),
          figure('Money received', formatMoney(t.received)),
          figure('Refunds returned', formatMoney(t.refundsReturned)),
          figure('Refunds still owed to customers',
              formatMoney(t.refundLiability), strong: true),
        ]),
      )),
      const SizedBox(height: 8),
      if (r.rows.isEmpty) const Text('No trips depart in this range.'),
      for (final row in rows)
        Card(child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text('${formatFriendlyTime(row.departure)} · ${row.route}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            Text('${row.bus} · ${row.status}'
                '${row.maintenanceHold ? ' · BUS UNAVAILABLE (maintenance): '
                    'new bookings paused' : ''}'),
            figure('Confirmed / cancelled',
                '${row.confirmed} / ${row.cancelled}'),
            figure('Seats occupied', '${row.occupiedSeats} of ${row.seatCount}'),
            figure('Active value · still owed', '${formatMoney(row.activeValue)}'
                ' · ${formatMoney(row.outstanding)}'),
            figure('Received · refunds returned', '${formatMoney(row.received)}'
                ' · ${formatMoney(row.refundsReturned)}'),
            figure('Refunds still owed', formatMoney(row.refundLiability)),
          ]),
        )),
      if (r.rows.length > shownRows)
        OutlinedButton(
          onPressed: () => setState(() => shownRows += pageSize),
          child: Text('Show ${pageSize.clamp(0, r.rows.length - shownRows)} '
              'more trips'),
        )
      else if (r.rows.isNotEmpty)
        Center(child: Text('All ${r.rows.length} trips shown',
            style: theme.textTheme.bodySmall)),
    ];
  }
}
