import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../booking_screen.dart';
import '../common/anr_theme.dart';
import '../common/format.dart';
import '../common/server.dart';
import '../fleet/trip_finance_screen.dart';
import '../history/booking_history.dart';
import '../staff/staff_access.dart';
import 'report_charts.dart';
import 'report_models.dart';

enum _Kind { cash, trips }

/// Executive Corbel Ocean Blue reports workspace for staff with "View reports".
///
/// Figures come strictly from server-side Cloud Functions (`cashReport` and
/// `tripReport`). Always distinguishes booking value from cash collected, and
/// clearly notes that cash movement is not profit.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  _Kind activeKind = _Kind.trips;

  @override
  Widget build(BuildContext context) {
    final access = StaffAccess.of(context);
    if (!access.can(StaffAccess.viewReports)) {
      return CorbelBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const Text('Reports'),
          ),
          body: Center(child: Text(access.deny(StaffAccess.viewReports)!)),
        ),
      );
    }
    final wideBar = MediaQuery.sizeOf(context).width >= 640;
    final switcher = CorbelSegmented<_Kind>(
      items: const [
        (id: _Kind.cash, label: 'Cash movement'),
        (id: _Kind.trips, label: 'Trips & occupancy'),
      ],
      value: activeKind,
      onChanged: (k) => setState(() => activeKind = k),
    );
    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const BarTitle('Reports & Analytics'),
          actions: [
            if (wideBar)
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: switcher,
              ),
          ],
        ),
        body: Column(
          children: [
            if (!wideBar)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Center(child: switcher),
              ),
            Expanded(
              child: IndexedStack(
                index: activeKind == _Kind.cash ? 0 : 1,
                children: const [
                  _ReportTab(kind: _Kind.cash),
                  _ReportTab(kind: _Kind.trips),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReportTab extends StatefulWidget {
  const _ReportTab({required this.kind});
  final _Kind kind;

  @override
  State<_ReportTab> createState() => _ReportTabState();
}

class _ReportTabState extends State<_ReportTab>
    with AutomaticKeepAliveClientMixin {
  static const pageSize = 25;
  late DateTime fromDay;
  late DateTime toDay;
  String activePreset = '7d';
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

  DateTime get _todaySriLanka {
    final now = toSriLanka(DateTime.now());
    return DateTime.utc(now.year, now.month, now.day);
  }

  @override
  void initState() {
    super.initState();
    final today = _todaySriLanka;
    fromDay = isCash ? today.subtract(const Duration(days: 6)) : today;
    toDay = isCash ? today : today.add(const Duration(days: 6));
    loadTrips();
    run();
  }

  Future<void> loadTrips() async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('trips')
          .orderBy('departureAt', descending: true)
          .limit(50)
          .get();
      if (mounted) setState(() => trips = snap.docs);
    } catch (_) {
      // Trip filter remains empty; report still works.
    }
  }

  Future<void> _applyPreset(String preset) async {
    final today = _todaySriLanka;
    setState(() {
      activePreset = preset;
      switch (preset) {
        case 'today':
          fromDay = today;
          toDay = today;
        case '7d':
          fromDay = isCash ? today.subtract(const Duration(days: 6)) : today;
          toDay = isCash ? today : today.add(const Duration(days: 6));
        case 'past7':
          fromDay = today.subtract(const Duration(days: 6));
          toDay = today;
        case '30d':
          fromDay = isCash
              ? today.subtract(const Duration(days: 29))
              : today.subtract(const Duration(days: 6));
          toDay = isCash ? today : today.add(const Duration(days: 23));
      }
    });
    await run();
  }

  Future<void> run() async {
    setState(() {
      loading = true;
      error = null;
      shownRows = pageSize;
      if (isCash) {
        cash = null;
      } else {
        tripReport = null;
      }
    });
    try {
      final result = await serverAction(
        isCash ? 'cashReport' : 'tripReport',
        timeout: const Duration(seconds: 130),
      ).call({
        'fromDay': dayKey(fromDay),
        'toDay': dayKey(toDay),
        'tripId': tripId,
      });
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
        end: DateTime(toDay.year, toDay.month, toDay.day),
      ),
      helpText: isCash
          ? 'Payment/refund dates (Sri Lanka)'
          : 'Departure dates (Sri Lanka)',
    );
    if (range == null || !mounted) return;
    setState(() {
      activePreset = 'custom';
      fromDay =
          DateTime.utc(range.start.year, range.start.month, range.start.day);
      toDay = DateTime.utc(range.end.year, range.end.month, range.end.day);
    });
    await run();
  }

  Future<void> _copyCsv() async {
    final lines = <String>[];
    if (isCash && cash != null) {
      lines.add(
          'Date,Payments,Received (LKR),Cash (LKR),Bank (LKR),Refunds,Returned (LKR),Net Collected (LKR),Crew Expenses (LKR),Other Expenses (LKR),Total Expenses (LKR),Net Profit (LKR)');
      for (final d in cash!.days) {
        lines.add([
          dayLabel(d.day),
          d.payments,
          (d.received / 100).toStringAsFixed(2),
          (d.receivedCash / 100).toStringAsFixed(2),
          (d.receivedBank / 100).toStringAsFixed(2),
          d.refunds,
          (d.returned / 100).toStringAsFixed(2),
          (d.net / 100).toStringAsFixed(2),
          (d.crewExpenses / 100).toStringAsFixed(2),
          (d.otherExpenses / 100).toStringAsFixed(2),
          (d.expenses / 100).toStringAsFixed(2),
          (d.netProfit / 100).toStringAsFixed(2),
        ].join(','));
      }
    } else if (!isCash && tripReport != null) {
      lines.add(
          'Departure,Route,Bus,Status,Confirmed,Cancelled,Seats Occupied,Seat Capacity,Active Value (LKR),Received (LKR),Still Owed (LKR),Refunds Returned (LKR),Refunds Owed (LKR),Driver Spend (LKR),Conductor Spend (LKR),Crew Spend (LKR),Other Expenses (LKR),Total Expenses (LKR),Net Profit Cash (LKR),Projected Profit (LKR)');
      for (final row in tripReport!.rows) {
        lines.add([
          '"${formatFriendlyTime(row.departure)}"',
          '"${row.route.replaceAll('"', '""')}"',
          '"${row.bus}"',
          row.status,
          row.confirmed,
          row.cancelled,
          row.occupiedSeats,
          row.seatCount,
          (row.activeValue / 100).toStringAsFixed(2),
          (row.received / 100).toStringAsFixed(2),
          (row.outstanding / 100).toStringAsFixed(2),
          (row.refundsReturned / 100).toStringAsFixed(2),
          (row.refundLiability / 100).toStringAsFixed(2),
          (row.driverSpend / 100).toStringAsFixed(2),
          (row.conductorSpend / 100).toStringAsFixed(2),
          (row.crewSpend / 100).toStringAsFixed(2),
          (row.otherExpense / 100).toStringAsFixed(2),
          (row.totalExpense / 100).toStringAsFixed(2),
          (row.netProfit / 100).toStringAsFixed(2),
          (row.projectedProfit / 100).toStringAsFixed(2),
        ].join(','));
      }
    } else {
      return;
    }
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('CSV report copied to clipboard (paste into Excel/Sheets)'),
      ),
    );
  }

  String tripLabel(QueryDocumentSnapshot<Map<String, dynamic>> t) {
    final d = t.data();
    final route = d['route'] is Map ? (d['route'] as Map)['name'] : null;
    return '${formatTimestamp(d['departureAt'])} · ${route ?? 'Route'}';
  }

  String _compactRs(double minor) {
    final rs = minor / 100.0;
    if (rs >= 100000) return 'Rs.${(rs / 1000).toStringAsFixed(0)}k';
    if (rs >= 1000) return 'Rs.${(rs / 1000).toStringAsFixed(1)}k';
    return 'Rs.${rs.round()}';
  }

  String _shortDay(String yyyyMmDd) {
    final parts = yyyyMmDd.split('-');
    if (parts.length != 3) return yyyyMmDd;
    const months = [
      '',
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec'
    ];
    final m = int.tryParse(parts[1]) ?? 0;
    final d = int.tryParse(parts[2]) ?? 0;
    return m >= 1 && m <= 12 ? '$d ${months[m]}' : yyyyMmDd;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final hasData = (isCash && cash != null) || (!isCash && tripReport != null);

    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 980;
      final hPad = wide ? 28.0 : 16.0;
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1400),
          child: ListView(
            padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 40),
            children: [
              // Command & Filter Bar
              CorbelGlassPane(
                padding: EdgeInsets.all(wide ? 16 : 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        // Quick preset pills
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _presetChip('today', 'Today'),
                            _presetChip('7d', isCash ? 'Last 7 days' : 'Next 7 days'),
                            if (!isCash) _presetChip('past7', 'Past 7 days'),
                            _presetChip('30d', '30 days'),
                            ActionChip(
                              avatar:
                                  const Icon(Icons.date_range_outlined, size: 16),
                              label: Text(
                                '${dayLabel(dayKey(fromDay))} – ${dayLabel(dayKey(toDay))}',
                              ),
                              onPressed: loading ? null : pickDates,
                            ),
                          ],
                        ),
                        // Trip dropdown + Copy CSV + Refresh
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SizedBox(
                              width: wide ? 250 : 210,
                              height: 38,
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
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 7),
                                  filled: true,
                                  fillColor: Colors.white,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(999),
                                    borderSide:
                                        const BorderSide(color: AnrColors.line),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(999),
                                    borderSide:
                                        const BorderSide(color: AnrColors.line),
                                  ),
                                ),
                                items: [
                                  const DropdownMenuItem(
                                      value: null, child: Text('All trips')),
                                  for (final t in trips)
                                    DropdownMenuItem(
                                      value: t.id,
                                      child: Text(tripLabel(t),
                                          overflow: TextOverflow.ellipsis),
                                    ),
                                ],
                                onChanged: loading
                                    ? null
                                    : (v) {
                                        setState(() => tripId = v);
                                        run();
                                      },
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: loading || !hasData ? null : _copyCsv,
                              icon: const Icon(Icons.download_outlined, size: 16),
                              label: const Text('Copy CSV'),
                            ),
                            FilledButton.icon(
                              onPressed: loading ? null : run,
                              icon: const Icon(Icons.refresh_rounded, size: 17),
                              label: const Text('Refresh'),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: AnrColors.tileIce,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.info_outline_rounded,
                              size: 16, color: AnrColors.ocean),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                isCash
                                    ? 'Basis: Payment & refund dates (Sri Lanka). Cash movement only — expenses such as fuel, wages, and repairs are not included (this is not profit).'
                                    : 'Basis: Trip departure dates (Sri Lanka). Active booking value is shown separately from money received.',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: AnrColors.ink,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: CorbelGlassPane(
                    color: AnrColors.downSoft,
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      error!,
                      style: const TextStyle(
                        color: AnrColors.down,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),

              if (loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator()),
                ),

              if (!loading && isCash && cash != null)
                ..._cashDashboard(cash!, box.maxWidth, wide),

              if (!loading && !isCash && tripReport != null)
                ..._tripsDashboard(tripReport!, box.maxWidth, wide),
            ],
          ),
        ),
      );
    });
  }

  Widget _presetChip(String id, String label) {
    final selected = activePreset == id;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: loading ? null : (_) => _applyPreset(id),
    );
  }

  Widget _kpiRow(
    double maxWidth,
    List<({String label, String value, String detail, IconData icon, Color bg})>
        tiles,
  ) {
    final cols = maxWidth >= 1060
        ? 3
        : maxWidth >= 360
            ? 2
            : 1;
    final hPad = maxWidth >= 980 ? 56.0 : 32.0;
    final tileW =
        ((maxWidth.clamp(0, 1400) - hPad - 14 * (cols - 1)) / cols)
            .floorToDouble();

    return Wrap(
      spacing: 14,
      runSpacing: 14,
      children: [
        for (final t in tiles)
          SizedBox(
            width: tileW,
            child: CorbelTile(
              color: t.bg,
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(t.icon, size: 15, color: AnrColors.muted),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          t.label,
                          style: const TextStyle(
                            color: AnrColors.muted,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      t.value,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                        color: AnrColors.ink,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    t.detail,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AnrColors.muted,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // CASH MOVEMENT ANALYTICS DASHBOARD
  // ---------------------------------------------------------------------------
  List<Widget> _cashDashboard(CashReport r, double maxWidth, bool wide) {
    final t = r.totals;
    final retainRatio = t.received <= 0
        ? 0.0
        : (t.net / t.received).clamp(0.0, 1.0);
    final retainPct = (retainRatio * 100).round();
    final bankPct = t.received <= 0
        ? 0
        : ((t.receivedBank / t.received) * 100).round();

    final kpis = _kpiRow(maxWidth, [
      (
        label: 'Money received',
        value: formatMoney(t.received),
        detail: '${t.payments} ${t.payments == 1 ? 'payment' : 'payments'} recorded',
        icon: Icons.payments_outlined,
        bg: AnrColors.tileSky,
      ),
      (
        label: 'Refunds returned',
        value: formatMoney(t.returned),
        detail: '${t.refunds} ${t.refunds == 1 ? 'refund' : 'refunds'} paid back',
        icon: Icons.undo_rounded,
        bg: AnrColors.tileMint,
      ),
      (
        label: 'Net collected',
        value: formatMoney(t.net),
        detail: 'Cash ${formatMoney(t.receivedCash)} · Bank ${formatMoney(t.receivedBank)} ($bankPct%)',
        icon: Icons.account_balance_wallet_outlined,
        bg: AnrColors.tileMist,
      ),
      (
        label: 'Crew & trip expenses',
        value: formatMoney(t.expenses),
        detail: 'Crew ${formatMoney(t.crewExpenses)} · Other ${formatMoney(t.otherExpenses)}',
        icon: Icons.receipt_long_outlined,
        bg: AnrColors.tileIce,
      ),
      (
        label: 'Net profit',
        value: formatMoney(t.netProfit),
        detail: 'Net collected − recorded expenses',
        icon: Icons.savings_outlined,
        bg: t.netProfit >= 0 ? AnrColors.upSoft : AnrColors.downSoft,
      ),
    ]);

    final gaugeCard = CorbelTile(
      color: AnrColors.ocean,
      dark: true,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Text(
                'Net retention',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Spacer(),
              Icon(Icons.insights_rounded, color: AnrColors.tileSky, size: 18),
            ],
          ),
          const SizedBox(height: 10),
          CorbelArcGauge(
            ratio: retainRatio,
            valueText: t.received <= 0 ? '—' : '$retainPct%',
            subtitle: t.received <= 0
                ? 'No receipts in range'
                : 'kept after refunds',
          ),
          const SizedBox(height: 16),
          Text(
            t.returned == 0
                ? 'Zero refunds in this period'
                : '${formatMoney(t.returned)} returned across ${t.refunds} refund(s)',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Net profit after ${formatMoney(t.expenses)} in recorded crew & '
            'trip expenses: ${formatMoney(t.netProfit)}.',
            style: const TextStyle(color: Color(0xC2FFFFFF), fontSize: 12.5),
          ),
        ],
      ),
    );

    final dailyItems = [
      for (final d in r.days.reversed.take(14))
        BarChartDatum(
          label: _shortDay(d.day),
          primary: d.received.toDouble(),
          secondary: d.returned > 0 ? d.returned.toDouble() : null,
          primaryText: formatMoney(d.received),
          secondaryText: d.returned > 0 ? formatMoney(d.returned) : 'Rs. 0.00',
          detail: 'Net ${formatMoney(d.net)} · ${d.payments} pmt',
        ),
    ];

    final chartCard = CorbelGlassPane(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'Daily cash movement',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AnrColors.ink,
                ),
              ),
              const Spacer(),
              Text(
                '${formatMoney(t.received)} received',
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AnrColors.faint,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          CorbelBarChart(
            items: dailyItems,
            primaryLabel: 'Received',
            secondaryLabel: 'Returned',
            formatAxis: _compactRs,
            emptyText: 'No payments or refunds recorded in this date range.',
          ),
        ],
      ),
    );

    final methodDonut = CorbelGlassPane(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Collections by method',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AnrColors.ink,
            ),
          ),
          const SizedBox(height: 14),
          CorbelDonutChart(
            totalFormatted: formatMoney(t.received),
            totalCaption: 'Total received (${t.payments} payments)',
            segments: [
              DonutSegment(
                label: 'Cash',
                value: t.receivedCash.toDouble(),
                formattedValue: formatMoney(t.receivedCash),
                color: AnrColors.ocean,
              ),
              DonutSegment(
                label: 'Bank transfer',
                value: t.receivedBank.toDouble(),
                formattedValue: formatMoney(t.receivedBank),
                color: AnrColors.cyan,
              ),
              if (t.receivedOther > 0)
                DonutSegment(
                  label: 'Other',
                  value: t.receivedOther.toDouble(),
                  formattedValue: formatMoney(t.receivedOther),
                  color: AnrColors.up,
                ),
            ],
          ),
        ],
      ),
    );

    final ledgerTable = CorbelGlassPane(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(21),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 10),
              child: Text(
                'By day (Sri Lankan time)',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AnrColors.ink,
                ),
              ),
            ),
            Container(
              color: const Color(0x8CFFFFFF),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              child: const Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: Text('Date',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AnrColors.muted)),
                  ),
                  Expanded(
                    flex: 3,
                    child: Text('Received',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AnrColors.muted)),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text('Returned',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AnrColors.muted)),
                  ),
                  Expanded(
                    flex: 3,
                    child: Text('Net collected',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AnrColors.muted)),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            for (final (i, d) in r.days.indexed) ...[
              if (i > 0) const Divider(height: 1),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            dayLabel(d.day),
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                          if (!d.isEmpty)
                            Text(
                              'Cash ${formatMoney(d.receivedCash)} · Bank ${formatMoney(d.receivedBank)}'
                              '${d.expenses > 0 ? ' · Exp ${formatMoney(d.expenses)}' : ''}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AnrColors.faint,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: Text(
                        d.isEmpty ? '—' : formatMoney(d.received),
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight:
                              d.isEmpty ? FontWeight.w400 : FontWeight.w600,
                          color: d.isEmpty ? AnrColors.faint : AnrColors.ink,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        d.returned == 0 ? '—' : formatMoney(d.returned),
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 13,
                          color: d.returned > 0
                              ? AnrColors.down
                              : AnrColors.faint,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: Text(
                        d.isEmpty ? '—' : formatMoney(d.net),
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: d.isEmpty ? AnrColors.faint : AnrColors.up,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );

    return [
      kpis,
      const SizedBox(height: 16),
      if (wide)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 4, child: gaugeCard),
            const SizedBox(width: 16),
            Expanded(flex: 8, child: chartCard),
          ],
        )
      else ...[
        gaugeCard,
        const SizedBox(height: 14),
        chartCard,
      ],
      const SizedBox(height: 16),
      if (wide)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 5, child: methodDonut),
            const SizedBox(width: 16),
            Expanded(flex: 7, child: ledgerTable),
          ],
        )
      else ...[
        methodDonut,
        const SizedBox(height: 14),
        ledgerTable,
      ],
    ];
  }

  // ---------------------------------------------------------------------------
  // TRIPS & OCCUPANCY ANALYTICS DASHBOARD
  // ---------------------------------------------------------------------------
  List<Widget> _tripsDashboard(TripReport r, double maxWidth, bool wide) {
    final t = r.totals;
    final occRatio =
        t.seatCount <= 0 ? 0.0 : (t.occupiedSeats / t.seatCount).clamp(0.0, 1.0);
    final occPct = (occRatio * 100).round();
    final collectedPct = t.activeValue <= 0
        ? 0
        : ((t.received / t.activeValue) * 100).clamp(0, 100).round();

    final kpis = _kpiRow(maxWidth, [
      (
        label: 'Active booking value',
        value: formatMoney(t.activeValue),
        detail: '${t.confirmed} confirmed · ${t.cancelled} cancelled',
        icon: Icons.confirmation_number_outlined,
        bg: AnrColors.tileSky,
      ),
      (
        label: 'Money received',
        value: formatMoney(t.received),
        detail: '$collectedPct% of active booking value',
        icon: Icons.payments_outlined,
        bg: AnrColors.tileMint,
      ),
      (
        label: 'Customers still owe',
        value: formatMoney(t.outstanding),
        detail: 'Unpaid balance on confirmed bookings',
        icon: Icons.pending_actions_outlined,
        bg: AnrColors.tileMist,
      ),
      (
        label: 'Seats occupied',
        value: '${t.occupiedSeats} / ${t.seatCount}',
        detail: '$occPct% across ${r.rows.length} trip${r.rows.length == 1 ? '' : 's'} · Refunds owed ${formatMoney(t.refundLiability)}',
        icon: Icons.event_seat_outlined,
        bg: AnrColors.tileIce,
      ),
      (
        label: 'Crew & trip expenses',
        value: formatMoney(t.totalExpense),
        detail: 'Driver ${formatMoney(t.driverSpend)} · Cond ${formatMoney(t.conductorSpend)} · Other ${formatMoney(t.otherExpense)}',
        icon: Icons.receipt_long_outlined,
        bg: const Color(0xFFE7F0FD),
      ),
      (
        label: 'Net trip profit',
        value: formatMoney(t.netProfit),
        detail: 'Cash profit · Projected ${formatMoney(t.projectedProfit)}',
        icon: Icons.savings_outlined,
        bg: t.netProfit >= 0 ? AnrColors.upSoft : AnrColors.downSoft,
      ),
    ]);

    final occupancyGauge = CorbelTile(
      color: AnrColors.ocean,
      dark: true,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Text(
                'Seat occupancy',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Spacer(),
              Icon(Icons.directions_bus_outlined,
                  color: AnrColors.tileSky, size: 18),
            ],
          ),
          const SizedBox(height: 10),
          CorbelArcGauge(
            ratio: occRatio,
            valueText: '$occPct%',
            subtitle: '${t.occupiedSeats} of ${t.seatCount} seats booked',
          ),
          const SizedBox(height: 16),
          Text(
            occPct >= 75
                ? 'High occupancy across scheduled trips'
                : occPct >= 35
                    ? 'Steady seat fill across ${r.rows.length} trip(s)'
                    : 'Seats still open for booking',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Confirmed: ${t.confirmed} · Cancelled: ${t.cancelled} · '
            'Refunds returned: ${formatMoney(t.refundsReturned)}',
            style: const TextStyle(color: Color(0xC2FFFFFF), fontSize: 12.5),
          ),
        ],
      ),
    );

    final tripBars = [
      for (final row in r.rows.take(12))
        BarChartDatum(
          label: row.departure != null
              ? '${sriLankaDay(row.departure!).split(',').last.trim()} · ${row.route}'
              : row.route,
          primary: row.activeValue.toDouble(),
          secondary: row.received.toDouble(),
          primaryText: formatMoney(row.activeValue),
          secondaryText: formatMoney(row.received),
          detail:
              '${row.occupiedSeats}/${row.seatCount} seats · Due ${formatMoney(row.outstanding)}',
        ),
    ];

    final tripBarCard = CorbelGlassPane(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'Booking value vs received by trip',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AnrColors.ink,
                ),
              ),
              const Spacer(),
              Text(
                '${r.rows.length} trip${r.rows.length == 1 ? '' : 's'}',
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AnrColors.faint,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          CorbelBarChart(
            items: tripBars,
            primaryLabel: 'Booking value',
            secondaryLabel: 'Received',
            formatAxis: _compactRs,
            emptyText: 'No trips depart in this date range.',
          ),
        ],
      ),
    );

    final moneySplitCard = CorbelGlassPane(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Payment collection split',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AnrColors.ink,
            ),
          ),
          const SizedBox(height: 14),
          CorbelDonutChart(
            totalFormatted: formatMoney(t.activeValue),
            totalCaption: 'Total active booking value',
            segments: [
              DonutSegment(
                label: 'Money received',
                value: t.received.toDouble(),
                formattedValue: formatMoney(t.received),
                color: AnrColors.up,
              ),
              DonutSegment(
                label: 'Customers still owe',
                value: t.outstanding.toDouble(),
                formattedValue: formatMoney(t.outstanding),
                color: AnrColors.ocean,
              ),
              if (t.refundLiability > 0)
                DonutSegment(
                  label: 'Refunds still owed',
                  value: t.refundLiability.toDouble(),
                  formattedValue: formatMoney(t.refundLiability),
                  color: AnrColors.down,
                ),
            ],
          ),
        ],
      ),
    );

    final rows = r.rows.take(shownRows).toList();
    final tripsTable = CorbelGlassPane(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(21),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
              child: Row(
                children: [
                  Text(
                    'Trip breakdown (${r.rows.length})',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AnrColors.ink,
                    ),
                  ),
                  const Spacer(),
                  const Text(
                    'Tap a trip to open seats',
                    style: TextStyle(fontSize: 12, color: AnrColors.faint),
                  ),
                ],
              ),
            ),
            if (rows.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('No trips depart in this date range.',
                    style: TextStyle(color: AnrColors.muted)),
              )
            else ...[
              for (final (i, row) in rows.indexed) ...[
                if (i > 0) const Divider(height: 1),
                _tripRowTile(row),
              ],
            ],
            if (r.rows.length > shownRows)
              Padding(
                padding: const EdgeInsets.all(14),
                child: Center(
                  child: OutlinedButton(
                    onPressed: () => setState(() => shownRows += pageSize),
                    child: Text(
                      'Show ${pageSize.clamp(0, r.rows.length - shownRows)} more trips',
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    return [
      kpis,
      const SizedBox(height: 16),
      if (wide)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 4, child: occupancyGauge),
            const SizedBox(width: 16),
            Expanded(flex: 8, child: tripBarCard),
          ],
        )
      else ...[
        occupancyGauge,
        const SizedBox(height: 14),
        tripBarCard,
      ],
      const SizedBox(height: 16),
      if (wide)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 5, child: moneySplitCard),
            const SizedBox(width: 16),
            Expanded(flex: 7, child: tripsTable),
          ],
        )
      else ...[
        moneySplitCard,
        const SizedBox(height: 14),
        tripsTable,
      ],
    ];
  }

  Widget _tripRowTile(TripRow row) {
    final pct = row.seatCount <= 0
        ? 0.0
        : (row.occupiedSeats / row.seatCount).clamp(0.0, 1.0);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        hoverColor: const Color(0x88FFFFFF),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => BookingScreen(tripId: row.tripId),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${formatFriendlyTime(row.departure)} · ${row.route}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: AnrColors.ink,
                          ),
                        ),
                        Text(
                          '${row.bus} · ${row.confirmed} confirmed'
                          '${row.cancelled > 0 ? ' · ${row.cancelled} cancelled' : ''}'
                          '${row.maintenanceHold ? ' · BUS UNAVAILABLE' : ''}',
                          style: TextStyle(
                            fontSize: 12,
                            color: row.maintenanceHold
                                ? AnrColors.down
                                : AnrColors.faint,
                            fontWeight: row.maintenanceHold
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  StatusPill(row.status, good: row.status == 'open'),
                ],
              ),
              const SizedBox(height: 10),
              // Occupancy visual bar + financial strip
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Seats: ${row.occupiedSeats} / ${row.seatCount} (${(pct * 100).round()}%)',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AnrColors.muted,
                          ),
                        ),
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: pct,
                            minHeight: 6,
                            color: AnrColors.ocean,
                            backgroundColor: AnrColors.well,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 20),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        'Value ${formatMoney(row.activeValue)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        'Rec ${formatMoney(row.received)} · Due ${formatMoney(row.outstanding)}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: row.outstanding > 0
                              ? AnrColors.down
                              : AnrColors.up,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // Per-trip crew spend, total expenses & live profit strip
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F8FF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFD5E6FA)),
                ),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Crew ${formatMoney(row.crewSpend)} · '
                      'Other ${formatMoney(row.otherExpense)} · '
                      'Total exp ${formatMoney(row.totalExpense)}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AnrColors.muted,
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Profit ${formatMoney(row.netProfit)} '
                          '(Proj ${formatMoney(row.projectedProfit)})',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: row.netProfit >= 0
                                ? AnrColors.up
                                : AnrColors.down,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () async {
                            await Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) =>
                                    TripFinanceScreen(tripId: row.tripId),
                              ),
                            );
                            if (mounted) await run();
                          },
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                          ),
                          icon: const Icon(Icons.trending_up_rounded, size: 15),
                          label: const Text('Crew & profit'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
