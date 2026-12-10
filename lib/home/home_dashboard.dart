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
/// today, whatever the departure date).
class TodayMoney {
  const TodayMoney({
    required this.receivedMinor,
    required this.cashMinor,
    required this.bankMinor,
    required this.returnedMinor,
    required this.refunds,
  });

  final int receivedMinor;
  final int cashMinor;
  final int bankMinor;
  final int returnedMinor;
  final int refunds;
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
    this.onRefresh,
  });

  final HomeSnapshot snapshot;
  final VoidCallback onBookSeats;
  final VoidCallback onFindBooking;
  final ValueChanged<HomeDeparture> onOpenTrip;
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
        next: snapshot.departures.isEmpty ? null : snapshot.departures.first,
        now: snapshot.now,
        canBook: access.can(StaffAccess.createBookings),
        canFind: access.can(StaffAccess.viewBookings),
        wide: wide,
        onBookSeats: onBookSeats,
        onFindBooking: onFindBooking,
      );
      final today = _TodaySection(summary: snapshot.today,
          money: access.can(StaffAccess.viewReports));
      final attention = _AttentionSection(items: items, onTap: onAttention);
      final departures = _DeparturesSection(
        departures: snapshot.departures.take(4).toList(),
        now: snapshot.now,
        canBook: access.can(StaffAccess.createBookings),
        canManage: access.can(StaffAccess.manageFleet),
        onOpenTrip: onOpenTrip,
        onAllTrips: onAllTrips,
      );
      return ListView(
        padding: EdgeInsets.fromLTRB(wide ? 28 : 16, wide ? 24 : 16,
            wide ? 28 : 16, 28),
        children: [
          Center(child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1240),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
              _Greeting(name: access.name, owner: access.isOwner,
                  now: snapshot.now, onRefresh: onRefresh),
              if (snapshot.unavailable.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Could not load ${snapshot.unavailable
                      .join(', ')}. Press Refresh to try again.',
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ),
              SizedBox(height: wide ? 20 : 14),
              if (wide)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(flex: 7, child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [hero, const SizedBox(height: 24),
                        departures])),
                  const SizedBox(width: 24),
                  Expanded(flex: 5, child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [today, const SizedBox(height: 24),
                        attention])),
                ])
              else ...[
                hero,
                const SizedBox(height: 22),
                today,
                const SizedBox(height: 22),
                attention,
                const SizedBox(height: 22),
                departures,
              ],
            ]),
          )),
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
    final hello = hour < 12 ? 'Good morning'
        : hour < 17 ? 'Good afternoon' : 'Good evening';
    // Its own group for screen readers (not merged with the cards below).
    return Semantics(container: true, child: Row(
        crossAxisAlignment: CrossAxisAlignment.end, children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
          children: [
        Semantics(header: true, child: Text(
            '$hello${name.isEmpty ? '' : ', $name'}',
            style: TextStyle(
                fontSize: MediaQuery.sizeOf(context).width < 600 ? 22 : 24,
                fontWeight: FontWeight.w800, color: AnrColors.navy))),
        const SizedBox(height: 2),
        Text('${sriLankaDay(now)} · ${sriLankaClock(now)} Sri Lankan time',
            style: const TextStyle(color: AnrColors.muted,
                fontWeight: FontWeight.w600)),
      ])),
      const SizedBox(width: 8),
      StatusPill(owner ? 'Owner' : 'Staff', good: true),
      if (onRefresh != null)
        IconButton(onPressed: onRefresh, tooltip: 'Refresh',
            icon: const Icon(Icons.refresh, color: AnrColors.navy)),
    ]));
  }
}

/// Navy-to-blue card with the two main actions and the next departure.
class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.next, required this.now,
      required this.canBook, required this.canFind,
      required this.onBookSeats, required this.onFindBooking,
      required this.wide});
  final HomeDeparture? next;
  final DateTime now;
  final bool canBook;
  final bool canFind;
  final VoidCallback onBookSeats;
  final VoidCallback onFindBooking;
  final bool wide;

  Widget _heroButton(Widget button) => wide ? button
      : Expanded(child: FittedBox(fit: BoxFit.scaleDown, child: button));

  @override
  Widget build(BuildContext context) {
    final n = next;
    // One group for screen readers; the two actions stay separate buttons.
    return Semantics(container: true, child: Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
            colors: [AnrColors.navy, Color(0xFF123E7A), AnrColors.blue],
            begin: Alignment.topLeft, end: Alignment.bottomRight),
        boxShadow: const [BoxShadow(color: Color(0x330B2545), blurRadius: 18,
            offset: Offset(0, 8))],
      ),
      child: Stack(children: [
        // A large faint bus behind the text (decoration only).
        const Positioned(right: -26, top: -34, child: ExcludeSemantics(
            child: Icon(Icons.directions_bus_filled, size: 130,
                color: Color(0x0FFFFFFF)))),
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            const Text('BOOKINGS DESK', style: TextStyle(color: AnrColors.cyan,
                fontSize: 12.5, fontWeight: FontWeight.w800,
                letterSpacing: 1.4)),
            const SizedBox(height: 6),
            const Text('Book a seat or find a passenger in seconds.',
                style: TextStyle(color: Colors.white, fontSize: 21,
                    height: 1.25, fontWeight: FontWeight.w800)),
            if (n != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0x1FFFFFFF),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0x33FFFFFF))),
                child: Row(children: [
                  Container(
                    width: 40, height: 40, alignment: Alignment.center,
                    decoration: BoxDecoration(color: AnrColors.cyan,
                        borderRadius: BorderRadius.circular(12)),
                    child: const Icon(Icons.departure_board,
                        color: AnrColors.navy),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('Next departure · ${_dayWord(n.departure, now)} '
                        '${sriLankaClock(n.departure)}',
                        style: const TextStyle(color: Color(0xFFD6E2F0),
                            fontSize: 12.5, fontWeight: FontWeight.w700)),
                    Text(n.route, style: const TextStyle(color: Colors.white,
                        fontSize: 16, fontWeight: FontWeight.w800)),
                  ])),
                  Text('${n.available} of ${n.total}\nseats free',
                      textAlign: TextAlign.right,
                      style: const TextStyle(color: Colors.white,
                          fontSize: 12.5, fontWeight: FontWeight.w700)),
                ]),
              ),
            ],
            const SizedBox(height: 16),
            // Side by side, equal width on phones; natural width on desktop.
            Row(children: [
              if (canBook)
                _heroButton(FilledButton.icon(
                  onPressed: onBookSeats,
                  style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14)),
                  icon: const Icon(Icons.event_seat),
                  label: const Text('Book seats'),
                )),
              if (canBook && canFind) const SizedBox(width: 10),
              if (canFind)
                _heroButton(OutlinedButton.icon(
                  onPressed: onFindBooking,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Color(0x99FFFFFF)),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  icon: const Icon(Icons.search),
                  label: const Text('Find booking'),
                )),
            ]),
          ]),
        ),
      ]),
    ));
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.note, this.action, this.onAction});
  final String title;
  final String? note;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        // Title and note take the free width (and may wrap on small
        // phones or large text); the action stays at the right edge.
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.end,
              children: [
            Flexible(child: Semantics(header: true, child: Text(title,
                style: const TextStyle(fontSize: 19,
                    fontWeight: FontWeight.w800, color: AnrColors.navy)))),
            if (note != null) ...[
              const SizedBox(width: 8),
              Flexible(child: Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(note!, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AnrColors.muted,
                        fontSize: 13)),
              )),
            ],
          ])),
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
      _StatTile(icon: Icons.confirmation_number_outlined, label: 'Bookings',
          value: '${s.bookings}',
          detail: '${s.seats} seats on today\'s departures'),
      if (m != null) ...[
        _StatTile(icon: Icons.account_balance_wallet_outlined,
            label: 'Received', value: formatMoney(m.receivedMinor),
            detail: 'Cash ${formatMoney(m.cashMinor)}\n'
                'Bank ${formatMoney(m.bankMinor)}'),
        _StatTile(icon: Icons.undo, label: 'Returned',
            value: formatMoney(m.returnedMinor),
            detail: '${m.refunds} ${m.refunds == 1 ? 'refund' : 'refunds'}'),
        _StatTile(icon: Icons.trending_up, label: 'Net collected',
            value: formatMoney(m.receivedMinor - m.returnedMinor),
            detail: 'Received − returned', strong: true),
      ],
      if (s.messages case final u?)
        u.counted
            ? _StatTile(icon: Icons.sms_outlined, label: 'Text messages',
                value: '${u.sentToday} of ${u.dailyLimit}',
                detail: '${u.mode == 'test' ? 'Test sends today. ' : ''}'
                    'This month: ${u.monthMessages} messages, '
                    '${u.monthParts} SMS parts')
            : const _StatTile(icon: Icons.sms_outlined,
                label: 'Text messages', value: 'Simulated',
                detail: 'Nothing is sent to passengers'),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const _SectionTitle('Today', note: 'Sri Lankan date'),
      LayoutBuilder(builder: (context, box) {
        // Two per row; a tile left alone on the last row uses the full row.
        final half = (box.maxWidth - 12) / 2;
        return Wrap(spacing: 12, runSpacing: 12, children: [
          for (final (i, t) in tiles.indexed) SizedBox(
              width: i == tiles.length - 1 && tiles.length.isOdd
                  ? box.maxWidth : half,
              child: t),
        ]);
      }),
      if (!money)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          // Its own item for screen readers.
          child: Semantics(container: true, child: const Text(
              'Money totals are shown to staff who can view reports.',
              style: TextStyle(color: AnrColors.muted, fontSize: 13))),
        ),
    ]);
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.icon, required this.label,
      required this.value, required this.detail, this.strong = false});
  final IconData icon;
  final String label;
  final String value;
  final String detail;
  final bool strong;

  @override
  Widget build(BuildContext context) => MergeSemantics(child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: strong ? AnrColors.cyanSoft : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: strong ? const Color(0xFF8FD3EE)
              : const Color(0xFFDDE4EE)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 32, height: 32, alignment: Alignment.center,
              decoration: BoxDecoration(
                  color: strong ? Colors.white : const Color(0xFFEFF4FA),
                  borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, size: 18, color: AnrColors.blue),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(label, style: const TextStyle(
                color: AnrColors.muted, fontWeight: FontWeight.w700))),
          ]),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: const TextStyle(fontSize: 22,
                fontWeight: FontWeight.w800, color: AnrColors.navy)),
          ),
          const SizedBox(height: 2),
          Text(detail, style: const TextStyle(color: AnrColors.muted,
              fontSize: 12.5)),
        ]),
      ));
}

class _AttentionSection extends StatelessWidget {
  const _AttentionSection({required this.items, required this.onTap});
  final List<AttentionItem> items;
  final ValueChanged<AttentionItem> onTap;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _SectionTitle('Needs attention'),
          Card(
            margin: EdgeInsets.zero,
            semanticContainer: false,
            child: items.isEmpty
                ? const ListTile(
                    leading: Icon(Icons.check_circle_outline,
                        color: Color(0xFF15803D)),
                    title: Text('Nothing needs your attention right now.'))
                : Column(children: [
                    for (final (i, item) in items.indexed) ...[
                      if (i > 0) const Divider(height: 1, indent: 64),
                      _AttentionRow(item: item, onTap: () => onTap(item)),
                    ],
                  ]),
          ),
        ],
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
      required this.onOpenTrip, required this.onAllTrips});
  final List<HomeDeparture> departures;
  final DateTime now;
  final bool canBook;
  final bool canManage;
  final ValueChanged<HomeDeparture> onOpenTrip;
  final VoidCallback onAllTrips;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SectionTitle('Next departures', action: 'All trips',
              onAction: onAllTrips),
          if (departures.isEmpty)
            Text(canManage
                ? 'No upcoming trips are open for bookings. Create and open '
                    'one in Trips (buses and routes are under More).'
                : 'No upcoming trips are open for bookings.')
          else
            for (final d in departures) Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _DepartureCard(d: d, now: now, canBook: canBook,
                  onOpen: () => onOpenTrip(d)),
            ),
        ],
      );
}

class _DepartureCard extends StatelessWidget {
  const _DepartureCard({required this.d, required this.now,
      required this.canBook, required this.onOpen});
  final HomeDeparture d;
  final DateTime now;
  final bool canBook;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final booked = d.total == 0 ? 0.0 : (d.total - d.available) / d.total;
    final error = Theme.of(context).colorScheme.error;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start,
            children: [
          Row(children: [
            SizedBox(width: 70, child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(sriLankaClock(d.departure), style: const TextStyle(
                  fontSize: 22, fontWeight: FontWeight.w800,
                  color: AnrColors.navy)),
              Text(_dayWord(d.departure, now), style: const TextStyle(
                  color: AnrColors.muted, fontWeight: FontWeight.w700,
                  fontSize: 12.5)),
            ])),
            Container(width: 1, height: 44, color: const Color(0xFFDDE4EE)),
            const SizedBox(width: 12),
            Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(d.route, style: const TextStyle(fontSize: 16,
                  fontWeight: FontWeight.w800, color: AnrColors.ink)),
              Text('${d.bus} · ${d.isAc ? 'AC' : 'Non-AC'} · '
                  '${formatMoney(d.fareMinor)}',
                  style: const TextStyle(color: AnrColors.muted,
                      fontSize: 13)),
              const SizedBox(height: 4),
              // Count on its own line, bar below: fits small phones and
              // large text.
              Text('${d.available} of ${d.total} seats free',
                  style: const TextStyle(fontSize: 12.5,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              ExcludeSemantics(child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: booked,
                    minHeight: 6, color: AnrColors.blue,
                    backgroundColor: const Color(0xFFE1E8F1)),
              )),
            ])),
            const SizedBox(width: 8),
            if (canBook && d.hold == null)
              FilledButton.tonal(
                onPressed: onOpen,
                style: FilledButton.styleFrom(
                    minimumSize: const Size(64, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 14)),
                child: const Text('Book'),
              )
            else
              OutlinedButton(
                onPressed: onOpen,
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 14)),
                child: const Text('View'),
              ),
          ]),
          if (d.hold != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(children: [
                Icon(Icons.warning_amber_rounded, size: 18, color: error),
                const SizedBox(width: 6),
                Expanded(child: Text('Bookings paused: ${d.hold}',
                    style: TextStyle(color: error, fontSize: 13,
                        fontWeight: FontWeight.w700))),
              ]),
            ),
        ]),
      ),
    );
  }
}
