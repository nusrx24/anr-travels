import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'payment_screen.dart';

class BookingScreen extends StatefulWidget {
  const BookingScreen({super.key, required this.tripId});
  final String tripId;

  @override
  State<BookingScreen> createState() => _BookingScreenState();
}

class _BookingScreenState extends State<BookingScreen> {
  static const localTest = bool.fromEnvironment('USE_FIREBASE_EMULATORS');
  final name = TextEditingController();
  final phone = TextEditingController();
  final selected = <int>{};
  Set<int> reserved = {};
  List<int> cells = [];
  List<QueryDocumentSnapshot<Map<String, dynamic>>> bookings = [];
  int fareMinor = 0;
  bool loading = true;
  bool busy = false;
  bool canBook = false;
  String? error;
  String? receipt;
  Map<String, dynamic>? pending;

  DocumentReference<Map<String, dynamic>> get tripRef =>
      FirebaseFirestore.instance.collection('trips').doc(widget.tripId);

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() { loading = true; error = null; });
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
      final occupied = await tripRef.collection('seat_reservations').get(source);
      final saved = await tripRef.collection('bookings').get(source);
      if (!mounted) return;
      setState(() {
        cells = grid;
        fareMinor = t['fareMinor'] as int;
        reserved = occupied.docs.map((d) => d['seatNumber'] as int).toSet();
        bookings = saved.docs.toList()
          ..sort((a, b) {
            final ac = a.data()['status'] == 'cancelled';
            final bc = b.data()['status'] == 'cancelled';
            if (ac != bc) return ac ? 1 : -1;
            final field = ac ? 'cancelledAt' : 'createdAt';
            final at = a.data()[field] as Timestamp?;
            final bt = b.data()[field] as Timestamp?;
            final order = (bt?.millisecondsSinceEpoch ?? 0)
                .compareTo(at?.millisecondsSinceEpoch ?? 0);
            return order != 0 ? order : a.id.compareTo(b.id);
          });
        canBook = localTest && t['status'] == 'open' && t['testOnly'] == true &&
            (t['departureAt'] as Timestamp).toDate().isAfter(DateTime.now());
        if (pending == null) selected.removeAll(reserved);
      });
    } catch (e) {
      if (mounted) {
        setState(() => error =
            'Could not load bookings. Check the emulators and rules. $e');
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  String money(int value) => 'Rs. ${(value / 100).toStringAsFixed(2)}';

  Future<void> submit() async {
    if (busy || !localTest) return;
    if (pending == null) {
      final normalized = phone.text.replaceAll(RegExp(r'[\s()-]'), '');
      if (selected.isEmpty || name.text.trim().isEmpty ||
          name.text.trim().length > 100 ||
          !RegExp(r'^(0[0-9]{9}|\+94[0-9]{9})$').hasMatch(normalized)) {
        setState(() => error =
            'Select seats, enter a name, and a phone number such as 0771234567.');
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
      final result = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('bookSeats', options: HttpsCallableOptions(
            timeout: const Duration(seconds: 70),
          )).call(pending);
      final data = Map<String, dynamic>.from(result.data as Map);
      if (!mounted) return;
      setState(() {
        receipt = 'Booking confirmed: ${data['bookingId']}\n'
            'Total: ${money((data['totalMinor'] as num).toInt())} · Unpaid';
        pending = null;
        selected.clear();
        name.clear();
        phone.clear();
      });
      await load();
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      // These errors are explicit rejection, so editing can resume.
      // Transport/internal errors retain the SAME request ID for retry.
      final rejected = {
        'invalid-argument', 'already-exists', 'permission-denied',
        'unauthenticated', 'failed-precondition',
      }.contains(e.code);
      if (rejected) pending = null;
      await load();
      if (!mounted) return;
      setState(() => error = rejected
          ? '${e.message ?? 'Booking rejected'} (${e.code})'
          : 'Result unknown. Press Retry same booking to check safely. '
              'Do not enter a second booking. (${e.code})');
    } catch (_) {
      if (mounted) {
        setState(() => error =
            'Result unknown. Press Retry same booking to check safely.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> cancelBooking(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    if (busy || pending != null || !canBook) return;
    final reasonController = TextEditingController();
    String? reason;
    try {
      reason = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Cancel this booking?'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Passenger: ${doc.data()['passengerName']}\n'
                'Seats: ${(doc.data()['seats'] as List).join(', ')}\n'
                'All seats in this booking will become available. '
                'The booking stays in history.\n\n'
                'Full refund due: ${money(doc.data()['paidMinor'] as int)}.\n'
                'Cancellation does not return money automatically.'),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController, maxLength: 200,
              decoration: const InputDecoration(labelText: 'Reason'),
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
      await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('cancelBooking', options: HttpsCallableOptions(
            timeout: const Duration(seconds: 70),
          )).call({
            'tripId': widget.tripId,
            'bookingId': doc.id,
            'reason': reason,
            'expectedPaidMinor': doc.data()['paidMinor'],
          });
      if (!mounted) return;
      await load();
      if (mounted) {
        setState(() => receipt =
            'Booking cancelled. Its seats have been released. '
            'Tap its card to view any refund due.');
      }
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      await load();
      if (mounted) {
        setState(() => error = '${e.message ?? 'Cancellation not confirmed'} '
            '(${e.code}). Check the booking status below. '
            'If still confirmed, you may retry cancellation safely.');
      }
    } catch (_) {
      if (!mounted) return;
      await load();
      if (mounted) {
        setState(() => error = 'Cancellation result unknown. Refresh and '
            'check the booking status. If still confirmed, retry safely.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final locked = busy || pending != null;
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Passenger bookings · local test'),
          actions: [
            IconButton(
              onPressed: busy || loading ? null : load,
              icon: const Icon(Icons.refresh), tooltip: 'Refresh bookings',
            ),
          ],
        ),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      const Text('Full-trip seats. Payment collection and SMS '
                          'are not included in this test.'),
                      const SizedBox(height: 12),
                      Text('Fare per seat: ${money(fareMinor)}'),
                      const Text('White: available · Blue: selected · '
                          'Grey with lock: booked'),
                      const Text('Availability is checked again on confirmation. '
                          'Use Refresh to see recent bookings.'),
                      const SizedBox(height: 16),
                      const Center(child: Text('FRONT OF BUS ↑')),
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
                      if (!canBook)
                        const Text('New bookings are closed for this trip. '
                            'Use an open test trip with a future departure.'),
                      if (canBook || pending != null) ...[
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
                            labelText: 'Phone number', hintText: '0771234567'),
                        ),
                        const SizedBox(height: 12),
                        Text('Selected: ${(selected.toList()..sort()).join(', ')}'),
                        Text('Total: ${money(fareMinor * selected.length)}'),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: busy ? null : submit,
                          icon: const Icon(Icons.confirmation_number),
                          label: Text(busy ? 'Confirming…' :
                              pending != null ? 'Retry same booking' :
                              'Confirm booking · unpaid'),
                        ),
                      ],
                      if (error != null) ...[
                        const SizedBox(height: 12),
                        Text(error!, style: TextStyle(color: colors.error)),
                      ],
                      if (receipt != null) ...[
                        const SizedBox(height: 12),
                        SelectableText(receipt!),
                      ],
                      const SizedBox(height: 24),
                      Text('Saved bookings (${bookings.length})',
                          style: Theme.of(context).textTheme.titleLarge),
                      for (final doc in bookings)
                        Card(child: ListTile(
                          title: Text('${doc.data()['passengerName']}'),
                          subtitle: Text(
                            'Seats: ${(doc.data()['seats'] as List).join(', ')}\n'
                            '${doc.data()['phone']}\n'
                            'Status: ${doc.data()['status']}\n'
                            '${doc.data()['status'] == 'cancelled' ? 'Reason: ${doc.data()['cancellationReason']}\n' : ''}'
                            '${money(doc.data()['totalMinor'] as int)} · '
                            '${doc.data()['paymentStatus']}\n'
                            'Paid: ${money(doc.data()['paidMinor'] as int)} · '
                            'Balance: ${doc.data()['status'] == 'cancelled' ? 'Cancelled' : money((doc.data()['totalMinor'] as int) - (doc.data()['paidMinor'] as int))}\n'
                            '${doc.data()['status'] == 'cancelled' ? 'Refund: ${doc.data()['refundStatus'] ?? 'not_required'} · Due: ${money(((doc.data()['refundDueMinor'] ?? 0) as int) - ((doc.data()['refundedMinor'] ?? 0) as int))}\n' : ''}'
                            'Tap for payments, refunds and history.\n'
                            'Reference: ${doc.id}'),
                          trailing: doc.data()['status'] == 'confirmed'
                              ? IconButton(
                                  tooltip: 'Cancel entire booking',
                                  onPressed: locked || !canBook ? null :
                                      () => cancelBooking(doc),
                                  icon: const Icon(Icons.cancel_outlined),
                                )
                              : null,
                          onTap: locked || !localTest ? null : () async {
                            await Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => PaymentScreen(
                                tripId: widget.tripId, bookingId: doc.id),
                            ));
                            if (mounted) await load();
                          },
                          isThreeLine: false,
                        )),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget seat(int number, bool locked) {
    if (number == 0) return const SizedBox(height: 58);
    final booked = reserved.contains(number);
    final chosen = selected.contains(number);
    return SizedBox(
      height: 58,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          backgroundColor: booked ? Colors.grey.shade300 :
              chosen ? Colors.lightBlue.shade100 : Colors.white,
          foregroundColor: Colors.black,
          disabledForegroundColor: Colors.black54,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onPressed: locked || booked || !canBook ? null : () {
          setState(() {
            if (!selected.add(number)) selected.remove(number);
          });
        },
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(booked ? Icons.lock_outline : Icons.event_seat_outlined, size: 17),
          Text(number.toString().padLeft(2, '0')),
        ]),
      ),
    );
  }
}
