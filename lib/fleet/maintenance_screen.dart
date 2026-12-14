import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import '../common/anr_theme.dart';
import '../common/format.dart';
import '../history/booking_history.dart';
import '../staff/staff_access.dart';
import '../common/server.dart';

HttpsCallable _fn(String name) =>
    serverAction(name);

String _newId() => FirebaseFirestore.instance.collection('_').doc().id;

/// A maintenance period (`bus_maintenance/{id}`), as recorded by the server.
class MaintenanceBlock {
  MaintenanceBlock(this.id, this.d);
  final String id;
  final Map<String, dynamic> d;

  DateTime? get start => (d['startAt'] as Timestamp?)?.toDate();
  DateTime? get end => (d['endAt'] as Timestamp?)?.toDate();
  bool get active => d['status'] == 'active';
  String get reason => '${d['reason'] ?? ''}';
  List<String> get affectedTripIds =>
      [for (final x in (d['affectedTripIds'] as List? ?? const [])) '$x'];

  /// Active and covering [now].
  bool appliesAt(DateTime now) => active && start != null &&
      !start!.isAfter(now) && (end == null || end!.isAfter(now));

  /// Where the period stands at [now]. A record left open after its
  /// scheduled end is "Period ended": it no longer blocks anything.
  String stateAt(DateTime now) {
    if (!active) {
      final resolved = (d['resolvedAt'] as Timestamp?)?.toDate();
      return resolved != null && start != null && resolved.isBefore(start!)
          ? 'Cancelled before it started' : 'Returned to service';
    }
    if (start == null) return 'Not recorded';
    if (start!.isAfter(now)) return 'Scheduled';
    return appliesAt(now) ? 'Currently unavailable' : 'Period ended';
  }

  String get periodText => '${formatFriendlyTime(start)} → '
      '${end == null ? 'until returned to service'
          : formatFriendlyTime(end)} (Sri Lankan time)';
}

/// Maintenance availability for one bus (fleet managers and owners edit).
class MaintenanceScreen extends StatelessWidget {
  const MaintenanceScreen({super.key, required this.busId,
    required this.registration});
  final String busId;
  final String registration;

  @override
  Widget build(BuildContext context) {
    final canEdit = StaffAccess.of(context).can(StaffAccess.manageFleet);
    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: BarTitle('Maintenance · $registration'),
        ),
        floatingActionButton: !canEdit
            ? null
            : FloatingActionButton.extended(
                backgroundColor: AnrColors.ocean,
                foregroundColor: Colors.white,
                onPressed: () => markUnavailable(context),
                icon: const Icon(Icons.build_outlined),
                label: const Text('Mark unavailable'),
              ),
        body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('bus_maintenance')
              .where('busId', isEqualTo: busId)
              .snapshots(),
          builder: (context, snap) {
            if (snap.hasError) {
              return const Center(child: Text('Could not load maintenance.'));
            }
            if (!snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final blocks = [
              for (final d in snap.data!.docs) MaintenanceBlock(d.id, d.data()),
            ]..sort((a, b) =>
                (b.start ?? DateTime(0)).compareTo(a.start ?? DateTime(0)));
            final now = DateTime.now();
            final current = blocks.where((b) => b.appliesAt(now)).toList();
            final upcoming =
                blocks.where((b) => b.stateAt(now) == 'Scheduled').toList();
            final ended =
                blocks.where((b) => b.stateAt(now) == 'Period ended').toList();
            final isAvailable = current.isEmpty;
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                  children: [
                    // Hero Status Banner
                    Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: isAvailable
                              ? const [AnrColors.ocean, AnrColors.blue]
                              : const [Color(0xFF991B1B), Color(0xFFDC2626)],
                        ),
                        borderRadius: BorderRadius.circular(22),
                        boxShadow: [
                          BoxShadow(
                            color: (isAvailable
                                    ? AnrColors.ocean
                                    : const Color(0xFF991B1B))
                                .withValues(alpha: 0.22),
                            blurRadius: 18,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      padding: const EdgeInsets.all(18),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(
                              isAvailable
                                  ? Icons.check_circle_outline_rounded
                                  : Icons.build_circle_outlined,
                              color: Colors.white,
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Semantics(
                              liveRegion: true,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    isAvailable
                                        ? 'Available for service'
                                        : 'Unavailable right now',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    isAvailable
                                        ? 'Maintenance: available now (no maintenance recorded for now).'
                                        : 'Maintenance: UNAVAILABLE now — ${current.first.reason}. ${current.first.periodText}.',
                                    style: TextStyle(
                                      color:
                                          Colors.white.withValues(alpha: 0.88),
                                      fontSize: 13,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    CorbelGlassPane(
                      radius: 16,
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.info_outline,
                              size: 18, color: AnrColors.blue),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'This records maintenance availability only. Whether '
                              'the bus already has another trip at that time is checked '
                              'separately when a trip is opened.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AnrColors.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (!canEdit)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: CorbelGlassPane(
                          radius: 16,
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            StaffAccess.of(context)
                                .deny(StaffAccess.manageFleet)!,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AnrColors.muted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    if (current.isNotEmpty ||
                        upcoming.isNotEmpty ||
                        ended.isNotEmpty) ...[
                      const Padding(
                        padding: EdgeInsets.only(left: 2, bottom: 8),
                        child: Text(
                          'Active & scheduled holds',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AnrColors.ink,
                          ),
                        ),
                      ),
                      for (final b in [...current, ...upcoming, ...ended])
                        blockCard(context, b, canEdit, now),
                      const SizedBox(height: 14),
                    ],
                    const Padding(
                      padding: EdgeInsets.only(left: 2, bottom: 8),
                      child: Text(
                        'Maintenance history',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AnrColors.ink,
                        ),
                      ),
                    ),
                    if (blocks.isEmpty)
                      const CorbelGlassPane(
                        radius: 18,
                        padding: EdgeInsets.all(16),
                        child: Text(
                          'No maintenance recorded yet.',
                          style: TextStyle(color: AnrColors.muted),
                        ),
                      ),
                    for (final b in blocks) historyCard(context, b, now),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget blockCard(BuildContext context, MaintenanceBlock b, bool canEdit,
      DateTime now) {
    final state = b.stateAt(now);
    final ended = state == 'Period ended';
    final isNow = state == 'Currently unavailable';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: CorbelGlassPane(
        radius: 18,
        padding: const EdgeInsets.all(15),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  b.reason,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: AnrColors.ink,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: isNow
                      ? AnrColors.downSoft
                      : ended
                          ? const Color(0xFFFEF3C7)
                          : AnrColors.cyanSoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  state,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: isNow
                        ? AnrColors.down
                        : ended
                            ? const Color(0xFF92400E)
                            : AnrColors.ocean,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            b.periodText,
            style: const TextStyle(fontSize: 13, color: AnrColors.muted),
          ),
          if (ended) ...[
            const SizedBox(height: 8),
            const Text(
              'The scheduled end has passed, so this period no longer blocks '
              'trips or bookings. Close it once the bus is confirmed back in service.',
              style: TextStyle(fontSize: 12.5, color: AnrColors.muted),
            ),
          ] else if (b.affectedTripIds.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '${b.affectedTripIds.length} trip(s) need attention: new bookings '
              'paused. Existing bookings are kept.',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AnrColors.down,
              ),
            ),
          ],
          if (canEdit) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => resolve(context, b),
                    style: FilledButton.styleFrom(
                      backgroundColor: AnrColors.ocean,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                    ),
                    icon: const Icon(Icons.check_circle_outline, size: 18),
                    label: Text(
                      switch (state) {
                        'Currently unavailable' => 'Return to service',
                        'Scheduled' => 'Cancel hold',
                        _ => 'Close record',
                      },
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => changeEnd(context, b),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 11),
                  ),
                  icon: const Icon(Icons.edit_calendar_outlined, size: 18),
                  label: const Text('Change end'),
                ),
              ],
            ),
          ],
        ]),
      ),
    );
  }

  Widget historyCard(BuildContext context, MaintenanceBlock b, DateTime now) {
    final changes =
        (b.d['changes'] as List? ?? const []).whereType<Map>().toList();
    String who(Map c) => '${c['actorName'] ?? 'Name not recorded'}';
    String line(Map c) {
      final when = formatFriendlyTime((c['at'] as Timestamp?)?.toDate());
      return switch (c['action']) {
        'created' => '${who(c)} recorded it · $when',
        'end_changed' => '${who(c)} changed the end to '
            '${c['endAt'] == null ? 'until returned to service' : formatFriendlyTime((c['endAt'] as Timestamp).toDate())} · '
            '$when',
        'resolved' => '${who(c)} returned the bus to service · $when'
            '${'${c['note'] ?? ''}'.isEmpty ? '' : ' · Note: ${c['note']}'}',
        _ => '${who(c)}: ${c['action']} · $when',
      };
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: CorbelGlassPane(
        radius: 16,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    b.reason,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AnrColors.ink,
                    ),
                  ),
                ),
                Text(
                  b.stateAt(now),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AnrColors.muted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              [b.periodText, for (final c in changes) line(c)].join('\n'),
              style: const TextStyle(
                fontSize: 12.5,
                color: AnrColors.muted,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> markUnavailable(BuildContext context) async {
    final input = await showDialog<_PeriodInput>(context: context,
        builder: (_) => const _PeriodDialog());
    if (input == null || !context.mounted) return;
    await _submit(context, 'setBusMaintenance', {
      'requestId': _newId(), 'busId': busId, 'reason': input.reason,
      'startAtMs': input.start.millisecondsSinceEpoch,
      'endAtMs': input.end?.millisecondsSinceEpoch,
    }, 'Recorded. The bus is marked unavailable for that period.');
  }

  Future<void> changeEnd(BuildContext context, MaintenanceBlock b) async {
    final input = await showDialog<_PeriodInput>(context: context,
        builder: (_) => _PeriodDialog(fixedStart: b.start, reason: b.reason));
    if (input == null || !context.mounted) return;
    await _submit(context, 'changeBusMaintenanceEnd', {
      'requestId': _newId(), 'blockId': b.id,
      'endAtMs': input.end?.millisecondsSinceEpoch,
    }, 'End changed.');
  }

  Future<void> resolve(BuildContext context, MaintenanceBlock b) async {
    final note = TextEditingController();
    final ok = await showDialog<bool>(context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Return the bus to service?'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('New bookings on affected trips will be allowed again. '
                'Cancelled trips stay cancelled.'),
            TextField(controller: note, maxLength: 200,
                decoration: const InputDecoration(
                    labelText: 'Note (optional)')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Back')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Return to service')),
          ],
        ));
    final text = note.text.trim();
    note.dispose();
    if (ok != true || !context.mounted) return;
    await _submit(context, 'resolveBusMaintenance', {
      'requestId': _newId(), 'blockId': b.id, 'note': text,
    }, 'The bus is back in service.');
  }

  /// Calls [name]; when the server lists affected trips, asks for explicit
  /// acknowledgement and sends the SAME request again with those trips.
  Future<void> _submit(BuildContext context, String name,
      Map<String, dynamic> data, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      var result = Map<String, dynamic>.from(
          (await _fn(name).call(data)).data as Map);
      if (result['needsAcknowledgement'] == true) {
        if (!context.mounted) return;
        final affected = [
          for (final a in result['affected'] as List)
            Map<String, dynamic>.from(a as Map),
        ];
        final ok = await showDialog<bool>(context: context,
            builder: (_) => _AcknowledgeDialog(affected: affected));
        if (ok != true) {
          messenger.showSnackBar(const SnackBar(
              content: Text('Not recorded. Nothing was changed.')));
          return;
        }
        result = Map<String, dynamic>.from((await _fn(name).call({...data,
          'acknowledgedTripIds': [for (final a in affected) a['tripId']],
        })).data as Map);
        if (result['needsAcknowledgement'] == true) {
          messenger.showSnackBar(const SnackBar(content: Text('The affected '
              'trips changed meanwhile. Nothing was recorded; try again.')));
          return;
        }
      }
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } on FirebaseFunctionsException catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text('Not recorded: ${e.message ?? e.code}')));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Result unknown. '
          'Refresh this screen before trying again.')));
    }
  }
}

class _PeriodInput {
  const _PeriodInput(this.start, this.end, this.reason);
  final DateTime start;
  final DateTime? end;
  final String reason;
}

/// Start (Sri Lankan time), end or "until returned to service", reason.
class _PeriodDialog extends StatefulWidget {
  const _PeriodDialog({this.fixedStart, this.reason});
  final DateTime? fixedStart;
  final String? reason;

  @override
  State<_PeriodDialog> createState() => _PeriodDialogState();
}

class _PeriodDialogState extends State<_PeriodDialog> {
  late DateTime start = widget.fixedStart ?? DateTime.now();
  DateTime? end;
  bool open = false;
  late final reason = TextEditingController(text: widget.reason ?? '');
  String? error;

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  Future<DateTime?> pick(DateTime initial, String help) async {
    final shown = toSriLanka(initial);
    final date = await showDatePicker(context: context,
        initialDate: DateTime(shown.year, shown.month, shown.day),
        firstDate: DateTime(shown.year - 1), lastDate: DateTime(shown.year + 2),
        helpText: '$help — Sri Lanka');
    if (date == null || !mounted) return null;
    final time = await showTimePicker(context: context,
        initialTime: TimeOfDay(hour: shown.hour, minute: shown.minute),
        helpText: 'Sri Lankan time');
    if (time == null) return null;
    return fromSriLanka(date.year, date.month, date.day, time.hour,
        time.minute);
  }

  void submit() {
    if (reason.text.trim().isEmpty) {
      setState(() => error = 'Enter a reason.');
      return;
    }
    if (!open && end == null) {
      setState(() => error = 'Choose an end, or "until returned to service".');
      return;
    }
    if (!open && !end!.isAfter(start)) {
      setState(() => error = 'The end must be after the start.');
      return;
    }
    Navigator.pop(context, _PeriodInput(start, open ? null : end,
        reason.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final changing = widget.fixedStart != null;
    return AlertDialog(
      title: Text(changing ? 'Change the end' : 'Mark bus unavailable'),
      content: SizedBox(width: 420, child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start, children: [
          ListTile(contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.play_arrow_outlined),
            title: const Text('Start'),
            subtitle: Text(formatFriendlyTime(start)),
            onTap: changing ? null : () async {
              final v = await pick(start, 'Start');
              if (v != null) setState(() => start = v);
            }),
          CheckboxListTile(contentPadding: EdgeInsets.zero, value: open,
            title: const Text('Until returned to service'),
            onChanged: (v) => setState(() => open = v ?? false)),
          if (!open) ListTile(contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.stop_outlined),
            title: const Text('End'),
            subtitle: Text(end == null ? 'Tap to choose'
                : formatFriendlyTime(end)),
            onTap: () async {
              final v = await pick(end ?? start.add(const Duration(days: 1)),
                  'End');
              if (v != null) setState(() => end = v);
            }),
          TextField(controller: reason, enabled: !changing, maxLength: 200,
              decoration: const InputDecoration(labelText: 'Reason',
                  hintText: 'e.g. Brake repair')),
          if (error != null) Text(error!, style: TextStyle(
              color: Theme.of(context).colorScheme.error)),
        ]),
      )),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(onPressed: submit,
            child: Text(changing ? 'Save end' : 'Record')),
      ],
    );
  }
}

/// Lists the open trips a period would affect, and requires a tick box.
class _AcknowledgeDialog extends StatefulWidget {
  const _AcknowledgeDialog({required this.affected});
  final List<Map<String, dynamic>> affected;

  @override
  State<_AcknowledgeDialog> createState() => _AcknowledgeDialogState();
}

class _AcknowledgeDialogState extends State<_AcknowledgeDialog> {
  bool understood = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('${widget.affected.length} open trip(s) affected'),
      content: SizedBox(width: 460, child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final t in widget.affected)
            ListTile(contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.warning_amber_outlined),
              title: Text('${formatFriendlyTime(DateTime.fromMillisecondsSinceEpoch(
                  (t['departureMs'] as num).toInt(), isUtc: true))} · '
                  '${t['routeName'] ?? 'Route'}'),
              subtitle: Text('${t['confirmedBookings']} confirmed '
                  'booking(s)')),
          const SizedBox(height: 8),
          const Text('These trips will be flagged and NEW bookings on them '
              'paused while the bus is unavailable. Existing bookings are NOT '
              'cancelled, refunded or moved, and their seats are not '
              'released. Contact passengers and decide what to do; '
              'cancellations and refunds stay available.'),
          CheckboxListTile(contentPadding: EdgeInsets.zero, value: understood,
            onChanged: (v) => setState(() => understood = v ?? false),
            title: const Text('I understand and want to record this.')),
        ]),
      )),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false),
            child: const Text('Go back')),
        FilledButton(onPressed: understood
            ? () => Navigator.pop(context, true) : null,
            child: const Text('Record and flag trips')),
      ],
    );
  }
}

/// Why new bookings on [trip] are paused by maintenance, or null. Mirrors
/// the server check (bookSeats enforces it); used only to explain.
Future<String?> maintenanceHoldReason(Map<String, dynamic> trip) async {
  final b = await activeMaintenanceBlock(trip);
  return b == null ? null : 'Bus marked unavailable (maintenance): '
      '${b.reason}. New bookings are paused; existing bookings are kept and '
      'can still be cancelled and refunded.';
}

/// The maintenance period that pauses new bookings on [trip], if any.
Future<MaintenanceBlock?> activeMaintenanceBlock(
    Map<String, dynamic> trip) async {
  final ids = [
    for (final x in (trip['maintenanceBlockIds'] as List? ?? const []))
      if (x is String) x,
  ];
  final dep = (trip['departureAt'] as Timestamp?)?.toDate();
  if (ids.isEmpty || dep == null) return null;
  final arr = (trip['arrivalAt'] as Timestamp?)?.toDate() ?? dep;
  for (final id in ids) {
    final doc = await FirebaseFirestore.instance.collection('bus_maintenance')
        .doc(id).get();
    if (!doc.exists) continue;
    final b = MaintenanceBlock(doc.id, doc.data()!);
    if (b.active && b.start != null && b.start!.isBefore(arr) &&
        (b.end == null || b.end!.isAfter(dep))) {
      return b;
    }
  }
  return null;
}
