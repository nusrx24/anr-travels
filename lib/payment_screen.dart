import 'dart:convert';
import 'refund_screen.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'common/anr_theme.dart';
import 'common/app_environment.dart';
import 'common/format.dart';
import 'models/booking.dart';
import 'staff/staff_access.dart';
import 'history/history_screens.dart';
import 'messages/customer_link_card.dart';
import 'messages/message_widgets.dart';
import 'ticket/ticket_screen.dart';
import 'common/server.dart';

class PaymentScreen extends StatefulWidget {
  const PaymentScreen({
    super.key, required this.tripId, required this.bookingId,
  });
  final String tripId;
  final String bookingId;

  @override
  State<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends State<PaymentScreen> {
  final amount = TextEditingController();
  final reference = TextEditingController();
  final prefs = SharedPreferencesAsync();
  late final String uid;
  late final String storageKey;
  String method = 'cash';
  bool loading = true;
  bool busy = false;
  bool storageReady = false;
  bool tripOpen = false;
  Booking? booking;
  Map<String, dynamic>? pending;

  /// The balance "Full balance" filled in (null once the amount is used).
  int? fullBalanceFilled;

  /// The balance staff reviewed when confirming the current payment.
  int? reviewedBalanceMinor;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> payments = [];
  String? error;
  String? message;

  DocumentReference<Map<String, dynamic>> get bookingRef =>
      FirebaseFirestore.instance.collection('trips').doc(widget.tripId)
          .collection('bookings').doc(widget.bookingId);

  @override
  void initState() {
    super.initState();
    uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    storageKey = 'anr_pending_payment_v1_demo_${uid}_'
        '${widget.tripId}_${widget.bookingId}';
    initialize();
  }

  @override
  void dispose() {
    amount.dispose();
    reference.dispose();
    super.dispose();
  }

  Future<void> initialize() async {
    try {
      if (!operationsEnabled || uid.isEmpty) {
        throw StateError('Please sign in.');
      }
      final saved = await prefs.getString(storageKey);
      if (saved != null) {
        final data = Map<String, dynamic>.from(jsonDecode(saved) as Map);
        if (data['tripId'] != widget.tripId ||
            data['bookingId'] != widget.bookingId ||
            data['amountMinor'] is! int ||
            data['expectedPaidMinor'] is! int ||
            (data['method'] != 'cash' && data['method'] != 'bank') ||
            data['reference'] is! String) {
          throw StateError('Pending payment data is invalid.');
        }
        pending = data;
        amount.text = ((data['amountMinor'] as int) / 100).toStringAsFixed(2);
        method = data['method'] as String;
        reference.text = data['reference'] as String;
      }
      storageReady = true;
      await load();
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          error = 'Could not restore payment state. Do not enter another '
              'payment until this is resolved. Reopen this screen and retry.';
        });
      }
    }
  }

  Future<void> load() async {
    if (!mounted) return;
    setState(() { loading = true; error = null; });
    try {
      const source = GetOptions(source: Source.server);
      final trip = (await FirebaseFirestore.instance
          .collection('trips').doc(widget.tripId).get(source)).data();
      final data = Booking.fromSnapshot(await bookingRef.get(source));
      final history = await bookingRef.collection('payments').get(source);
      if (!mounted) return;
      setState(() {
        booking = data;
        tripOpen = trip?['status'] == 'open' && belongsHere(trip?['testOnly']);
        payments = history.docs.toList()..sort((a, b) {
          final at = a.data()['recordedAt'] as Timestamp?;
          final bt = b.data()['recordedAt'] as Timestamp?;
          return (bt?.millisecondsSinceEpoch ?? 0)
              .compareTo(at?.millisecondsSinceEpoch ?? 0);
        });
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          booking = null;
          error = 'Could not load payment history. Check the emulator '
              'and updated Firestore rules, then refresh.';
        });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> clearPending() async {
    await prefs.remove(storageKey);
    pending = null;
  }

  Future<void> submit() async {
    if (busy || !storageReady || !operationsEnabled || booking == null) return;
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      setState(() => error = 'Your login changed. Reopen this screen.');
      return;
    }
    if (pending == null) {
      final minor = parseRupees(amount.text);
      final balance = booking!.balanceMinor;
      if (minor == null || minor <= 0 || minor > balance) {
        setState(() => error = 'Enter an amount above zero, no more than '
            '${formatMoney(balance)}, with at most two decimal places and '
            'no commas.');
        return;
      }
      if (method == 'bank' && reference.text.trim().isEmpty) {
        setState(() => error = 'Enter the bank transfer reference.');
        return;
      }
      setState(() { busy = true; error = null; });
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Record money received?'),
          content: Text('Record ${formatMoney(minor)} received by '
              '${methodLabel(method).toLowerCase()}?\n\n'
              'Balance after this: ${formatMoney(balance - minor)}.\n\n'
              'Confirm only if you already have this money. '
              'This app does not collect payments.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false),
                child: const Text('Go back')),
            FilledButton(onPressed: () => Navigator.pop(context, true),
                child: const Text('Record payment')),
          ],
        ),
      );
      if (!mounted) return;
      if (accepted != true) {
        setState(() => busy = false);
        return;
      }
      reviewedBalanceMinor = balance;
      pending = {
        'tripId': widget.tripId, 'bookingId': widget.bookingId,
        'amountMinor': minor,
        'expectedPaidMinor': booking!.paidMinor,
        'method': method, 'reference': reference.text.trim(),
        // "Full balance" used: the server rechecks it is still exact.
        if (fullBalanceFilled != null && fullBalanceFilled == minor &&
            minor == balance)
          'fullBalance': true,
      };
    }
    setState(() { busy = true; error = null; message = null; });
    try {
      // Save the exact retry payload BEFORE calling the server.
      await prefs.setString(storageKey, jsonEncode(pending));
      final result = await serverAction('recordPayment').call(pending);
      final data = Map<String, dynamic>.from(result.data as Map);
      await clearPending();
      if (!mounted) return;
      amount.clear();
      reference.clear();
      fullBalanceFilled = null;
      await load();
      if (mounted) {
        setState(() => message = data['alreadyRecorded'] == true
            ? 'This payment had already been saved. It was not counted '
                'twice. Receipt ${data['paymentId']}.'
            : 'Payment saved. Receipt ${data['paymentId']}. '
                'No text message is sent for payments.');
      }
    } on FirebaseFunctionsException catch (e) {
      // Only explicit validation/authorization rejections unlock editing.
      // Unknown outcomes retain the exact payload, including after refresh.
      final rejected = {
        'invalid-argument', 'failed-precondition', 'already-exists',
        'permission-denied', 'unauthenticated', 'not-found',
      }.contains(e.code);
      if (rejected) {
        try {
          await clearPending();
        } catch (_) {
          // Keep the frozen request if local cleanup could not be confirmed.
        }
      }
      if (!mounted) return;
      final reviewed = reviewedBalanceMinor;
      await load();
      final now = booking?.balanceMinor;
      if (mounted && pending == null && reviewed != null && now != null &&
          now != reviewed) {
        // Another payment (or a seat cancellation) was recorded meanwhile:
        // show the new balance and let staff review it; never re-fill it.
        amount.clear();
        fullBalanceFilled = null;
        setState(() => error = 'Nothing was recorded: the balance changed '
            'from ${formatMoney(reviewed)} to ${formatMoney(now)} because '
            'another payment or a seat cancellation was recorded. Review '
            'the payment history, then enter the amount again.');
      } else if (mounted) {
        setState(() => error = pending != null
            ? 'Result not confirmed. Use Retry same payment. '
                'Do not enter another payment yet. (${e.code})'
            : '${e.message ?? 'Payment rejected'} (${e.code}). '
                'Review the history before recording another payment.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Result not confirmed. Use Retry same payment. '
            'Do not enter another payment yet.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openRefund(RefundAction? action) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => RefundScreen(tripId: widget.tripId,
          bookingId: widget.bookingId, initialAction: action),
    ));
    if (mounted) await load();
  }

  /// Why a new payment cannot be recorded, or null when it can.
  String? blockedReason(Booking b) {
    if (!operationsEnabled) return 'Payments cannot be recorded in this version.';
    final denied =
        StaffAccess.read(context).deny(StaffAccess.recordPayments);
    if (denied != null) return denied;
    if (!storageReady) return 'Reopen this screen before recording payments.';
    if (b.isCancelled) {
      return 'This booking is cancelled. Payments cannot be added; any money '
          'received is refunded instead.';
    }
    if (!b.isConfirmed || !b.inThisEnvironment) return 'This booking cannot be paid.';
    if (!tripOpen) return 'This trip is not open.';
    if (b.balanceMinor <= 0) return 'This booking is fully paid.';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final data = booking;
    final access = StaffAccess.of(context); // rebuild on permission change
    final blocked = data == null ? 'Booking not loaded.' : blockedReason(data);
    final refundDenied = access.deny(StaffAccess.recordRefunds);
    final canRecord = blocked == null;
    final frozen = busy || pending != null;
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const BarTitle('Booking details & payments'),
          actions: [IconButton(
            onPressed: busy || loading ? null :
                storageReady ? load : initialize,
            icon: const Icon(Icons.refresh), tooltip: 'Refresh history',
          )],
        ),
        body: loading ? const Center(child: CircularProgressIndicator()) :
            Center(child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: ListView(padding: const EdgeInsets.all(20), children: [
                if (data != null) ...[
                  Card(margin: EdgeInsets.zero, child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Row(children: [
                        Expanded(child: Text(data.passengerName,
                            style: Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w800,
                                    color: AnrColors.navy))),
                        StatusPill(bookingStatusLabel(data.status),
                            good: data.isConfirmed),
                      ]),
                      Text('Seats ${data.seats.join(', ')} · ${data.phone}'),
                      if (data.boardingSummary != null)
                        Text(data.boardingSummary!,
                            style: const TextStyle(
                                fontWeight: FontWeight.w600)),
                      if (data.dropOffPoint != null)
                        Text('Drop-off: ${data.dropOffPoint}'),
                      if (data.notes != null)
                        Text('Staff notes: ${data.notes}',
                            style: const TextStyle(color: AnrColors.muted)),
                      if (data.hasCancelledSeats)
                        Text('Cancelled seats '
                            '${data.cancelledSeats.join(', ')} (released; '
                            'the booking stays valid for the other seats)',
                            style: const TextStyle(
                                fontWeight: FontWeight.w600)),
                      // Staff information only; older bookings show
                      // "Not specified".
                      Text('Passenger gender: ${data.seatGenderSummary}',
                          style: const TextStyle(color: AnrColors.muted)),
                      Text('Reference ${data.shortRef} (full: ${data.id})'),
                      Text('Booking: ${bookingStatusLabel(data.status)}',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      const Divider(height: 24),
                      Text('Booking total: ${formatMoney(data.totalMinor)}'
                          '${data.originalTotalMinor == null ? '' : ' (was '
                              '${formatMoney(data.originalTotalMinor!)} '
                              'before seats were cancelled)'}'),
                      Text('Received: ${formatMoney(data.paidMinor)} · '
                          '${paymentStatusLabel(data.paidMinor,
                              data.totalMinor)}'),
                      Text(data.isConfirmed
                          ? 'Balance still to collect: '
                              '${formatMoney(data.balanceMinor)}'
                          : 'Cancelled booking: no balance is due.',
                          style: const TextStyle(fontWeight: FontWeight.w800,
                              fontSize: 16, color: AnrColors.navy)),
                    ]),
                  )),
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => TicketScreen(
                              tripId: widget.tripId,
                              bookingId: widget.bookingId))),
                      icon: const Icon(Icons.confirmation_number_outlined),
                      label: const Text('Booking confirmation'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => BookingHistoryScreen(
                              tripId: widget.tripId,
                              bookingId: widget.bookingId))),
                      icon: const Icon(Icons.history),
                      label: const Text('Activity history'),
                    ),
                  ]),
                  // A cancelled booking, or money due back on cancelled
                  // seats of a booking that is still confirmed.
                  if (data.isCancelled || data.refundDueMinor > 0) ...[
                    const SizedBox(height: 16),
                    if (data.isCancelled)
                      Text('Cancelled ${formatTimestamp(data.cancelledAt)}. '
                          'Reason: ${data.cancellationReason ?? 'not recorded'}')
                    else
                      const Text('Refund due on cancelled seats',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    RefundSummaryCard(booking: data),
                    Text(data.isCancelled
                        ? 'Original payment receipts stay below. The '
                            'seats were released at cancellation; recording '
                            'a refund does not affect anyone\'s seats.'
                        : 'Money received beyond the seats kept is returned '
                            'to the passenger. Payment receipts stay below '
                            'unchanged.'),
                    const SizedBox(height: 8),
                    if (data.refundPending) ...[
                      RefundActionButtons(
                        enabled: !busy && pending == null &&
                            refundDenied == null,
                        onPart: () => openRefund(RefundAction.part),
                        onFullBalance: () =>
                            openRefund(RefundAction.fullBalance),
                      ),
                      if (refundDenied != null)
                        Text('Refunds: $refundDenied',
                            style: const TextStyle(
                                fontWeight: FontWeight.w600)),
                    ],
                    TextButton.icon(
                      onPressed: busy || pending != null
                          ? null : () => openRefund(null),
                      icon: const Icon(Icons.history),
                      label: const Text('Refund history'),
                    ),
                  ],
                  const SizedBox(height: 20),
                  Text('Record payment received',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: AnrColors.navy)),
                  const Text('Record cash or bank money you have already '
                      'received. This app does not collect payments.'),
                  if (blocked != null && pending == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('Not available: $blocked',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                ],
                if (pending != null) ...[
                  const SizedBox(height: 16),
                  Text('Unconfirmed: '
                      '${formatMoney(pending!['amountMinor'] as int)} by '
                      '${methodLabel(pending!['method']).toLowerCase()}. '
                      'Press "Retry same payment" to check it safely. '
                      'Do not enter it again.',
                      style: TextStyle(color: colors.error)),
                ],
                if (canRecord || pending != null) ...[
                  const SizedBox(height: 16),
                  LayoutBuilder(builder: (context, box) {
                    final balance = data?.balanceMinor ?? 0;
                    // Its own accessibility node: otherwise the field's node
                    // also covers the "Full balance" button beside it.
                    final field = Semantics(container: true, child: TextField(
                      controller: amount, enabled: !frozen,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Amount received (Rs.)',
                        hintText: '500.00'),
                    ));
                    // Fills in the exact balance only; staff still choose
                    // the method and confirm the money was received.
                    final shortcut = OutlinedButton.icon(
                      onPressed: frozen || balance <= 0 ? null : () =>
                          setState(() {
                            amount.text = '${balance ~/ 100}.'
                                '${(balance % 100).toString().padLeft(2, '0')}';
                            fullBalanceFilled = balance;
                          }),
                      icon: const Icon(Icons.done_all),
                      label: Text('Full balance — ${formatMoney(balance)}'),
                    );
                    return box.maxWidth >= 520
                        ? Row(crossAxisAlignment: CrossAxisAlignment.start,
                            children: [Expanded(child: field),
                              const SizedBox(width: 10),
                              Padding(padding: const EdgeInsets.only(top: 4),
                                  child: shortcut)])
                        : Column(crossAxisAlignment: CrossAxisAlignment.start,
                            children: [field, const SizedBox(height: 8),
                              shortcut]);
                  }),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: method,
                    items: const [
                      DropdownMenuItem(value: 'cash', child: Text('Cash')),
                      DropdownMenuItem(value: 'bank', child: Text('Bank transfer')),
                    ],
                    onChanged: frozen ? null : (v) =>
                        setState(() => method = v ?? 'cash'),
                    decoration: const InputDecoration(labelText: 'Method'),
                  ),
                  TextField(
                    controller: reference, enabled: !frozen, maxLength: 100,
                    decoration: InputDecoration(labelText: method == 'bank' ?
                        'Bank reference (required)' : 'Reference (optional)'),
                  ),
                  FilledButton.icon(
                    onPressed: busy || !storageReady ? null : submit,
                    icon: const Icon(Icons.payments_outlined),
                    label: Text(busy ? 'Recording…' : pending != null ?
                        'Retry same payment' : 'Record payment received'),
                  ),
                ],
                if (message != null) ...[
                  const SizedBox(height: 12),
                  Semantics(liveRegion: true, child: Text(message!,
                      style: const TextStyle(fontWeight: FontWeight.w600))),
                ],
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(error!, style: TextStyle(color: colors.error)),
                ],
                const SizedBox(height: 24),
                Text('Payment history (${payments.length})',
                    style: Theme.of(context).textTheme.titleLarge),
                if (payments.isEmpty && data != null)
                  const Text('No payments recorded.'),
                for (final doc in payments)
                  Card(child: ListTile(
                    title: Text('${formatMoney(doc.data()['amountMinor'] as int)}'
                        ' · ${methodLabel(doc.data()['method'])}'),
                    subtitle: Text('${formatTimestamp(doc.data()['recordedAt'])}'
                        ' (Sri Lankan time)\n'
                        'Reference: ${(doc.data()['reference'] as String?)
                            ?.isNotEmpty == true ? doc.data()['reference']
                            : '—'}\n'
                        'Balance after: ${formatMoney(
                            (doc.data()['balanceMinorAfter'] as int?) ?? 0)}'
                        ' · Receipt ${doc.id}'),
                  )),
                if (data != null) ...[
                  const SizedBox(height: 24),
                  BookingMessages(tripId: widget.tripId,
                      bookingId: widget.bookingId),
                  const SizedBox(height: 12),
                  CustomerLinkCard(tripId: widget.tripId,
                      bookingId: widget.bookingId),
                ],
              ]),
            )),
      ),
    );
  }
}
