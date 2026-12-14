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
import 'messages/whatsapp_share.dart';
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
  MessageDeliveryMethod deliveryMethod = MessageDeliveryMethod.sms;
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
        deliveryMethod = switch (data['notificationChannel']) {
          'whatsapp' => MessageDeliveryMethod.whatsapp,
          'both' => MessageDeliveryMethod.both,
          _ => MessageDeliveryMethod.sms,
        };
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
        if (deliveryMethod != MessageDeliveryMethod.sms)
          'notificationChannel': deliveryMethod.apiValue,
      };
    }
    final chosenChannel = switch (pending?['notificationChannel']) {
      'whatsapp' => MessageDeliveryMethod.whatsapp,
      'both' => MessageDeliveryMethod.both,
      _ => MessageDeliveryMethod.sms,
    };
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
      final paymentId = '${data['paymentId'] ?? ''}';
      if (mounted) {
        final channelNote = switch (chosenChannel) {
          MessageDeliveryMethod.sms => 'Confirmation SMS queued.',
          MessageDeliveryMethod.whatsapp =>
            'WhatsApp receipt ready (0 SMS credits).',
          MessageDeliveryMethod.both =>
            'Confirmation SMS queued and WhatsApp receipt ready.',
        };
        setState(() => message = data['alreadyRecorded'] == true
            ? 'This payment had already been saved. It was not counted '
                'twice. Receipt $paymentId.'
            : 'Payment saved. Receipt $paymentId. $channelNote');
      }
      if (mounted &&
          data['alreadyRecorded'] != true &&
          (chosenChannel == MessageDeliveryMethod.whatsapp ||
              chosenChannel == MessageDeliveryMethod.both)) {
        await shareBookingOnWhatsApp(
          context,
          tripId: widget.tripId,
          bookingId: widget.bookingId,
          kind: 'payment_received',
          paymentId: paymentId,
          title: 'Send receipt on WhatsApp',
        );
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
    return CorbelBackdrop(
      child: PopScope(
        canPop: !busy,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const BarTitle('Booking & payments'),
            actions: [
              IconButton(
                onPressed: busy || loading
                    ? null
                    : storageReady
                        ? load
                        : initialize,
                icon: const Icon(Icons.refresh_rounded),
                tooltip: 'Refresh history',
              ),
            ],
          ),
          body: loading
              ? const Center(child: CircularProgressIndicator())
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 36),
                      children: [
                        if (data != null) ...[
                          // Royal Blue passenger & financial summary hero card
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              gradient: const LinearGradient(
                                colors: [
                                  AnrColors.navy,
                                  AnrColors.ocean,
                                  Color(0xFF1A5CB8),
                                ],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              border:
                                  Border.all(color: const Color(0x4438BDF8)),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x2E0A2240),
                                  blurRadius: 22,
                                  offset: Offset(0, 10),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            data.passengerName,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 21,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: -0.3,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${formatLocalSriLankanPhone(data.phone)} · Ref #${data.shortRef}',
                                            style: const TextStyle(
                                              color: AnrColors.tileSky,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    StatusPill(
                                      bookingStatusLabel(data.status),
                                      good: data.isConfirmed,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    for (final s in data.seats)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 9, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: const Color(0x28FFFFFF),
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        child: Text(
                                          'Seat ${s.toString().padLeft(2, '0')}',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                if (data.boardingSummary != null ||
                                    data.dropOffPoint != null) ...[
                                  const SizedBox(height: 10),
                                  if (data.boardingSummary != null)
                                    Text(
                                      data.boardingSummary!,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  if (data.dropOffPoint != null)
                                    Text(
                                      'Drop-off: ${data.dropOffPoint}',
                                      style: const TextStyle(
                                        color: Color(0xD8FFFFFF),
                                        fontSize: 12,
                                      ),
                                    ),
                                ],
                                if (data.notes != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      'Notes: ${data.notes}',
                                      style: const TextStyle(
                                        color: Color(0xC8FFFFFF),
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                if (data.hasCancelledSeats)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      'Released seats: ${data.cancelledSeats.join(', ')}',
                                      style: const TextStyle(
                                        color: Color(0xFFFDE68A),
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                const SizedBox(height: 14),
                                // 3-column financial summary bar
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: const Color(0x1EFFFFFF),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                        color: const Color(0x30FFFFFF)),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            const Text('Total',
                                                style: TextStyle(
                                                    color: AnrColors.tileSky,
                                                    fontSize: 11,
                                                    fontWeight:
                                                        FontWeight.w700)),
                                            FittedBox(
                                              fit: BoxFit.scaleDown,
                                              alignment: Alignment.centerLeft,
                                              child: Text(
                                                formatMoney(data.totalMinor),
                                                style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 15,
                                                    fontWeight:
                                                        FontWeight.w800),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const Padding(
                                        padding:
                                            EdgeInsets.symmetric(horizontal: 8),
                                        child: SizedBox(
                                            width: 1,
                                            height: 28,
                                            child: ColoredBox(
                                                color: Color(0x33FFFFFF))),
                                      ),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            const Text('Received',
                                                style: TextStyle(
                                                    color: AnrColors.tileSky,
                                                    fontSize: 11,
                                                    fontWeight:
                                                        FontWeight.w700)),
                                            FittedBox(
                                              fit: BoxFit.scaleDown,
                                              alignment: Alignment.centerLeft,
                                              child: Text(
                                                formatMoney(data.paidMinor),
                                                style: const TextStyle(
                                                    color: Color(0xFF86EFAC),
                                                    fontSize: 15,
                                                    fontWeight:
                                                        FontWeight.w800),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const Padding(
                                        padding:
                                            EdgeInsets.symmetric(horizontal: 8),
                                        child: SizedBox(
                                            width: 1,
                                            height: 28,
                                            child: ColoredBox(
                                                color: Color(0x33FFFFFF))),
                                      ),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              data.isConfirmed
                                                  ? 'Balance due'
                                                  : 'Status',
                                              style: const TextStyle(
                                                  color: AnrColors.tileSky,
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700),
                                            ),
                                            FittedBox(
                                              fit: BoxFit.scaleDown,
                                              alignment: Alignment.centerLeft,
                                              child: Text(
                                                data.isConfirmed
                                                    ? formatMoney(
                                                        data.balanceMinor)
                                                    : 'Cancelled',
                                                style: TextStyle(
                                                  color: data.isConfirmed &&
                                                          data.balanceMinor > 0
                                                      ? const Color(0xFFFDE68A)
                                                      : const Color(0xFF86EFAC),
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          // Equal-width quick actions bar
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => TicketScreen(
                                        tripId: widget.tripId,
                                        bookingId: widget.bookingId,
                                      ),
                                    ),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 42),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8),
                                  ),
                                  icon: const Icon(
                                      Icons.confirmation_number_outlined,
                                      size: 16),
                                  label: const Text('Ticket',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => BookingHistoryScreen(
                                        tripId: widget.tripId,
                                        bookingId: widget.bookingId,
                                      ),
                                    ),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 42),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8),
                                  ),
                                  icon: const Icon(Icons.history, size: 16),
                                  label: const Text('History',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                ),
                              ),
                              if (canSendWhatsApp(StaffAccess.of(context))) ...[
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: busy
                                        ? null
                                        : () => shareBookingOnWhatsApp(
                                              context,
                                              tripId: widget.tripId,
                                              bookingId: widget.bookingId,
                                              kind: payments.isNotEmpty
                                                  ? 'payment_received'
                                                  : 'auto',
                                              paymentId: payments.isNotEmpty
                                                  ? payments.first.id
                                                  : null,
                                              title: payments.isNotEmpty
                                                  ? 'Send receipt on WhatsApp'
                                                  : 'Send booking on WhatsApp',
                                            ),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFF15803D),
                                      side: const BorderSide(
                                          color: Color(0x5515803D)),
                                      minimumSize: const Size(0, 42),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8),
                                    ),
                                    icon: const Icon(Icons.chat_outlined,
                                        size: 16),
                                    label: const Text('WhatsApp',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          // Refund block (if cancelled or partial seat cancellation refund due)
                          if (data.isCancelled || data.refundDueMinor > 0) ...[
                            const SizedBox(height: 14),
                            CorbelGlassPane(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (data.isCancelled)
                                    Text(
                                      'Cancelled ${formatTimestamp(data.cancelledAt)} · '
                                      'Reason: ${data.cancellationReason ?? 'not recorded'}',
                                      style: const TextStyle(
                                          fontSize: 12.5,
                                          color: AnrColors.muted),
                                    )
                                  else
                                    const Text(
                                      'Refund due on cancelled seats',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: AnrColors.navy,
                                      ),
                                    ),
                                  const SizedBox(height: 8),
                                  RefundSummaryCard(booking: data),
                                  const SizedBox(height: 10),
                                  if (data.refundPending) ...[
                                    RefundActionButtons(
                                      enabled: !busy &&
                                          pending == null &&
                                          refundDenied == null,
                                      onPart: () =>
                                          openRefund(RefundAction.part),
                                      onFullBalance: () =>
                                          openRefund(RefundAction.fullBalance),
                                    ),
                                    if (refundDenied != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 6),
                                        child: Text('Refunds: $refundDenied',
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w600)),
                                      ),
                                  ],
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: TextButton.icon(
                                      onPressed: busy || pending != null
                                          ? null
                                          : () => openRefund(null),
                                      icon: const Icon(Icons.history),
                                      label: const Text('Refund history'),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 14),
                          // Record payment card
                          CorbelGlassPane(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Text(
                                  'Record payment received',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: AnrColors.navy,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                const Text(
                                  'Record cash or bank money you have already received.',
                                  style: TextStyle(
                                      fontSize: 12.5, color: AnrColors.muted),
                                ),
                                if (blocked != null && pending == null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 10),
                                    child: Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: AnrColors.tileIce,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        blocked,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: AnrColors.ocean,
                                        ),
                                      ),
                                    ),
                                  ),
                                if (pending != null) ...[
                                  const SizedBox(height: 12),
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: AnrColors.downSoft,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      'Unconfirmed: '
                                      '${formatMoney(pending!['amountMinor'] as int)} by '
                                      '${methodLabel(pending!['method']).toLowerCase()}. '
                                      'Press "Retry same payment" to check it safely.',
                                      style: TextStyle(
                                          color: colors.error,
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ],
                                if (canRecord || pending != null) ...[
                                  const SizedBox(height: 14),
                                  LayoutBuilder(builder: (context, box) {
                                    final balance = data.balanceMinor;
                                    final field = Semantics(
                                      container: true,
                                      child: TextField(
                                        controller: amount,
                                        enabled: !frozen,
                                        keyboardType: const TextInputType
                                            .numberWithOptions(decimal: true),
                                        decoration: const InputDecoration(
                                          labelText: 'Amount received (Rs.)',
                                          hintText: '500.00',
                                          filled: true,
                                          fillColor: Colors.white,
                                        ),
                                      ),
                                    );
                                    final shortcut = OutlinedButton.icon(
                                      onPressed: frozen || balance <= 0
                                          ? null
                                          : () => setState(() {
                                                amount.text =
                                                    '${balance ~/ 100}.'
                                                    '${(balance % 100).toString().padLeft(2, '0')}';
                                                fullBalanceFilled = balance;
                                              }),
                                      icon: const Icon(Icons.done_all, size: 17),
                                      label: Text(
                                          'Full balance — ${formatMoney(balance)}'),
                                    );
                                    return box.maxWidth >= 520
                                        ? Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Expanded(child: field),
                                              const SizedBox(width: 10),
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 4),
                                                child: shortcut,
                                              ),
                                            ],
                                          )
                                        : Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              field,
                                              const SizedBox(height: 8),
                                              shortcut,
                                            ],
                                          );
                                  }),
                                  const SizedBox(height: 12),
                                  DropdownButtonFormField<String>(
                                    initialValue: method,
                                    items: const [
                                      DropdownMenuItem(
                                          value: 'cash', child: Text('Cash')),
                                      DropdownMenuItem(
                                          value: 'bank',
                                          child: Text('Bank transfer')),
                                    ],
                                    onChanged: frozen
                                        ? null
                                        : (v) => setState(
                                            () => method = v ?? 'cash'),
                                    decoration: const InputDecoration(
                                      labelText: 'Method',
                                      filled: true,
                                      fillColor: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  TextField(
                                    controller: reference,
                                    enabled: !frozen,
                                    maxLength: 100,
                                    decoration: InputDecoration(
                                      labelText: method == 'bank'
                                          ? 'Bank reference (required)'
                                          : 'Reference (optional)',
                                      filled: true,
                                      fillColor: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  DeliveryMethodSelector(
                                    value: deliveryMethod,
                                    enabled: !frozen,
                                    label: 'Send receipt via',
                                    onChanged: (v) =>
                                        setState(() => deliveryMethod = v),
                                  ),
                                  const SizedBox(height: 14),
                                  FilledButton.icon(
                                    onPressed:
                                        busy || !storageReady ? null : submit,
                                    style: FilledButton.styleFrom(
                                      backgroundColor: AnrColors.blue,
                                      foregroundColor: Colors.white,
                                      minimumSize: const Size.fromHeight(48),
                                    ),
                                    icon: const Icon(Icons.payments_outlined),
                                    label: Text(busy
                                        ? 'Recording…'
                                        : pending != null
                                            ? 'Retry same payment'
                                            : 'Record payment received'),
                                  ),
                                ],
                                if (message != null) ...[
                                  const SizedBox(height: 12),
                                  Semantics(
                                    liveRegion: true,
                                    child: Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: AnrColors.upSoft,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        message!,
                                        style: const TextStyle(
                                          color: AnrColors.up,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                                if (error != null) ...[
                                  const SizedBox(height: 12),
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: AnrColors.downSoft,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      error!,
                                      style: TextStyle(
                                          color: colors.error,
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Payment history (${payments.length})',
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: AnrColors.navy,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (payments.isEmpty)
                            const CorbelGlassPane(
                              padding: EdgeInsets.all(16),
                              child: Text('No payments recorded yet.',
                                  style: TextStyle(color: AnrColors.muted)),
                            ),
                          for (final doc in payments)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: CorbelGlassPane(
                                color: Colors.white,
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '${formatMoney(doc.data()['amountMinor'] as int)} · ${methodLabel(doc.data()['method'])}',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 15.5,
                                              color: AnrColors.navy,
                                            ),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: AnrColors.upSoft,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            'Bal ${formatMoney((doc.data()['balanceMinorAfter'] as int?) ?? 0)}',
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: AnrColors.up,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${formatTimestamp(doc.data()['recordedAt'])} (Sri Lankan time)',
                                      style: const TextStyle(
                                          fontSize: 12, color: AnrColors.muted),
                                    ),
                                    if ((doc.data()['reference'] as String?)
                                            ?.isNotEmpty ==
                                        true)
                                      Text(
                                        'Ref: ${doc.data()['reference']}',
                                        style: const TextStyle(fontSize: 12.5),
                                      ),
                                    Text(
                                      'Receipt ${doc.id}',
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          color: AnrColors.faint),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          const SizedBox(height: 12),
                          BookingMessages(
                            tripId: widget.tripId,
                            bookingId: widget.bookingId,
                          ),
                          const SizedBox(height: 12),
                          CustomerLinkCard(
                            tripId: widget.tripId,
                            bookingId: widget.bookingId,
                          ),
                        ] else if (error != null)
                          CorbelGlassPane(
                            color: AnrColors.downSoft,
                            padding: const EdgeInsets.all(16),
                            child: Text(error!,
                                style: TextStyle(color: colors.error)),
                          ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
