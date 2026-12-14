import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'common/anr_theme.dart';
import 'common/format.dart';
import 'common/server.dart';
import 'models/booking.dart';

/// Dialog to edit passenger name, phone, boarding/drop-off stand, estimated
/// boarding time, and staff notes on a confirmed booking.
class EditBookingDetailsDialog extends StatefulWidget {
  const EditBookingDetailsDialog({
    super.key,
    required this.tripId,
    required this.booking,
    required this.routeStops,
    required this.routeStopOffsets,
    required this.departureAt,
  });

  final String tripId;
  final Booking booking;
  final List<String> routeStops;
  final List<int> routeStopOffsets;
  final Timestamp? departureAt;

  @override
  State<EditBookingDetailsDialog> createState() =>
      _EditBookingDetailsDialogState();
}

class _EditBookingDetailsDialogState extends State<EditBookingDetailsDialog> {
  static const _custom = '__custom__';
  late final TextEditingController name;
  late final TextEditingController phone;
  late final TextEditingController customBoarding;
  late final TextEditingController customDropOff;
  late final TextEditingController notes;
  String? boardingStand;
  String? dropOffStand;
  DateTime? boardingTime;
  bool notifyCustomer = true;
  bool saving = false;
  String? error;

  @override
  void initState() {
    super.initState();
    final b = widget.booking;
    name = TextEditingController(text: b.passengerName);
    phone = TextEditingController(text: b.phone);
    notes = TextEditingController(text: b.notes ?? '');
    customBoarding = TextEditingController();
    customDropOff = TextEditingController();

    if (b.boardingPoint != null) {
      if (widget.routeStops.contains(b.boardingPoint)) {
        boardingStand = b.boardingPoint;
      } else {
        boardingStand = _custom;
        customBoarding.text = b.boardingPoint!;
      }
    }
    if (b.dropOffPoint != null) {
      if (widget.routeStops.contains(b.dropOffPoint)) {
        dropOffStand = b.dropOffPoint;
      } else {
        dropOffStand = _custom;
        customDropOff.text = b.dropOffPoint!;
      }
    }
    boardingTime = b.boardingTimeAt?.toDate();
  }

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    customBoarding.dispose();
    customDropOff.dispose();
    notes.dispose();
    super.dispose();
  }

  DateTime? _computeStandTime(int idx) {
    final dep = widget.departureAt;
    if (dep == null) return null;
    final mins = idx >= 0 && idx < widget.routeStopOffsets.length
        ? widget.routeStopOffsets[idx]
        : 0;
    return dep.toDate().add(Duration(minutes: mins));
  }

  Future<void> _pickTime() async {
    final base = boardingTime ??
        widget.departureAt?.toDate() ??
        DateTime.now();
    final sl = toSriLanka(base);
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime(sl.year, sl.month, sl.day),
      firstDate: DateTime(sl.year, sl.month, sl.day)
          .subtract(const Duration(days: 1)),
      lastDate:
          DateTime(sl.year, sl.month, sl.day).add(const Duration(days: 3)),
      helpText: 'Estimated boarding date (Sri Lanka)',
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: sl.hour, minute: sl.minute),
      helpText: 'Estimated time bus passes stand (Sri Lanka)',
    );
    if (time == null || !mounted) return;
    setState(() {
      boardingTime = fromSriLanka(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  Future<void> _save() async {
    if (saving) return;
    final n = name.text.trim();
    final p = phone.text.replaceAll(RegExp(r'[\s()-]'), '');
    if (n.isEmpty || n.length > 100) {
      setState(() => error = 'Enter a passenger name of 1 to 100 characters.');
      return;
    }
    if (!RegExp(r'^(0[0-9]{9}|\+94[0-9]{9})$').hasMatch(p)) {
      setState(() => error = 'Use a valid Sri Lankan mobile number.');
      return;
    }
    final bPoint = boardingStand == _custom
        ? customBoarding.text.trim()
        : (boardingStand ?? '');
    final dPoint = dropOffStand == _custom
        ? customDropOff.text.trim()
        : (dropOffStand ?? '');
    final noteText = notes.text.trim();

    setState(() {
      saving = true;
      error = null;
    });
    try {
      final requestId = FirebaseFirestore.instance
          .collection('trips')
          .doc(widget.tripId)
          .collection('bookings')
          .doc()
          .id;
      await serverAction('updateBookingDetails').call({
        'tripId': widget.tripId,
        'bookingId': widget.booking.id,
        'requestId': requestId,
        'passengerName': n,
        'phone': p,
        if (bPoint.isNotEmpty) 'boardingPoint': bPoint,
        if (boardingTime != null)
          'boardingTimeMs': boardingTime!.millisecondsSinceEpoch,
        if (dPoint.isNotEmpty) 'dropOffPoint': dPoint,
        if (noteText.isNotEmpty) 'notes': noteText,
        'notifyCustomer': notifyCustomer,
      });
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = '${e.message ?? 'Could not save changes'} (${e.code})';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = 'Could not save changes. Please retry.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Edit booking ${widget.booking.shortRef}'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: name,
                enabled: !saving,
                maxLength: 100,
                decoration: const InputDecoration(
                  labelText: 'Passenger name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: phone,
                enabled: !saving,
                maxLength: 20,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone number',
                  border: OutlineInputBorder(),
                ),
              ),
              if (widget.routeStops.isNotEmpty) ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: boardingStand,
                  key: ValueKey('edit-b-$boardingStand'),
                  decoration: const InputDecoration(
                    labelText: 'Boarding stand',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (var i = 0; i < widget.routeStops.length; i++)
                      DropdownMenuItem(
                        value: widget.routeStops[i],
                        child: Text(widget.routeStops[i]),
                      ),
                    const DropdownMenuItem(
                      value: _custom,
                      child: Text('Other / custom stand…'),
                    ),
                  ],
                  onChanged: saving
                      ? null
                      : (v) {
                          setState(() {
                            boardingStand = v;
                            if (v != null && v != _custom) {
                              final idx = widget.routeStops.indexOf(v);
                              boardingTime = _computeStandTime(idx);
                            }
                          });
                        },
                ),
                if (boardingStand == _custom) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: customBoarding,
                    enabled: !saving,
                    maxLength: 100,
                    decoration: const InputDecoration(
                      labelText: 'Custom boarding stand',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        boardingTime == null
                            ? 'Est. boarding time: Not set'
                            : 'Est. time: '
                                '${formatSriLankaDateTime(boardingTime!)}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    TextButton(
                      onPressed: saving ? null : _pickTime,
                      child: const Text('Change time'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: dropOffStand,
                  key: ValueKey('edit-d-$dropOffStand'),
                  decoration: const InputDecoration(
                    labelText: 'Drop-off stand',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final s in widget.routeStops)
                      DropdownMenuItem(value: s, child: Text(s)),
                    const DropdownMenuItem(
                      value: _custom,
                      child: Text('Other / custom stand…'),
                    ),
                  ],
                  onChanged:
                      saving ? null : (v) => setState(() => dropOffStand = v),
                ),
                if (dropOffStand == _custom) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: customDropOff,
                    enabled: !saving,
                    maxLength: 100,
                    decoration: const InputDecoration(
                      labelText: 'Custom drop-off stand',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ],
              const SizedBox(height: 10),
              TextField(
                controller: notes,
                enabled: !saving,
                maxLength: 300,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Staff notes (optional)',
                  helperText: 'Staff only — not sent to the passenger',
                  border: OutlineInputBorder(),
                ),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: notifyCustomer,
                onChanged:
                    saving ? null : (v) => setState(() => notifyCustomer = v ?? false),
                title: const Text('Send updated SMS to passenger'),
                subtitle: const Text(
                  'Queues Notify.lk SMS (to send on WhatsApp instead, uncheck '
                  'and tap WhatsApp on the booking)',
                ),
              ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: saving ? null : _save,
          child: Text(saving ? 'Saving…' : 'Save changes'),
        ),
      ],
    );
  }
}

/// Atomic seat swap dialog for a confirmed booking on the same open trip.
class ChangeBookingSeatsDialog extends StatefulWidget {
  const ChangeBookingSeatsDialog({
    super.key,
    required this.tripId,
    required this.booking,
    required this.allSeatNumbers,
    required this.reservedSeats,
  });

  final String tripId;
  final Booking booking;
  final List<int> allSeatNumbers;
  final Set<int> reservedSeats;

  @override
  State<ChangeBookingSeatsDialog> createState() =>
      _ChangeBookingSeatsDialogState();
}

class _ChangeBookingSeatsDialogState extends State<ChangeBookingSeatsDialog> {
  late final Set<int> chosen;
  bool saving = false;
  String? error;

  @override
  void initState() {
    super.initState();
    chosen = {...widget.booking.seats};
  }

  Future<void> _confirm() async {
    if (saving) return;
    final current = [...widget.booking.seats]..sort();
    final next = chosen.toList()..sort();
    if (next.length != current.length) {
      setState(() => error =
          'Select exactly ${current.length} seat(s).');
      return;
    }
    if (next.every((n) => current.contains(n))) {
      setState(() => error = 'Select at least one different seat.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final requestId = FirebaseFirestore.instance
          .collection('trips')
          .doc(widget.tripId)
          .collection('bookings')
          .doc()
          .id;
      final genders = <String, String>{
        for (final n in next) '$n': widget.booking.genderOf(n),
      };
      await serverAction('changeBookingSeats').call({
        'tripId': widget.tripId,
        'bookingId': widget.booking.id,
        'requestId': requestId,
        'expectedSeats': current,
        'newSeats': next,
        'seatGenders': genders,
      });
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = '${e.message ?? 'Could not change seats'} (${e.code})';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = 'Could not change seats. Reload and retry.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final needed = widget.booking.seats.length;
    final currentSet = widget.booking.seats.toSet();
    final selectable = [...widget.allSeatNumbers]..sort();
    final nextList = chosen.toList()..sort();

    return AlertDialog(
      title: Text('Change seats · ${widget.booking.passengerName}'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Current seats: ${widget.booking.seats.join(', ')}\n'
                'Pick exactly $needed seat(s). Replacement seats are secured '
                'atomically before releasing old seats, and an updated SMS '
                'is queued.',
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final n in selectable)
                    Builder(builder: (_) {
                      final takenByOther = widget.reservedSeats.contains(n) &&
                          !currentSet.contains(n);
                      final isChosen = chosen.contains(n);
                      return FilterChip(
                        label: Text(n.toString().padLeft(2, '0')),
                        selected: isChosen,
                        selectedColor: AnrColors.cyan,
                        onSelected: saving || takenByOther
                            ? null
                            : (sel) {
                                setState(() {
                                  if (sel) {
                                    if (chosen.length < needed) {
                                      chosen.add(n);
                                    }
                                  } else {
                                    chosen.remove(n);
                                  }
                                });
                              },
                      );
                    }),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Selected (${chosen.length}/$needed): '
                '${nextList.isEmpty ? 'none' : nextList.join(', ')}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: saving || chosen.length != needed ? null : _confirm,
          child: Text(saving ? 'Updating…' : 'Confirm seat change'),
        ),
      ],
    );
  }
}

