import 'package:flutter/material.dart';
import '../common/anr_theme.dart';
import '../common/format.dart';
import '../staff/staff_access.dart';

/// What the staff homepage shows. It only displays data: the caller fills
/// it from existing reads (trips, seat counts, the daily cash report,
/// refund-pending bookings, the message queue) or, in the preview, from
/// labelled sample data.
class HomeSnapshot {
  const HomeSnapshot({
    required this.now,
    required this.today,
    required this.departures,
    required this.attention,
    this.unavailable = const [],
  });

  final DateTime now;
  final TodaySummary today;

  /// Upcoming departures, soonest first.
  final List<HomeDeparture> departures;
  final List<AttentionItem> attention;

  /// Parts that could not be loaded this time ("today's money", …).
  final List<String> unavailable;
}

/// Today (Sri Lankan date): active bookings for today's departures, and
/// money received/returned today. Money is shown only to staff who may
/// view reports (null when not allowed or not loaded).
class TodaySummary {
  const TodaySummary({required this.bookings, required this.seats,
      this.money, this.messages});

  final int bookings;
  final int seats;
  final TodayMoney? money;

  /// Owner only (null for others or when not loaded).
  final TextMessageUsage? messages;
}

/// The owner's text message use: the server mode, messages today against
/// the daily limit, and this month's messages and SMS parts.
class TextMessageUsage {
  const TextMessageUsage({required this.mode, required this.sentToday,
      required this.dailyLimit, required this.monthMessages,
      required this.monthParts});

  final String mode;
  final int sentToday;
  final int dailyLimit;
  final int monthMessages;
  final int monthParts;

  /// Real sending with a daily limit (live or test).
  bool get counted => mode == 'production' || mode == 'test';
}

/// Today's totals from the daily cash report (money received/returned
/// today, plus crew & trip expenses recorded today).
class TodayMoney {
  const TodayMoney({
    required this.receivedMinor,
    required this.cashMinor,
    required this.bankMinor,
    required this.returnedMinor,
    required this.refunds,
    this.expensesMinor = 0,
    this.crewExpensesMinor = 0,
    this.otherExpensesMinor = 0,
    this.netProfitMinor,
  });

  final int receivedMinor;
  final int cashMinor;
  final int bankMinor;
  final int returnedMinor;
  final int refunds;
  final int expensesMinor;
  final int crewExpensesMinor;
  final int otherExpensesMinor;
  final int? netProfitMinor;

  int get netCollectedMinor => receivedMinor - returnedMinor;
  int get profitMinor => netProfitMinor ?? (netCollectedMinor - expensesMinor);
}

class HomeDeparture {
  const HomeDeparture({
    required this.tripId,
    required this.route,
    required this.departure,
    required this.bus,
    required this.isAc,
    required this.fareMinor,
    required this.available,
    required this.total,
    this.hold,
    this.crewSpendMinor = 0,
    this.totalExpenseMinor = 0,
    this.driverStatus,
    this.conductorStatus,
  });

  final String tripId;
  final String route;
  final DateTime departure;
  final String bus;
  final bool isAc;
  final int fareMinor;
  final int available;
  final int total;

  /// Maintenance hold: new bookings are paused for this trip.
  final String? hold;

  /// Per-trip crew spend & total recorded expenses (minor units).
  final int crewSpendMinor;
  final int totalExpenseMinor;

  /// Driver & conductor attendance status ('present', 'absent', 'substitute').
  final String? driverStatus;
  final String? conductorStatus;

  int get projectedRevenueMinor => (total - available) * fareMinor;
  int get projectedProfitMinor => projectedRevenueMinor - totalExpenseMinor;
}

enum AttentionKind { unpaidTonight, refundsPending, messagesToCheck,
  busUnavailable, draftsWaiting }

/// Something staff should act on. Each kind is shown only to the people
/// who can act on it.
class AttentionItem {
  const AttentionItem(this.kind, {required this.count, required this.detail,
      this.amountMinor, this.tripId, this.busId, this.busRegistration});

  final AttentionKind kind;
  final int count;
  final String detail;
  final int? amountMinor;

  /// Where the action opens: a trip's seat map (balances) or a bus's
  /// maintenance page.
  final String? tripId;
  final String? busId;
  final String? busRegistration;

  bool visibleTo(StaffAccess access) => switch (kind) {
        AttentionKind.unpaidTonight => access.can(StaffAccess.recordPayments),
        AttentionKind.refundsPending => access.can(StaffAccess.recordRefunds),
        // The text message queue is the owner's.
        AttentionKind.messagesToCheck => access.isOwner,
        AttentionKind.busUnavailable ||
        AttentionKind.draftsWaiting => access.can(StaffAccess.manageFleet),
      };

  String get title => switch (kind) {
        AttentionKind.unpaidTonight =>
          '$count ${count == 1 ? 'balance' : 'balances'} to collect '
              'before today\'s departures',
        AttentionKind.refundsPending =>
          '$count ${count == 1 ? 'refund' : 'refunds'} to return',
        AttentionKind.messagesToCheck =>
          '$count text ${count == 1 ? 'message' : 'messages'} to check',
        AttentionKind.busUnavailable =>
          '$count ${count == 1 ? 'bus has' : 'buses have'} a maintenance '
              'hold',
        AttentionKind.draftsWaiting =>
          '$count trip ${count == 1 ? 'draft' : 'drafts'} waiting to open',
      };

  String get action => switch (kind) {
        AttentionKind.unpaidTonight => 'Take payments',
        AttentionKind.refundsPending => 'Record refunds',
        AttentionKind.messagesToCheck => 'Open text messages',
        AttentionKind.busUnavailable => 'Open maintenance',
        AttentionKind.draftsWaiting => 'Review drafts',
      };

  IconData get icon => switch (kind) {
        AttentionKind.unpaidTonight => Icons.payments_outlined,
        AttentionKind.refundsPending => Icons.currency_exchange,
        AttentionKind.messagesToCheck => Icons.sms_failed_outlined,
        AttentionKind.busUnavailable => Icons.build_circle_outlined,
        AttentionKind.draftsWaiting => Icons.edit_calendar_outlined,
      };

  /// Urgent items (money owed tonight, unknown message results) first.
  bool get urgent => kind == AttentionKind.unpaidTonight ||
      kind == AttentionKind.messagesToCheck;
}

/// The staff homepage: greeting, Book seats / Find booking, today's
/// summary, next departures and the items this person can act on. One
/// column on phones; two columns on wide screens.
class HomeDashboard extends StatelessWidget {
  const HomeDashboard({
    super.key,
    required this.snapshot,
    required this.onBookSeats,
    required this.onFindBooking,
    required this.onOpenTrip,
    required this.onAllTrips,
    required this.onAttention,
    this.onOpenTripFinance,
    this.onOpenTool,
    this.onRefresh,
  });

  final HomeSnapshot snapshot;
  final VoidCallback onBookSeats;
  final VoidCallback onFindBooking;
  final ValueChanged<HomeDeparture> onOpenTrip;
  final ValueChanged<HomeDeparture>? onOpenTripFinance;
  final ValueChanged<String>? onOpenTool;
  final VoidCallback onAllTrips;
  final ValueChanged<AttentionItem> onAttention;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final access = StaffAccess.of(context);
    final items = snapshot.attention.where((a) => a.visibleTo(access))
        .toList()..sort((a, b) => (b.urgent ? 1 : 0) - (a.urgent ? 1 : 0));
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 1000;
      final hero = _HeroCard(
        departures: snapshot.departures,
        canBook: access.can(StaffAccess.createBookings),
        canFind: access.can(StaffAccess.viewBookings),
        onBookSeats: onBookSeats,
        onFindBooking: onFindBooking,
      );
      final today = _TodaySection(summary: snapshot.today,
          money: access.can(StaffAccess.viewReports));
      final quickTools = onOpenTool == null
          ? null
          : _QuickToolsStrip(access: access, onOpenTool: onOpenTool!);
      final attention = _AttentionSection(items: items, onTap: onAttention);
      final departures = _DeparturesSection(
        departures: snapshot.departures.take(4).toList(),
        now: snapshot.now,
        canBook: access.can(StaffAccess.createBookings),
        canManage: access.can(StaffAccess.manageFleet),
        canViewProfit: access.can(StaffAccess.viewReports),
        onOpenTrip: onOpenTrip,
        onOpenTripFinance: onOpenTripFinance,
        onAllTrips: onAllTrips,
      );
      return ListView(
        padding: EdgeInsets.fromLTRB(
            wide ? 28 : 16, wide ? 14 : 12, wide ? 28 : 16, 32),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1400),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Greeting(
                    name: access.name,
                    owner: access.isOwner,
                    now: snapshot.now,
                    onRefresh: onRefresh,
                  ),
                  if (snapshot.unavailable.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: CorbelGlassPane(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        color: AnrColors.downSoft,
                        child: Text(
                          'Could not load ${snapshot.unavailable.join(', ')}. '
                          'Press Refresh to try again.',
                          style: const TextStyle(
                            color: AnrColors.down,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  SizedBox(height: wide ? 18 : 12),
                  if (wide) ...[
                    today,
                    const SizedBox(height: 20),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 5,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              hero,
                              const SizedBox(height: 18),
                              attention,
                            ],
                          ),
                        ),
                        const SizedBox(width: 20),
                        Expanded(flex: 7, child: departures),
                      ],
                    ),
                  ] else ...[
                    hero,
                    if (quickTools != null) ...[
                      const SizedBox(height: 12),
                      quickTools,
                    ],
                    const SizedBox(height: 14),
                    today,
                    const SizedBox(height: 16),
                    if (items.any((a) => a.urgent)) ...[
                      attention,
                      const SizedBox(height: 16),
                      departures,
                    ] else ...[
                      departures,
                      const SizedBox(height: 16),
                      attention,
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    });
  }
}

bool _sameDay(DateTime a, DateTime b) {
  final x = toSriLanka(a);
  final y = toSriLanka(b);
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

String _dayWord(DateTime at, DateTime now) => _sameDay(at, now) ? 'Today'
    : _sameDay(at, now.add(const Duration(days: 1))) ? 'Tomorrow'
    : sriLankaDay(at);

class _Greeting extends StatelessWidget {
  const _Greeting({required this.name, required this.owner,
      required this.now, this.onRefresh});
  final String name;
  final bool owner;
  final DateTime now;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final hour = toSriLanka(now).hour;
    final hello = hour < 12
        ? 'Good morning'
        : hour < 17
            ? 'Good afternoon'
            : 'Good evening';
    return Semantics(
      container: true,
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  '$hello${name.isEmpty ? '' : ', $name'}',
                  style: TextStyle(
                    fontSize:
                        MediaQuery.sizeOf(context).width < 600 ? 24 : 30,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.7,
                    color: AnrColors.ink,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              const Text(
                'Live operations overview · Sri Lankan time',
                style: TextStyle(
                  color: AnrColors.muted,
                  fontWeight: FontWeight.w500,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: AnrColors.tileSky,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0x331565C0)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                        color: AnrColors.blue,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        '${sriLankaDay(now)} · ${sriLankaClock(now)}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AnrColors.navy,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              StatusPill(owner ? 'Owner' : 'Staff', good: true),
              if (onRefresh != null)
                Tooltip(
                  message: 'Refresh',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: onRefresh,
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: AnrColors.glassStrong,
                        shape: BoxShape.circle,
                        border: Border.all(color: AnrColors.glassRim),
                      ),
                      child: const Icon(
                        Icons.refresh_rounded,
                        size: 18,
                        color: AnrColors.ink,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Royal ANR Cobalt card with primary dispatch actions & overall open seat pulse
/// (never duplicates the individual Next Departures rows beside it).
class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.departures,
    required this.canBook,
    required this.canFind,
    required this.onBookSeats,
    required this.onFindBooking,
  });
  final List<HomeDeparture> departures;
  final bool canBook;
  final bool canFind;
  final VoidCallback onBookSeats;
  final VoidCallback onFindBooking;

  Widget _heroButton(Widget button) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: button,
      );

  @override
  Widget build(BuildContext context) {
    final openCount = departures.length;
    final totalSeats = departures.fold<int>(0, (s, d) => s + d.total);
    final totalFree = departures.fold<int>(0, (s, d) => s + d.available);
    final totalBooked = (totalSeats - totalFree).clamp(0, totalSeats);
    final occupancy =
        totalSeats > 0 ? (totalBooked / totalSeats).clamp(0.0, 1.0) : 0.0;

    return Semantics(
      container: true,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: const LinearGradient(
            colors: [
              AnrColors.navy,
              AnrColors.ocean,
              Color(0xFF1A5CB8),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          border: Border.all(color: const Color(0x5538BDF8), width: 1.2),
          boxShadow: const [
            BoxShadow(
              color: Color(0x450A2240),
              blurRadius: 30,
              spreadRadius: -8,
              offset: Offset(0, 16),
            ),
          ],
        ),
        child: Stack(
          children: [
            const Positioned(
              right: -24,
              top: -32,
              child: ExcludeSemantics(
                child: Icon(
                  Icons.directions_bus_filled,
                  size: 144,
                  color: Color(0x1638BDF8),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'BOOKINGS DESK',
                          style: TextStyle(
                            color: Color(0xFF7DD3FC),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.5,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x2838BDF8),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: const Color(0x5538BDF8)),
                        ),
                        child: Text(
                          openCount == 0
                              ? 'Standby'
                              : '$openCount open ${openCount == 1 ? 'trip' : 'trips'}',
                          style: const TextStyle(
                            color: Color(0xFFE0F2FE),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Book a seat or find a passenger in seconds.',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 21,
                      height: 1.24,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0x1EFFFFFF),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0x337DD3FC)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                openCount == 0
                                    ? 'No open departures scheduled yet'
                                    : '$totalFree of $totalSeats seats open across $openCount ${openCount == 1 ? 'trip' : 'trips'}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (totalSeats > 0) ...[
                              const SizedBox(width: 10),
                              Text(
                                '${(occupancy * 100).round()}% booked',
                                style: const TextStyle(
                                  color: Color(0xFF7DD3FC),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 9),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: occupancy,
                            minHeight: 7,
                            backgroundColor: const Color(0x28FFFFFF),
                            color: const Color(0xFF38BDF8),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      if (canBook)
                        _heroButton(
                          FilledButton.icon(
                            onPressed: onBookSeats,
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFFBAE6FD),
                              foregroundColor: AnrColors.navy,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                            ),
                            icon: const Icon(Icons.event_seat, size: 18),
                            label: const Text('Book seats'),
                          ),
                        ),
                      if (canFind)
                        _heroButton(
                          OutlinedButton.icon(
                            onPressed: onFindBooking,
                            style: OutlinedButton.styleFrom(
                              backgroundColor: const Color(0x1EFFFFFF),
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Color(0x557DD3FC)),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                            ),
                            icon: const Icon(Icons.search, size: 18),
                            label: const Text('Find booking'),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.action, this.onAction});
  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: AnrColors.navy,
                ),
              ),
            ),
          ),
          if (action != null)
            TextButton(onPressed: onAction, child: Text(action!)),
        ]),
      );
}

class _TodaySection extends StatelessWidget {
  const _TodaySection({required this.summary, required this.money});
  final TodaySummary summary;

  /// May this person see money totals (view reports)?
  final bool money;

  @override
  Widget build(BuildContext context) {
    final s = summary;
    final m = money ? s.money : null;
    final tiles = [
      _StatTile(
        icon: Icons.confirmation_number_outlined,
        label: 'Bookings',
        value: '${s.bookings}',
        detail: '${s.seats} seats on today\'s departures',
        tileColor: AnrColors.tileSky,
        visual: _StatVisual.bars,
      ),
      if (m != null) ...[
        _StatTile(
          icon: Icons.account_balance_wallet_outlined,
          label: 'Received',
          value: formatMoney(m.receivedMinor),
          detail: 'Cash ${formatMoney(m.cashMinor)} · '
              'Bank ${formatMoney(m.bankMinor)}',
          tileColor: AnrColors.tileMint,
          visual: _StatVisual.spark,
        ),
        _StatTile(
          icon: Icons.undo,
          label: 'Returned',
          value: formatMoney(m.returnedMinor),
          detail: '${m.refunds} ${m.refunds == 1 ? 'refund' : 'refunds'}',
          tileColor: AnrColors.tileMist,
          visual: _StatVisual.ring,
        ),
        _StatTile(
          icon: Icons.trending_up,
          label: 'Net collected',
          value: formatMoney(m.netCollectedMinor),
          detail: 'Received − returned',
          tileColor: AnrColors.tileIce,
          visual: _StatVisual.equaliser,
        ),
        _StatTile(
          icon: Icons.receipt_long_outlined,
          label: 'Trip expenses',
          value: formatMoney(m.expensesMinor),
          detail: 'Crew ${formatMoney(m.crewExpensesMinor)} · '
              'Other ${formatMoney(m.otherExpensesMinor)}',
          tileColor: const Color(0xFFE7F0FD),
          visual: _StatVisual.bars,
        ),
        _StatTile(
          icon: Icons.savings_outlined,
          label: "Today's net profit",
          value: formatMoney(m.profitMinor),
          detail: 'Net collected − expenses',
          tileColor: m.profitMinor >= 0
              ? AnrColors.upSoft
              : AnrColors.downSoft,
          visual: _StatVisual.spark,
        ),
      ],
      if (s.messages case final u?)
        u.counted
            ? _StatTile(
                icon: Icons.sms_outlined,
                label: 'Text messages',
                value: '${u.sentToday} of ${u.dailyLimit}',
                detail: '${u.mode == 'test' ? 'Test sends today. ' : ''}'
                    'This month: ${u.monthMessages} messages, '
                    '${u.monthParts} SMS parts',
                tileColor: const Color(0xFFD5E9FF),
                visual: _StatVisual.bars,
              )
            : const _StatTile(
                icon: Icons.sms_outlined,
                label: 'Text messages',
                value: 'Simulated',
                detail: 'Nothing is sent to passengers',
                tileColor: Color(0xFFD5E9FF),
                visual: _StatVisual.bars,
              ),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (context, box) {
        // On phones (< 660px), render KPIs as a compact horizontal swipe strip
        // so Book seats & Next departures stay visible above the fold.
        if (box.maxWidth < 660 && tiles.length > 1) {
          final cardW = (box.maxWidth * 0.78).clamp(205.0, 265.0);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 8, left: 2),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        "Today's numbers",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AnrColors.navy,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Swipe (${tiles.length}) →',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AnrColors.faint,
                      ),
                    ),
                  ],
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < tiles.length; i++) ...[
                      if (i > 0) const SizedBox(width: 12),
                      SizedBox(
                        width: cardW,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 138),
                          child: tiles[i],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        }
        final cols = box.maxWidth >= 1120
            ? 4
            : box.maxWidth >= 660
                ? 3
                : 1;
        final rows = <List<Widget>>[];
        for (var i = 0; i < tiles.length; i += cols) {
          rows.add(tiles.sublist(i, (i + cols).clamp(0, tiles.length)));
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var r = 0; r < rows.length; r++) ...[
              if (r > 0) const SizedBox(height: 14),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var c = 0; c < rows[r].length; c++) ...[
                      if (c > 0) const SizedBox(width: 14),
                      Expanded(child: rows[r][c]),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      }),
      if (!money)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Semantics(
            container: true,
            child: const Text(
              'Money totals are shown to staff who can view reports.',
              style: TextStyle(color: AnrColors.muted, fontSize: 13),
            ),
          ),
        ),
    ]);
  }
}

enum _StatVisual { bars, spark, ring, equaliser }

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.detail,
    required this.tileColor,
    required this.visual,
  });

  final IconData icon;
  final String label;
  final String value;
  final String detail;
  final Color tileColor;
  final _StatVisual visual;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: CorbelTile(
          color: tileColor,
          padding: const EdgeInsets.fromLTRB(16, 15, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0x66FFFFFF),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, size: 15, color: AnrColors.ocean),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      style: const TextStyle(
                        color: AnrColors.ocean,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 11),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            value,
                            style: const TextStyle(
                              fontSize: 23,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.5,
                              color: AnrColors.navy,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          detail,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AnrColors.muted,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 46,
                    height: 30,
                    child: CustomPaint(painter: _MiniChartPainter(visual)),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
}

class _MiniChartPainter extends CustomPainter {
  const _MiniChartPainter(this.kind);
  final _StatVisual kind;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = AnrColors.blue.withValues(alpha: 0.78)
      ..strokeCap = StrokeCap.round;
    switch (kind) {
      case _StatVisual.bars:
        final heights = [0.45, 0.7, 1.0];
        for (var i = 0; i < 3; i++) {
          final x = 4.0 + i * 14;
          final h = size.height * heights[i];
          final r = RRect.fromRectAndRadius(
            Rect.fromLTWH(x, size.height - h, 9, h),
            const Radius.circular(3),
          );
          p.color = i == 2
              ? AnrColors.ocean
              : AnrColors.blue.withValues(alpha: 0.34);
          canvas.drawRRect(r, p);
        }
      case _StatVisual.spark:
        p
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..color = AnrColors.blue;
        final path = Path()
          ..moveTo(2, size.height * 0.8)
          ..quadraticBezierTo(size.width * 0.35, size.height * 0.25,
              size.width * 0.65, size.height * 0.5)
          ..quadraticBezierTo(size.width * 0.85, size.height * 0.65,
              size.width - 4, size.height * 0.18);
        canvas.drawPath(path, p);
        canvas.drawCircle(
          Offset(size.width - 4, size.height * 0.18),
          2.8,
          Paint()..color = AnrColors.ocean,
        );
      case _StatVisual.ring:
        final center = Offset(size.width / 2, size.height / 2);
        const r = 11.0;
        p
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..color = AnrColors.blue.withValues(alpha: 0.18);
        canvas.drawCircle(center, r, p);
        p.color = AnrColors.blue;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: r),
          -1.57,
          3.8,
          false,
          p,
        );
      case _StatVisual.equaliser:
        final hs = [0.4, 0.65, 0.5, 0.8, 0.6, 0.95];
        for (var i = 0; i < hs.length; i++) {
          final x = 4.0 + i * 7;
          final h = size.height * hs[i];
          p.color = i == hs.length - 1
              ? AnrColors.ocean
              : AnrColors.blue.withValues(alpha: 0.36);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x, size.height - h, 4, h),
              const Radius.circular(2),
            ),
            p,
          );
        }
    }
  }

  @override
  bool shouldRepaint(covariant _MiniChartPainter old) => old.kind != kind;
}

class _AttentionSection extends StatelessWidget {
  const _AttentionSection({required this.items, required this.onTap});
  final List<AttentionItem> items;
  final ValueChanged<AttentionItem> onTap;

  @override
  Widget build(BuildContext context) => CorbelGlassPane(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SectionTitle('Needs attention'),
            if (items.isEmpty)
              const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.check_circle_outline, color: AnrColors.up),
                title: Text('Nothing needs your attention right now.'),
              )
            else
              Column(
                children: [
                  for (final (i, item) in items.indexed) ...[
                    if (i > 0) const Divider(height: 1, indent: 52),
                    _AttentionRow(item: item, onTap: () => onTap(item)),
                  ],
                ],
              ),
          ],
        ),
      );
}

class _AttentionRow extends StatelessWidget {
  const _AttentionRow({required this.item, required this.onTap});
  final AttentionItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // Urgent items: amber tile and an "Urgent" word (not colour alone).
    final tint = item.urgent ? const Color(0xFFFFF1D6)
        : const Color(0xFFEFF4FA);
    final ink = item.urgent ? const Color(0xFF8A4B00) : AnrColors.blue;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Row(children: [
          Container(
            width: 40, height: 40, alignment: Alignment.center,
            decoration: BoxDecoration(color: tint,
                borderRadius: BorderRadius.circular(12)),
            child: Icon(item.icon, color: ink, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            if (item.urgent)
              Text('URGENT', style: TextStyle(color: ink, fontSize: 11,
                  fontWeight: FontWeight.w800, letterSpacing: 1)),
            Text(item.title, style: const TextStyle(
                fontWeight: FontWeight.w700, color: AnrColors.ink)),
            Text(item.amountMinor == null ? item.detail
                : '${formatMoney(item.amountMinor!)} · ${item.detail}',
                style: const TextStyle(color: AnrColors.muted, fontSize: 13)),
          ])),
          Semantics(
            button: true,
            label: item.action,
            child: const ExcludeSemantics(child: Padding(
              padding: EdgeInsets.all(8),
              child: Icon(Icons.chevron_right, color: AnrColors.muted),
            )),
          ),
        ]),
      ),
    );
  }
}

class _DeparturesSection extends StatelessWidget {
  const _DeparturesSection({required this.departures, required this.now,
      required this.canBook, required this.canManage,
      required this.canViewProfit, required this.onOpenTrip,
      this.onOpenTripFinance, required this.onAllTrips});
  final List<HomeDeparture> departures;
  final DateTime now;
  final bool canBook;
  final bool canManage;
  final bool canViewProfit;
  final ValueChanged<HomeDeparture> onOpenTrip;
  final ValueChanged<HomeDeparture>? onOpenTripFinance;
  final VoidCallback onAllTrips;

  @override
  Widget build(BuildContext context) => CorbelGlassPane(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SectionTitle(
              'Next departures',
              action: 'All trips',
              onAction: onAllTrips,
            ),
            if (departures.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  canManage
                      ? 'No upcoming trips are open for bookings. Create and open '
                          'one in Trips (buses and routes are under More).'
                      : 'No upcoming trips are open for bookings.',
                ),
              )
            else
              for (final d in departures)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _DepartureCard(
                    d: d,
                    now: now,
                    canBook: canBook,
                    canManage: canManage,
                    canViewProfit: canViewProfit,
                    onOpen: () => onOpenTrip(d),
                    onOpenFinance: onOpenTripFinance == null
                        ? null
                        : () => onOpenTripFinance!(d),
                  ),
                ),
          ],
        ),
      );
}

class _DepartureCard extends StatelessWidget {
  const _DepartureCard({required this.d, required this.now,
      required this.canBook, required this.canManage,
      required this.canViewProfit, required this.onOpen, this.onOpenFinance});
  final HomeDeparture d;
  final DateTime now;
  final bool canBook;
  final bool canManage;
  final bool canViewProfit;
  final VoidCallback onOpen;
  final VoidCallback? onOpenFinance;

  @override
  Widget build(BuildContext context) {
    final booked = d.total == 0 ? 0.0 : (d.total - d.available) / d.total;
    final error = Theme.of(context).colorScheme.error;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: LayoutBuilder(builder: (context, cardBox) {
          final stackAction = cardBox.maxWidth < 340;
          final actionBtn = canBook && d.hold == null
              ? FilledButton(
                  onPressed: onOpen,
                  style: FilledButton.styleFrom(
                      backgroundColor: AnrColors.blue,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(68, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 16)),
                  child: const Text('Book'),
                )
              : OutlinedButton(
                  onPressed: onOpen,
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size(64, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 14)),
                  child: const Text('View'),
                );

          final infoCol = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(d.route,
                  style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AnrColors.ink)),
              Text(
                  '${d.bus} · ${d.isAc ? 'AC' : 'Non-AC'} · '
                  '${formatMoney(d.fareMinor)}',
                  style:
                      const TextStyle(color: AnrColors.muted, fontSize: 13)),
              const SizedBox(height: 4),
              Text('${d.available} of ${d.total} seats free',
                  style: const TextStyle(
                      fontSize: 12.5, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              ExcludeSemantics(
                  child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                    value: booked,
                    minHeight: 6,
                    color: AnrColors.blue,
                    backgroundColor: const Color(0xFFE1E8F1)),
              )),
            ],
          );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 68,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(sriLankaClock(d.departure),
                              style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  color: AnrColors.navy)),
                        ),
                        Text(_dayWord(d.departure, now),
                            style: const TextStyle(
                                color: AnrColors.muted,
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5)),
                      ],
                    ),
                  ),
                  Container(
                      width: 1, height: 44, color: const Color(0xFFDDE4EE)),
                  const SizedBox(width: 12),
                  Expanded(child: infoCol),
                  if (!stackAction) ...[
                    const SizedBox(width: 8),
                    actionBtn,
                  ],
                ],
              ),
              if (stackAction) ...[
                const SizedBox(height: 10),
                SizedBox(width: double.infinity, child: actionBtn),
              ],
              if (canViewProfit || canManage) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (canViewProfit)
                      _MiniChip(
                        icon: Icons.trending_up_rounded,
                        label:
                            'Est. profit ${formatMoney(d.projectedProfitMinor)}',
                        bg: d.projectedProfitMinor >= 0
                            ? AnrColors.upSoft
                            : AnrColors.downSoft,
                        fg: d.projectedProfitMinor >= 0
                            ? AnrColors.up
                            : AnrColors.down,
                      ),
                    if (canViewProfit && d.totalExpenseMinor > 0)
                      _MiniChip(
                        icon: Icons.receipt_long_outlined,
                        label: 'Exp ${formatMoney(d.totalExpenseMinor)}',
                        bg: AnrColors.tileIce,
                        fg: AnrColors.ocean,
                      ),
                    if (d.driverStatus != null || d.conductorStatus != null)
                      _MiniChip(
                        icon: Icons.how_to_reg_outlined,
                        label:
                            'Crew: D ${_shortAtt(d.driverStatus)} · C ${_shortAtt(d.conductorStatus)}',
                        bg: AnrColors.tileSky,
                        fg: AnrColors.navy,
                      ),
                    if (onOpenFinance != null)
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: onOpenFinance,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: AnrColors.outline),
                          ),
                          child: const Text(
                            'Crew & profit →',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AnrColors.ocean,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (d.hold != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(children: [
                    Icon(Icons.warning_amber_rounded, size: 18, color: error),
                    const SizedBox(width: 6),
                    Expanded(
                        child: Text('Bookings paused: ${d.hold}',
                            style: TextStyle(
                                color: error,
                                fontSize: 13,
                                fontWeight: FontWeight.w700))),
                  ]),
                ),
            ],
          );
        }),
      ),
    );
  }
}

String _shortAtt(String? status) => switch (status) {
      'present' => '✓',
      'substitute' => 'Sub',
      'absent' => '✗',
      _ => '—',
    };

class _QuickToolsStrip extends StatelessWidget {
  const _QuickToolsStrip({required this.access, required this.onOpenTool});

  final StaffAccess access;
  final ValueChanged<String> onOpenTool;

  @override
  Widget build(BuildContext context) {
    final shortcuts = <({String key, String label, IconData icon})>[
      if (access.can(StaffAccess.viewReports))
        (key: 'Reports', label: 'Reports & Profit', icon: Icons.bar_chart_rounded),
      if (access.canSeeTrips)
        (key: 'Drivers & Conductors', label: 'Crew', icon: Icons.badge_outlined),
      if (access.canSeeTrips)
        (key: 'Buses & Seats', label: 'Buses', icon: Icons.directions_bus_outlined),
      if (access.can(StaffAccess.viewReports))
        (key: 'Collections', label: 'Cash Handover', icon: Icons.account_balance_wallet_outlined),
      if (access.isOwner)
        (key: 'Text Messages', label: 'SMS', icon: Icons.sms_outlined),
      if (access.can(StaffAccess.manageFleet))
        (key: 'Routes & Stops', label: 'Routes', icon: Icons.route_outlined),
      if (access.can(StaffAccess.manageFleet))
        (key: 'Schedules', label: 'Schedules', icon: Icons.calendar_month_outlined),
      if (access.isOwner)
        (key: 'Staff & Permissions', label: 'Staff', icon: Icons.admin_panel_settings_outlined),
      if (access.isOwner)
        (key: 'Settings', label: 'Settings', icon: Icons.settings_outlined),
    ];
    if (shortcuts.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        children: [
          for (var i = 0; i < shortcuts.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Material(
              color: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: Color(0x2E1565C0)),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => onOpenTool(shortcuts[i].key),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 9),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(shortcuts[i].icon,
                          size: 16, color: AnrColors.ocean),
                      const SizedBox(width: 6),
                      Text(
                        shortcuts[i].label,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AnrColors.navy,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniChip extends StatelessWidget {
  const _MiniChip({
    required this.icon,
    required this.label,
    required this.bg,
    required this.fg,
  });

  final IconData icon;
  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
