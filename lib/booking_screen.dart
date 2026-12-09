import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'common/anr_theme.dart';
import 'common/app_environment.dart';
import 'common/format.dart';
import 'models/booking.dart';
import 'payment_screen.dart';
import 'staff/staff_access.dart';
import 'fleet/maintenance_screen.dart';

class BookingScreen extends StatefulWidget {
  const BookingScreen({super.key, required this.tripId});
  final String tripId;

  @override
  State<BookingScreen> createState() => _BookingScreenState();
}

class _BookingScreenState extends State<BookingScreen> {
  final name = TextEditingController();
  final phone = TextEditingController();
  final prefs = SharedPreferencesAsync();
  final selected = <int>{};
  late final String uid;
  late final String storageKey;
  Set<int> reserved = {};
  List<int> cells = [];
  List<Booking> bookings = [];
  int unreadable = 0;
  Map<String, dynamic>? trip;
  int fareMinor = 0;
  bool loading = true;
  bool busy = false;
  bool storageReady = false;
  bool canBook = false;
  String closedReason = '';

  /// Maintenance pauses NEW bookings only; cancelling and refunds continue.
  String? bookingPause;
  String? loadError;
  String? error;
  String? receipt;

  /// The exact booking request whose result is not yet confirmed. Saved in
  /// browser storage so a refresh retries the SAME request ID and can never
  /// create a second booking.
  Map<String, dynamic>? pending;

  DocumentReference<Map<String, dynamic>> get tripRef =>
      FirebaseFirestore.instance.collection('trips').doc(widget.tripId);

  @override
  void initState() {
    super.initState();
    uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    storageKey = 'anr_pending_booking_v1_demo_${uid}_${widget.tripId}';
    initialize();
  }

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    super.dispose();
  }

  Future<void> initialize() async {
    try {
      if (uid.isEmpty) throw StateError('Not signed in.');
      final saved = await prefs.getString(storageKey);
      if (saved != null) {
        final data = Map<String, dynamic>.from(jsonDecode(saved) as Map);
        final seats = data['seats'];
        if (data['tripId'] != widget.tripId ||
            data['requestId'] is! String ||
            data['passengerName'] is! String ||
            data['phone'] is! String ||
            seats is! List || seats.any((n) => n is! int)) {
          throw StateError('Saved booking request is invalid.');
        }
        pending = data;
        name.text = data['passengerName'] as String;
        phone.text = data['phone'] as String;
        selected
          ..clear()
          ..addAll(List<int>.from(seats));
        error = 'A booking for ${data['passengerName']} was not confirmed '
            'before the page closed. Press "Retry same booking" to check it '
            'safely. Do not enter it again.';
      }
      storageReady = true;
    } catch (_) {
      error = 'Could not restore an unfinished booking from this browser. '
          'Check the saved bookings below before entering it again.';
    }
    await load();
  }

  Future<void> load() async {
    if (!mounted) return;
    setState(() => loading = true);
    try {
      const source = GetOptions(source: Source.server);
      final t = (await tripRef.get(source)).data();
      if (t == null) throw StateError('Trip not found.');
      final layout = t['layout'];
      if (layout is! Map || layout['columns'] != 6 ||
          layout['cells'] is! List) {
        throw StateError('Trip layout is invalid.');
      }
      final grid = List<int>.from(layout['cells'] as List);
      if (grid.isEmpty || grid.length > 180 || grid.length % 6 != 0) {
        throw StateError('Trip layout is invalid.');
      }
      final occupied =
          await tripRef.collection('seat_reservations').get(source);
      // One trip holds at most one booking per seat plus its cancellations,
      // so this per-trip read is naturally bounded.
      final saved = await tripRef.collection('bookings').get(source);
      final parsed = <Booking>[];
      var bad = 0;
      for (final doc in saved.docs) {
        try {
          parsed.add(Booking.fromSnapshot(doc));
        } on FormatException {
          bad++;
        }
      }
      parsed.sort((a, b) {
        if (a.isCancelled != b.isCancelled) return a.isCancelled ? 1 : -1;
        final at = (a.isCancelled ? a.cancelledAt : a.createdAt);
        final bt = (b.isCancelled ? b.cancelledAt : b.createdAt);
        final order = (bt?.millisecondsSinceEpoch ?? 0)
            .compareTo(at?.millisecondsSinceEpoch ?? 0);
        return order != 0 ? order : a.id.compareTo(b.id);
      });
      final departure = t['departureAt'];
      final departed = departure is! Timestamp ||
          !departure.toDate().isAfter(DateTime.now());
      final reason = !operationsEnabled
          ? 'Bookings are not available in this version.'
          : t['status'] != 'open' || !belongsHere(t['testOnly'])
              ? 'This trip is not open for bookings.'
              : departed
                  ? 'This trip has departed. New bookings and '
                      'cancellations are closed.'
                  : '';
      final pause = await maintenanceHoldReason(t);
      if (!mounted) return;
      setState(() {
        loadError = null;
        bookingPause = pause;
        trip = t;
        cells = grid;
        fareMinor = t['fareMinor'] as int;
        reserved = occupied.docs.map((d) => d['seatNumber'] as int).toSet();
        bookings = parsed;
        unreadable = bad;
        closedReason = reason;
        canBook = reason.isEmpty;
        if (pending == null) selected.removeAll(reserved);
      });
    } catch (e) {
      if (mounted) {
        setState(() => loadError = 'Could not load the latest bookings. '
            'Check the emulators and rules, then press Refresh. ($e)');
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> clearPending() async {
    pending = null;
    await prefs.remove(storageKey);
  }

  Future<void> submit() async {
    if (busy || !operationsEnabled || !storageReady) return;
    if (pending == null && !canCreate(context)) return;
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      setState(() => error = 'Your login changed. Reopen this screen.');
      return;
    }
    if (pending == null) {
      final normalized = phone.text.replaceAll(RegExp(r'[\s()-]'), '');
      if (selected.isEmpty || name.text.trim().isEmpty ||
          name.text.trim().length > 100 ||
          !RegExp(r'^(0[0-9]{9}|\+94[0-9]{9})$').hasMatch(normalized)) {
        setState(() => error = 'Select seats, enter a name, and a phone '
            'number such as 0771234567.');
        return;
      }
      pending = {
        'tripId': widget.tripId,
        'requestId': tripRef.collection('bookings').doc().id,
        'passengerName': name.text.trim(),
        'phone': normalized,
        'seats': selected.toList()..sort(),
      };
    }
    setState(() { busy = true; error = null; receipt = null; });
    try {
      // Save the exact request BEFORE calling the server.
      await prefs.setString(storageKey, jsonEncode(pending));
      final result = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('bookSeats', options: HttpsCallableOptions(
            timeout: const Duration(seconds: 70),
          )).call(pending);
      final data = Map<String, dynamic>.from(result.data as Map);
      final bookingId = data['bookingId'] as String;
      await clearPending();
      if (!mounted) return;
      setState(() {
        receipt = 'Booking confirmed for ${name.text.trim()}. '
            'Reference ${bookingId.substring(bookingId.length - 6)
                .toUpperCase()}. '
            'Total ${formatMoney((data['totalMinor'] as num).toInt())}, '
            'nothing received yet. A confirmation text message was queued; '
            'its status is in the booking details.';
        selected.clear();
        name.clear();
        phone.clear();
      });
      await load();
    } on FirebaseFunctionsException catch (e) {
      // Debug builds only: the technical reason, for diagnosing devices.
      assert(() {
        debugPrint('bookSeats failed: ${e.code} ${e.message} ${e.details}');
        return true;
      }());
      // Explicit rejections mean nothing was saved, so editing can resume.
      // Transport/internal errors keep the SAME request ID for a safe retry.
      final rejected = {
        'invalid-argument', 'already-exists', 'permission-denied',
        'unauthenticated', 'failed-precondition', 'not-found',
      }.contains(e.code);
      if (rejected) {
        try {
          await clearPending();
        } catch (_) {
          // Keep the frozen request if local cleanup could not be confirmed.
        }
      }
      await load();
      if (!mounted) return;
      setState(() => error = rejected
          ? 'Not booked: ${e.message ?? 'rejected by the server'} '
              '(${e.code})'
          : 'Result unknown. Press "Retry same booking" to check safely. '
              'Do not enter a second booking. (${e.code})');
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Result unknown. Press "Retry same booking" '
            'to check safely. Do not enter a second booking.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> cancelBooking(Booking booking) async {
    if (busy || pending != null || !canBook) return;
    final reasonController = TextEditingController();
    String? reason;
    try {
      reason = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Cancel this entire booking?'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Passenger: ${booking.passengerName}\n'
                'Seats: ${booking.seats.join(', ')}\n\n'
                'All seats in this booking become available immediately. '
                'The booking stays in history.\n\n'
                '${booking.paidMinor > 0
                    ? 'No cancellation fee. Full refund due: '
                        '${formatMoney(booking.paidMinor)} (everything '
                        'received). Cancelling does not return the money; '
                        'record the refund after you return it.'
                    : 'Nothing was paid, so no refund is needed.'}'),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController, maxLength: 200,
              decoration: const InputDecoration(
                  labelText: 'Cancellation reason (required)'),
            ),
          ]),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Keep booking'),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: reasonController,
              builder: (_, value, child) => FilledButton(
                onPressed: value.text.trim().isEmpty ? null : () =>
                    Navigator.pop(dialogContext, value.text.trim()),
                child: const Text('Cancel entire booking'),
              ),
            ),
          ],
        ),
      );
    } finally {
      // Wait until the dialog's closing animation no longer uses its field.
      Future<void>.delayed(const Duration(seconds: 1),
          reasonController.dispose);
    }
    if (!mounted || reason == null) return;
    setState(() { busy = true; error = null; receipt = null; });
    try {
      final result = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('cancelBooking', options: HttpsCallableOptions(
            timeout: const Duration(seconds: 70),
          )).call({
            'tripId': widget.tripId,
            'bookingId': booking.id,
            'reason': reason,
            'expectedPaidMinor': booking.paidMinor,
          });
      final data = Map<String, dynamic>.from(result.data as Map);
      if (!mounted) return;
      await load();
      final due = (data['refundDueMinor'] as num?)?.toInt() ?? 0;
      if (mounted) {
        setState(() => receipt = data['alreadyCancelled'] == true
            ? 'This booking was already cancelled. Nothing changed.'
            : 'Booking for ${booking.passengerName} cancelled. Its seats are '
                'available again. ${due > 0
                    ? 'Refund pending: return ${formatMoney(due)}, then '
                        'press "Payments & record refund" on its card.'
                    : 'No refund needed.'}');
      }
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      await load();
      if (mounted) {
        setState(() => error = 'Cancellation not confirmed: '
            '${e.message ?? 'no details'} (${e.code}). Check the booking '
            'status below. If it is still confirmed, you may retry safely.');
      }
    } catch (_) {
      if (!mounted) return;
      await load();
      if (mounted) {
        setState(() => error = 'Cancellation result unknown. Check the '
            'booking status below. If it is still confirmed, retry safely.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openPayments(Booking booking) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          PaymentScreen(tripId: widget.tripId, bookingId: booking.id),
    ));
    if (mounted) await load();
  }

  /// Booking is open for this trip AND this person may create bookings.
  bool canCreate(BuildContext context) => canBook && bookingPause == null &&
      StaffAccess.of(context).can(StaffAccess.createBookings);

  @override
  Widget build(BuildContext context) {
    final locked = busy || pending != null;
    final createDenied =
        StaffAccess.of(context).deny(StaffAccess.createBookings);
    final colors = Theme.of(context).colorScheme;
    final t = trip;
    final available = cells.where((n) => n > 0).length - reserved.length;
    final route = t?['route'] is Map ? t!['route'] as Map : const {};
    final bus = t?['bus'] is Map ? t!['bus'] as Map : const {};
    final active = bookings.where((b) => b.isConfirmed).length;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Passenger bookings'),
          actions: [
            IconButton(
              onPressed: busy || loading ? null : load,
              icon: const Icon(Icons.refresh), tooltip: 'Refresh bookings',
            ),
          ],
        ),
        body: loading && t == null
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      if (t != null) ...[
                        Text('${route['name'] ?? 'Route'}',
                            style: Theme.of(context).textTheme.headlineSmall),
                        Text('Departs ${formatTimestamp(t['departureAt'])} '
                            '(Sri Lankan time)'),
                        Text('${bus['registration'] ?? ''} · '
                            '${bus['isAc'] == true ? 'AC' : 'Non-AC'} · '
                            'Fare per seat ${formatMoney(fareMinor)}'),
                        Text('$available of ${cells.where((n) => n > 0)
                            .length} seats available',
                            style: const TextStyle(
                                fontWeight: FontWeight.w600)),
                      ],
                      const SizedBox(height: 8),
                      const Text('A booked seat is held for the whole trip. '
                          'One confirmation text message is queued per '
                          'booking; check its status before relying on it.'),
                      const SizedBox(height: 12),
                      const SeatLegend(),
                      const SizedBox(height: 4),
                      const Text('Availability is checked again when you '
                          'confirm.', style: TextStyle(
                              color: AnrColors.muted)),
                      const SizedBox(height: 16),
                      const Center(child: Text('FRONT OF BUS ↑',
                          style: TextStyle(fontWeight: FontWeight.w700,
                              color: AnrColors.navy, letterSpacing: 1))),
                      for (var row = 0; row < cells.length ~/ 6; row++)
                        Row(children: [
                          for (var col = 0; col < 6; col++)
                            Expanded(child: Padding(
                              padding: const EdgeInsets.all(2),
                              child: seat(cells[row * 6 + col], locked),
                            )),
                        ]),
                      const Center(child: Text('BACK OF BUS')),
                      const SizedBox(height: 20),
                      if (!canBook && closedReason.isNotEmpty)
                        Text(closedReason,
                            style: const TextStyle(
                                fontWeight: FontWeight.w600)),
                      if (bookingPause != null)
                        Semantics(liveRegion: true, child: Text(bookingPause!,
                            style: TextStyle(fontWeight: FontWeight.w600,
                                color: colors.error))),
                      if (canBook && createDenied != null && pending == null)
                        Text('New bookings: $createDenied',
                            style: const TextStyle(
                                fontWeight: FontWeight.w600)),
                      if (canCreate(context) || pending != null) ...[
                        Text('New booking',
                            style: Theme.of(context).textTheme.titleLarge),
                        TextField(
                          controller: name, enabled: !locked,
                          maxLength: 100,
                          decoration: const InputDecoration(
                            labelText: 'Passenger name'),
                        ),
                        TextField(
                          controller: phone, enabled: !locked,
                          keyboardType: TextInputType.phone, maxLength: 20,
                          decoration: const InputDecoration(
                            labelText: 'Phone number',
                            hintText: '0771234567'),
                        ),
                        const SizedBox(height: 12),
                        Text('Selected seats: ${selected.isEmpty ? 'none'
                            : (selected.toList()..sort()).join(', ')}'),
                        Text('Total: ${formatMoney(
                            fareMinor * selected.length)} '
                            '(payment is recorded separately)'),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: busy || !storageReady ? null : submit,
                          icon: const Icon(Icons.confirmation_number),
                          label: Text(busy ? 'Confirming…' :
                              pending != null ? 'Retry same booking' :
                              'Confirm booking'),
                        ),
                        if (!storageReady && !loading)
                          const Text('Booking is disabled until this '
                              'browser\'s saved state can be checked. Reopen '
                              'this screen.'),
                      ],
                      for (final message in [loadError, error])
                        if (message != null) ...[
                          const SizedBox(height: 12),
                          Semantics(
                            liveRegion: true,
                            child: Text(message,
                                style: TextStyle(color: colors.error)),
                          ),
                        ],
                      if (receipt != null) ...[
                        const SizedBox(height: 12),
                        // Live region: announced by screen readers and
                        // visible to browser automation (SelectableText is not).
                        Semantics(
                          liveRegion: true,
                          child: Text(receipt!,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600)),
                        ),
                      ],
                      const SizedBox(height: 24),
                      Text('Bookings on this trip: $active active, '
                          '${bookings.length - active} cancelled',
                          style: Theme.of(context).textTheme.titleLarge),
                      if (unreadable > 0)
                        Text('$unreadable booking record(s) could not be '
                            'read and are not shown. Report this.',
                            style: TextStyle(color: colors.error)),
                      if (bookings.isEmpty)
                        const Text('No bookings yet.'),
                      for (final b in bookings) bookingCard(b, locked),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget bookingCard(Booking b, bool locked) {
    final colors = Theme.of(context).colorScheme;
    final cancelBlocked = pending != null
        ? 'Finish the unconfirmed booking above first.'
        : !canBook
            ? 'Cancellation closed: $closedReason'
            : StaffAccess.of(context).deny(StaffAccess.cancelBookings);
    return Card(
      color: b.isCancelled ? colors.surfaceContainerHighest : null,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(child: Text(b.passengerName,
                  style: Theme.of(context).textTheme.titleMedium)),
              Chip(label: Text(bookingStatusLabel(b.status))),
            ]),
            Text('Seats ${b.seats.join(', ')} · ${b.phone}'),
            Text('Reference ${b.shortRef} · Booked '
                '${formatTimestamp(b.createdAt)}'),
            const SizedBox(height: 6),
            if (b.isConfirmed)
              Text('Total ${formatMoney(b.totalMinor)} · Received '
                  '${formatMoney(b.paidMinor)} · Balance '
                  '${formatMoney(b.balanceMinor)} · '
                  '${paymentStatusLabel(b.paidMinor, b.totalMinor)}'),
            if (b.isCancelled) ...[
              Text('Cancelled ${formatTimestamp(b.cancelledAt)} · Reason: '
                  '${b.cancellationReason ?? 'not recorded'}'),
              Text('Received before cancelling: ${formatMoney(b.paidMinor)}'),
              Text(b.refundSummary, style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: b.refundPending ? colors.error : null)),
            ],
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(
                onPressed: locked ? null : () => openPayments(b),
                icon: const Icon(Icons.payments_outlined),
                label: Text(b.refundPending
                    ? 'Payments & record refund'
                    : 'Payments & refund'),
              ),
              if (b.isConfirmed)
                OutlinedButton.icon(
                  onPressed: locked || cancelBlocked != null
                      ? null : () => cancelBooking(b),
                  icon: const Icon(Icons.cancel_outlined),
                  label: const Text('Cancel booking'),
                ),
            ]),
            if (b.isConfirmed && cancelBlocked != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(cancelBlocked,
                    style: Theme.of(context).textTheme.bodySmall),
              ),
          ],
        ),
      ),
    );
  }

  Widget seat(int number, bool locked) {
    if (number == 0) return const SizedBox(height: 58);
    final booked = reserved.contains(number);
    final chosen = selected.contains(number);
    final label = number.toString().padLeft(2, '0');
    final state = booked ? 'booked' : chosen ? 'selected' : 'available';
    return Semantics(
      label: 'Seat $label, $state',
      button: true,
      selected: chosen,
      excludeSemantics: true,
      onTap: locked || booked || !canCreate(context) ? null : () => toggle(number),
      child: SizedBox(
        height: 58,
        child: OutlinedButton(
          style: seatStyle(booked: booked, chosen: chosen),
          onPressed: locked || booked || !canCreate(context)
              ? null : () => toggle(number),
          child: Column(mainAxisAlignment: MainAxisAlignment.center,
              children: [
            Icon(booked ? Icons.lock_outline : chosen ? Icons.check_circle
                : Icons.event_seat_outlined, size: 18),
            Text(label, style: TextStyle(fontSize: 15,
                fontWeight: chosen ? FontWeight.w800 : FontWeight.w600)),
          ]),
        ),
      ),
    );
  }

  void toggle(int number) => setState(() {
        if (!selected.add(number)) selected.remove(number);
      });
}

/// One look for each seat state, also used by the legend. Never colour
/// alone: available = seat icon, selected = check, booked = lock.
ButtonStyle seatStyle({required bool booked, required bool chosen}) =>
    OutlinedButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: const Size(44, 48),
      backgroundColor: booked ? AnrColors.seatBooked
          : chosen ? AnrColors.seatSelected : AnrColors.seatAvailable,
      foregroundColor: AnrColors.navy,
      disabledForegroundColor: AnrColors.muted,
      side: BorderSide(
          color: booked ? const Color(0xFFB4C0CF)
              : chosen ? AnrColors.navy : AnrColors.navyLight,
          width: chosen ? 2.5 : 1.2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    );

/// Legend for the seat map (screen readers read it as text).
class SeatLegend extends StatelessWidget {
  const SeatLegend({super.key});

  @override
  Widget build(BuildContext context) {
    Widget item(String text, IconData icon, {bool booked = false,
        bool chosen = false}) => Row(mainAxisSize: MainAxisSize.min,
        children: [
      ExcludeSemantics(child: Container(
        width: 30, height: 30,
        decoration: ShapeDecoration(
          color: booked ? AnrColors.seatBooked
              : chosen ? AnrColors.seatSelected : AnrColors.seatAvailable,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(7),
            side: BorderSide(color: booked ? const Color(0xFFB4C0CF)
                : chosen ? AnrColors.navy : AnrColors.navyLight,
                width: chosen ? 2.5 : 1.2),
          ),
        ),
        child: Icon(icon, size: 16,
            color: booked ? AnrColors.muted : AnrColors.navy),
      )),
      const SizedBox(width: 6),
      Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
    ]);
    return Wrap(spacing: 18, runSpacing: 8, children: [
      item('Available', Icons.event_seat_outlined),
      item('Selected', Icons.check_circle, chosen: true),
      item('Booked', Icons.lock_outline, booked: true),
    ]);
  }
}
