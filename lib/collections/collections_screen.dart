import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import '../common/anr_theme.dart';
import '../common/format.dart';
import '../common/server.dart';
import '../payment_screen.dart';
import '../reports/report_models.dart';
import '../staff/staff_access.dart';
import 'collections_models.dart';

/// Payments received and refunds returned, grouped by staff collector for
/// daily cash handover (basis: payment/refund date in Sri Lankan time).
class CollectionsScreen extends StatefulWidget {
  const CollectionsScreen({super.key});

  @override
  State<CollectionsScreen> createState() => _CollectionsScreenState();
}

class _CollectionsScreenState extends State<CollectionsScreen> {
  late DateTime from;
  late DateTime to;
  String? collectorUid;
  bool loading = true;
  String? error;
  CollectionsReport? report;

  @override
  void initState() {
    super.initState();
    final sl = toSriLanka(DateTime.now());
    final today = DateTime.utc(sl.year, sl.month, sl.day);
    from = today;
    to = today;
    load();
  }

  DateTime get _today {
    final sl = toSriLanka(DateTime.now());
    return DateTime.utc(sl.year, sl.month, sl.day);
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
      report = null;
    });
    try {
      final res = await serverAction('collectionsReport',
              timeout: const Duration(seconds: 90))
          .call({
        'fromDay': dayKey(from),
        'toDay': dayKey(to),
        if (collectorUid != null) 'collectorUid': collectorUid,
      });
      if (!mounted) return;
      setState(() {
        report = CollectionsReport(Map<String, dynamic>.from(res.data as Map));
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() => error = e.message ?? 'Could not load collections (${e.code}).');
    } catch (_) {
      if (!mounted) return;
      setState(() => error = 'Could not load collections. Check your connection.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> pickDate(bool isFrom) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: isFrom ? from : to,
      firstDate: DateTime.utc(2024, 1, 1),
      lastDate: _today.add(const Duration(days: 30)),
    );
    if (picked == null || !mounted) return;
    final utc = DateTime.utc(picked.year, picked.month, picked.day);
    setState(() {
      if (isFrom) {
        from = utc;
        if (to.isBefore(from)) to = from;
      } else {
        to = utc;
        if (from.isAfter(to)) from = to;
      }
    });
    await load();
  }

  void applyPreset(DateTime f, DateTime t) {
    setState(() {
      from = f;
      to = t;
    });
    load();
  }

  @override
  Widget build(BuildContext context) {
    final access = StaffAccess.of(context);
    if (!access.can(StaffAccess.viewReports)) {
      return CorbelBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const BarTitle('Collections'),
          ),
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                access.deny(StaffAccess.viewReports) ??
                    'You do not have permission to view collections.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      );
    }

    final today = _today;
    final yesterday = today.subtract(const Duration(days: 1));
    final weekStart = today.subtract(const Duration(days: 6));
    final monthStart = DateTime.utc(today.year, today.month, 1);

    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const BarTitle('Collections'),
          actions: [
            IconButton(
              onPressed: loading ? null : load,
              tooltip: 'Refresh collections',
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: load,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
                children: [
                  CorbelGlassPane(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Daily cash & bank handover by staff collector (Sri Lankan time).',
                          style: TextStyle(
                            color: AnrColors.muted,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ChoiceChip(
                              label: const Text('Today'),
                              selected: from == today && to == today,
                              onSelected: (_) => applyPreset(today, today),
                            ),
                            ChoiceChip(
                              label: const Text('Yesterday'),
                              selected: from == yesterday && to == yesterday,
                              onSelected: (_) =>
                                  applyPreset(yesterday, yesterday),
                            ),
                            ChoiceChip(
                              label: const Text('Last 7 days'),
                              selected: from == weekStart && to == today,
                              onSelected: (_) => applyPreset(weekStart, today),
                            ),
                            ChoiceChip(
                              label: const Text('This month'),
                              selected: from == monthStart && to == today,
                              onSelected: (_) => applyPreset(monthStart, today),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            OutlinedButton.icon(
                              onPressed: loading ? null : () => pickDate(true),
                              icon: const Icon(Icons.date_range_outlined,
                                  size: 18),
                              label: Text('From ${dayLabel(dayKey(from))}'),
                            ),
                            OutlinedButton.icon(
                              onPressed: loading ? null : () => pickDate(false),
                              icon: const Icon(Icons.date_range_outlined,
                                  size: 18),
                              label: Text('To ${dayLabel(dayKey(to))}'),
                            ),
                            if (report != null && report!.staff.isNotEmpty)
                              ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 260),
                                child: DropdownButtonFormField<String?>(
                                  initialValue: collectorUid,
                                  isExpanded: true,
                                  isDense: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Collector',
                                    filled: true,
                                    fillColor: Colors.white,
                                  ),
                                  items: [
                                    const DropdownMenuItem<String?>(
                                      value: null,
                                      child: Text('All staff'),
                                    ),
                                    for (final s in report!.staff)
                                      DropdownMenuItem<String?>(
                                        value: s.uid,
                                        child: Text(
                                          s.active
                                              ? s.name
                                              : '${s.name} (inactive)',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                  ],
                                  onChanged: loading
                                      ? null
                                      : (v) {
                                          setState(() => collectorUid = v);
                                          load();
                                        },
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
              const SizedBox(height: 16),
              if (loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (error != null)
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: load,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              else if (report != null) ...[
                _PeriodSummaryCard(totals: report!.totals),
                const SizedBox(height: 20),
                const Text(
                  'By collector (cash handover)',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AnrColors.navy),
                ),
                const SizedBox(height: 8),
                if (report!.collectors.isEmpty)
                  const Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      title: Text('No payments or refunds recorded in this period.'),
                    ),
                  )
                else
                  for (final c in report!.collectors)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _CollectorCard(collector: c),
                    ),
                const SizedBox(height: 20),
                Text(
                  'Receipts (${report!.totalEntries}'
                  '${report!.truncated ? ', showing newest 100' : ''})',
                  style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AnrColors.navy),
                ),
                const SizedBox(height: 8),
                if (report!.entries.isEmpty)
                  const Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(title: Text('No receipts to show.')),
                  )
                else
                  Card(
                    margin: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (final (i, entry) in report!.entries.indexed) ...[
                          if (i > 0) const Divider(height: 1),
                          ListTile(
                            leading: CircleAvatar(
                              backgroundColor: entry.isRefund
                                  ? const Color(0xFFFEE2E2)
                                  : const Color(0xFFDCFCE7),
                              child: Icon(
                                entry.isRefund ? Icons.undo : Icons.payments_outlined,
                                color: entry.isRefund
                                    ? const Color(0xFFB91C1C)
                                    : const Color(0xFF15803D),
                              ),
                            ),
                            title: Text(
                              '${entry.isRefund ? 'Refund' : 'Payment'} · '
                              '${formatMoney(entry.amountMinor)} · '
                              '${methodLabel(entry.method)}',
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                              '${entry.recordedAt == null ? 'Time pending' : formatSriLankaDateTime(entry.recordedAt!)}'
                              ' · ${entry.collectorName}'
                              '${entry.shortRef.isEmpty ? '' : ' · Ref ${entry.shortRef}'}'
                              '${entry.reference == null ? '' : ' · ${entry.reference}'}',
                            ),
                            trailing: entry.tripId.isNotEmpty &&
                                    entry.bookingId.isNotEmpty
                                ? const Icon(Icons.chevron_right)
                                : null,
                            onTap: entry.tripId.isNotEmpty &&
                                    entry.bookingId.isNotEmpty
                                ? () => Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => PaymentScreen(
                                          tripId: entry.tripId,
                                          bookingId: entry.bookingId,
                                        ),
                                      ),
                                    )
                                : null,
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      ),
      ),
    );
  }
}

class _PeriodSummaryCard extends StatelessWidget {
  const _PeriodSummaryCard({required this.totals});

  final CollectorSummary totals;

  Widget _metric(double width, String label, String value, String sub,
      {bool accent = false}) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accent ? AnrColors.tileSky : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: accent ? const Color(0x551565C0) : AnrColors.line,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  color: AnrColors.muted,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value,
                style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AnrColors.navy)),
          ),
          const SizedBox(height: 2),
          Text(sub,
              style: const TextStyle(color: AnrColors.muted, fontSize: 12)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final cols = box.maxWidth >= 820
          ? 4
          : box.maxWidth >= 340
              ? 2
              : 1;
      final w = ((box.maxWidth - 12 * (cols - 1)) / cols).floorToDouble();
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          _metric(
            w,
            'Received',
            formatMoney(totals.received),
            'Cash ${formatMoney(totals.receivedCash)} · '
                'Bank ${formatMoney(totals.receivedBank)} (${totals.payments})',
          ),
          _metric(
            w,
            'Refunds returned',
            formatMoney(totals.returned),
            'Cash ${formatMoney(totals.returnedCash)} · '
                'Bank ${formatMoney(totals.returnedBank)} (${totals.refunds})',
          ),
          _metric(
            w,
            'Net cash in hand',
            formatMoney(totals.netCash),
            'Cash received − cash returned',
            accent: true,
          ),
          _metric(
            w,
            'Net collected',
            formatMoney(totals.net),
            'All methods (cash + bank)',
          ),
        ],
      );
    });
  }
}

class _CollectorCard extends StatelessWidget {
  const _CollectorCard({required this.collector});

  final CollectorSummary collector;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    collector.name,
                    style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AnrColors.navy),
                  ),
                ),
                StatusPill(
                  'Cash handover: ${formatMoney(collector.netCash)}',
                  good: collector.netCash >= 0,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Received: ${formatMoney(collector.received)} '
              '(Cash ${formatMoney(collector.receivedCash)}, '
              'Bank ${formatMoney(collector.receivedBank)} · '
              '${collector.payments} ${collector.payments == 1 ? 'payment' : 'payments'})',
            ),
            const SizedBox(height: 4),
            Text(
              'Refunds returned: ${formatMoney(collector.returned)} '
              '(Cash ${formatMoney(collector.returnedCash)}, '
              'Bank ${formatMoney(collector.returnedBank)} · '
              '${collector.refunds} ${collector.refunds == 1 ? 'refund' : 'refunds'})',
              style: const TextStyle(color: AnrColors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

