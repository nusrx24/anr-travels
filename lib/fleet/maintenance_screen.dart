import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import '../common/anr_theme.dart';
import '../common/format.dart';
import '../history/booking_history.dart';
import '../staff/staff_access.dart';

HttpsCallable _fn(String name) =>
    FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable(name,
        options: HttpsCallableOptions(timeout: const Duration(seconds: 70)));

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
    return Scaffold(
      appBar: AppBar(title: BarTitle('Maintenance · $registration')),
      floatingActionButton: !canEdit ? null : FloatingActionButton.extended(
        onPressed: () => markUnavailable(context),
        icon: const Icon(Icons.build_outlined),
        label: const Text('Mark unavailable'),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('bus_maintenance')
            .where('busId', isEqualTo: busId).snapshots(),
        builder: (context, snap) {
          if (snap.hasError) {
            return const Center(child: Text('Could not load maintenance.'));
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final blocks = [
            for (final d in snap.data!.docs) MaintenanceBlock(d.id, d.data()),
          ]..sort((a, b) => (b.start ?? DateTime(0))
              .compareTo(a.start ?? DateTime(0)));
          final now = DateTime.now();
          final current = blocks.where((b) => b.appliesAt(now)).toList();
          final upcoming = blocks.where((b) =>
              b.stateAt(now) == 'Scheduled').toList();
          final ended = blocks.where((b) =>
              b.stateAt(now) == 'Period ended').toList();
          final theme = Theme.of(context);
          return Center(child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                children: [
              Card(
                color: current.isEmpty ? theme.colorScheme.secondaryContainer
                    : theme.colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Semantics(liveRegion: true, child: Text(
                      current.isEmpty
                          ? 'Maintenance: available now (no maintenance '
                              'recorded for now).'
                          : 'Maintenance: UNAVAILABLE now — '
                              '${current.first.reason}. '
                              '${current.first.periodText}.',
                      style: const TextStyle(fontWeight: FontWeight.w700))),
                ),
              ),
              const Text('This records maintenance availability only. Whether '
                  'the bus already has another trip at that time is checked '
                  'separately when a trip is opened. Where the bus is and '
                  'how long it needs to reach the departure point remain '
                  'manual checks.'),
              const SizedBox(height: 12),
              if (!canEdit)
                Text(StaffAccess.of(context).deny(StaffAccess.manageFleet)!),
              for (final b in [...current, ...upcoming, ...ended])
                blockCard(context, b, canEdit, now),
              const SizedBox(height: 12),
              Text('History', style: theme.textTheme.titleMedium),
              if (blocks.isEmpty) const Text('No maintenance recorded.'),
              for (final b in blocks) historyCard(context, b, now),
            ]),
          ));
        },
      ),
    );
  }

  Widget blockCard(BuildContext context, MaintenanceBlock b, bool canEdit,
      DateTime now) {
    final state = b.stateAt(now);
    final ended = state == 'Period ended';
    return Card(child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$state: ${b.reason}',
            style: const TextStyle(fontWeight: FontWeight.w600)),
        Text(b.periodText),
        if (ended)
          const Text('The scheduled end has passed, so this period no longer '
              'blocks trips or bookings. The record is still open: close it '
              'once the bus is confirmed back in service.')
        else if (b.affectedTripIds.isNotEmpty)
          Text('${b.affectedTripIds.length} trip(s) need attention: new '
              'bookings paused. Existing bookings are kept.'),
        if (canEdit) Wrap(spacing: 8, children: [
          TextButton.icon(
            onPressed: () => resolve(context, b),
            icon: const Icon(Icons.check_circle_outline),
            label: Text(switch (state) {
              'Currently unavailable' => 'Return to service now',
              'Scheduled' => 'Cancel this period',
              _ => 'Close this record',
            }),
          ),
          TextButton.icon(
            onPressed: () => changeEnd(context, b),
            icon: const Icon(Icons.edit_calendar_outlined),
            label: const Text('Change end'),
          ),
        ]),
      ]),
    ));
  }

  Widget historyCard(BuildContext context, MaintenanceBlock b, DateTime now) {
    final changes = (b.d['changes'] as List? ?? const [])
        .whereType<Map>().toList();
    String who(Map c) => '${c['actorName'] ?? 'Name not recorded'}';
    String line(Map c) {
      final when = formatFriendlyTime((c['at'] as Timestamp?)?.toDate());
      return switch (c['action']) {
        'created' => '${who(c)} recorded it · $when',
        'end_changed' => '${who(c)} changed the end to '
            '${c['endAt'] == null ? 'until returned to service'
                : formatFriendlyTime((c['endAt'] as Timestamp).toDate())} · '
            '$when',
        'resolved' => '${who(c)} returned the bus to service · $when'
            '${'${c['note'] ?? ''}'.isEmpty ? '' : ' · Note: ${c['note']}'}',
        _ => '${who(c)}: ${c['action']} · $when',
      };
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('${b.reason} · ${b.stateAt(now)}'),
      subtitle: Text([b.periodText, for (final c in changes) line(c)]
          .join('\n')),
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
