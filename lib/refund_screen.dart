import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'common/anr_theme.dart';
import 'common/app_environment.dart';
import 'common/format.dart';
import 'messages/whatsapp_share.dart';
import 'models/booking.dart';
import 'staff/staff_access.dart';
import 'common/server.dart';

enum RefundAction { part, fullBalance }

/// Refund details for a cancelled booking: entitlement, instalments returned
/// so far, and the "Return part" / "Return full balance" actions.
///
/// Recording only notes money already returned outside the app. Each
/// instalment is sent with a stable request ID that is saved in browser
/// storage first, so an unknown result can be retried without risk of
/// recording it twice.
class RefundScreen extends StatefulWidget {
  const RefundScreen({
    super.key, required this.tripId, required this.bookingId,
    this.initialAction,
  });
  final String tripId;
  final String bookingId;

  /// Opens the refund dialog straight away (from the booking details).
  final RefundAction? initialAction;

  @override
  State<RefundScreen> createState() => _RefundScreenState();
}

class _RefundScreenState extends State<RefundScreen> {
  final prefs = SharedPreferencesAsync();
  late final String uid;
  late final String storageKey;
  late final String legacyStorageKey;
  bool loading = true;
  bool busy = false;
  bool storageReady = false;
  String? error;
  String? message;
  Booking? booking;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> refunds = [];

  /// The exact unconfirmed request, and the storage key it was saved under.
  Map<String, dynamic>? pending;
  String? pendingKey;

  DocumentReference<Map<String, dynamic>> get bookingRef =>
      FirebaseFirestore.instance.collection('trips').doc(widget.tripId)
          .collection('bookings').doc(widget.bookingId);

  @override
  void initState() {
    super.initState();
    uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    storageKey = 'anr_pending_refund_v2_demo_${uid}_'
        '${widget.tripId}_${widget.bookingId}';
    // Saved by the earlier single-full-refund version of this screen.
    legacyStorageKey = 'anr_pending_refund_v1_demo_${uid}_'
        '${widget.tripId}_${widget.bookingId}';
    initialize();
  }

  bool validPending(Map<String, dynamic> d, {required bool legacy}) =>
      d['tripId'] == widget.tripId && d['bookingId'] == widget.bookingId &&
      d['confirmedReturned'] == true &&
      (d['method'] == 'cash' || d['method'] == 'bank') &&
      d['reference'] is String &&
      (legacy
          ? d['expectedRefundMinor'] is int
          : d['requestId'] is String && d['amountMinor'] is int &&
              d['expectedRefundedMinor'] is int &&
              (d['kind'] == 'part' || d['kind'] == 'full_balance'));

  Future<void> initialize() async {
    try {
      if (!operationsEnabled || uid.isEmpty) throw StateError('Please sign in.');
      for (final (key, legacy) in [(storageKey, false),
          (legacyStorageKey, true)]) {
        final saved = await prefs.getString(key);
        if (saved == null) continue;
        final data = Map<String, dynamic>.from(jsonDecode(saved) as Map);
        if (!validPending(data, legacy: legacy)) {
          throw StateError('Invalid pending refund.');
        }
        pending = data;
        pendingKey = key;
        break;
      }
      storageReady = true;
      await load();
      if (mounted && widget.initialAction != null && pending == null &&
          booking != null && blockedReason(booking!) == null) {
        WidgetsBinding.instance.addPostFrameCallback(
            (_) => startRefund(widget.initialAction!));
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          error = 'Could not restore refund state. Reopen this screen before '
              'recording anything. Do not return the money twice.';
        });
      }
    }
  }

  Future<void> load() async {
    if (!mounted) return;
    setState(() { loading = true; error = null; });
    try {
      const source = GetOptions(source: Source.server);
      final data = Booking.fromSnapshot(await bookingRef.get(source));
      final history = await bookingRef.collection('refunds').get(source);
      if (!mounted) return;
      setState(() {
        booking = data;
        refunds = history.docs.toList()..sort((a, b) {
          final at = a.data()['recordedAt'] as Timestamp?;
          final bt = b.data()['recordedAt'] as Timestamp?;
          // Newest first; entries still awaiting a server time go on top.
          return (bt?.millisecondsSinceEpoch ?? 1 << 62)
              .compareTo(at?.millisecondsSinceEpoch ?? 1 << 62);
        });
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          booking = null;
          error = 'Could not load refund history. Check the connection, then '
              'refresh.';
        });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> clearPending() async {
    final key = pendingKey;
    pending = null;
    pendingKey = null;
    if (key != null) await prefs.remove(key);
  }

  /// Why new refunds cannot be recorded now, or null when they can.
  String? blockedReason(Booking b) {
    if (!operationsEnabled) return 'Refunds cannot be recorded in this version.';
    final denied = StaffAccess.read(context).deny(StaffAccess.recordRefunds);
    if (denied != null) return denied;
    if (!storageReady) return 'Reopen this screen before recording refunds.';
    if (pending != null) {
      return 'An earlier refund record is not confirmed yet. Retry it first.';
    }
    // Cancelled bookings, or money due back on cancelled seats.
    if (!b.isCancelled && b.refundDueMinor <= 0) {
      return 'Refunds apply to cancelled bookings or cancelled seats. Cancel '
          'the booking (or the seats) first if the passenger is not '
          'travelling.';
    }
    return switch (b.refundStatus) {
      'refunded' => 'The full refund has been returned and recorded.',
      'pending' || 'partially_refunded'
          when b.inThisEnvironment && b.refundOutstandingMinor > 0 => null,
      'pending' || 'partially_refunded' =>
        'This refund record is inconsistent. Report it.',
      _ => 'No refund is required: nothing was received before '
          'cancellation.',
    };
  }

  Future<void> startRefund(RefundAction action) async {
    final b = booking;
    if (b == null || busy || blockedReason(b) != null) return;
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      setState(() => error = 'Your login changed. Reopen this screen.');
      return;
    }
    final entry = await showDialog<RefundEntry>(
      context: context,
      barrierDismissible: false,
      builder: (_) => RefundDialog(
        action: action,
        passengerName: b.passengerName,
        refundedMinor: b.refundedMinor,
        remainingMinor: b.refundOutstandingMinor,
      ),
    );
    if (entry == null || !mounted) return;
    pending = {
      'tripId': widget.tripId, 'bookingId': widget.bookingId,
      'requestId': FirebaseFirestore.instance.collection('_').doc().id,
      'amountMinor': entry.amountMinor,
      // The total returned that staff just reviewed; the server refuses the
      // request if another refund was recorded in the meantime.
      'expectedRefundedMinor': b.refundedMinor,
      'kind': entry.amountMinor == b.refundOutstandingMinor &&
              action == RefundAction.fullBalance
          ? 'full_balance' : 'part',
      'method': entry.method, 'reference': entry.reference,
      'confirmedReturned': true,
    };
    pendingKey = storageKey;
    await send();
  }

  /// Sends [pending] — a new request or a retry of the exact same one.
  Future<void> send() async {
    final request = pending;
    if (busy || request == null) return;
    setState(() { busy = true; error = null; message = null; });
    try {
      // Save the exact request BEFORE calling the server.
      await prefs.setString(pendingKey ?? storageKey, jsonEncode(request));
      final result = await serverAction('recordRefund').call(request);
      final data = Map<String, dynamic>.from(result.data as Map);
      await clearPending();
      if (!mounted) return;
      await load();
      final amount = (data['amountMinor'] as num?)?.toInt() ?? 0;
      if (mounted) {
        setState(() => message = data['alreadyRecorded'] == true
            ? 'This refund of ${formatMoney(amount)} had already been '
                'recorded. It was not recorded twice.'
            : 'Recorded ${formatMoney(amount)} returned. '
                '${booking?.refundSummary ?? ''}');
      }
    } on FirebaseFunctionsException catch (e) {
      // Explicit rejections mean nothing was recorded; unknown outcomes keep
      // the exact request for a safe retry.
      final rejected = {
        'invalid-argument', 'failed-precondition', 'already-exists',
        'permission-denied', 'unauthenticated', 'not-found',
      }.contains(e.code);
      if (rejected) {
        try {
          await clearPending();
        } catch (_) {
          // Keep the frozen request if local cleanup failed.
        }
      }
      if (!mounted) return;
      await load();
      if (mounted) {
        setState(() => error = rejected
            ? 'Not recorded: ${e.message ?? 'rejected by the server'} '
                '(${e.code})'
            : 'Result unknown. Press "Retry same refund record" to check '
                'it safely. Do not return the money again. (${e.code})');
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Result unknown. Press "Retry same refund '
            'record" to check it safely. Do not return the money again.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = booking;
    StaffAccess.of(context); // rebuild when permissions change
    final blocked = b == null ? 'Booking not loaded.' : blockedReason(b);
    final colors = Theme.of(context).colorScheme;
    final p = pending;
    return PopScope(
      canPop: !busy,
      child: CorbelBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const BarTitle('Refund'),
            actions: [
              IconButton(
                onPressed: busy || loading
                    ? null
                    : storageReady
                        ? load
                        : initialize,
                icon: const Icon(Icons.refresh),
                tooltip: 'Refresh refund',
              ),
            ],
          ),
          body: loading && b == null
              ? const Center(child: CircularProgressIndicator())
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 700),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
                      children: [
                        if (b != null) ...[
                          // Royal Blue Passenger & Refund Hero Card
                          Container(
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [AnrColors.ocean, AnrColors.blue],
                              ),
                              borderRadius: BorderRadius.circular(22),
                              boxShadow: [
                                BoxShadow(
                                  color: AnrColors.ocean.withValues(alpha: 0.22),
                                  blurRadius: 20,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            padding: const EdgeInsets.all(18),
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
                                            b.passengerName,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 20,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: -0.3,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            'Ref ${b.shortRef} · ${b.phone}',
                                            style: TextStyle(
                                              color: Colors.white
                                                  .withValues(alpha: 0.85),
                                              fontSize: 13,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 5),
                                      decoration: BoxDecoration(
                                        color:
                                            Colors.white.withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(999),
                                        border: Border.all(
                                          color: Colors.white
                                              .withValues(alpha: 0.25),
                                        ),
                                      ),
                                      child: Text(
                                        bookingStatusLabel(b.status),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    _heroSeatBadge(
                                      b.isCancelled
                                          ? 'Original seats: ${b.seats.join(', ')}'
                                          : 'Active seats: ${b.seats.join(', ')}',
                                    ),
                                    if (b.hasCancelledSeats)
                                      _heroSeatBadge(
                                        'Cancelled: ${b.cancelledSeats.join(', ')}',
                                      ),
                                  ],
                                ),
                                if (b.isCancelled) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    'Cancelled ${formatTimestamp(b.cancelledAt)}'
                                    ' · Reason: ${b.cancellationReason ?? 'not recorded'}',
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.82),
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          RefundSummaryCard(booking: b),
                          const SizedBox(height: 10),
                          CorbelGlassPane(
                            radius: 18,
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(Icons.info_outline,
                                        size: 18, color: AnrColors.blue),
                                    const SizedBox(width: 8),
                                    const Expanded(
                                      child: Text(
                                        'Cancellation already released the seats. '
                                        'They may now belong to another passenger. '
                                        'Recording a refund does not change any seats.',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: AnrColors.muted,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (canSendWhatsApp(StaffAccess.of(context))) ...[
                                  const SizedBox(height: 12),
                                  SizedBox(
                                    width: double.infinity,
                                    child: OutlinedButton.icon(
                                      onPressed: busy
                                          ? null
                                          : () => shareBookingOnWhatsApp(
                                                context,
                                                tripId: widget.tripId,
                                                bookingId: widget.bookingId,
                                                kind: refunds.isNotEmpty
                                                    ? 'refund_recorded'
                                                    : 'auto',
                                                title:
                                                    'Send refund update on WhatsApp',
                                              ),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor:
                                            const Color(0xFF15803D),
                                        side: const BorderSide(
                                            color: Color(0xFFBBF7D0)),
                                        backgroundColor:
                                            const Color(0xFFF0FDF4),
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 12),
                                      ),
                                      icon: const Icon(Icons.chat_outlined,
                                          size: 18),
                                      label: Text(refunds.isNotEmpty
                                          ? 'Send refund notice on WhatsApp'
                                          : 'Send cancellation on WhatsApp'),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                        if (p != null) ...[
                          const SizedBox(height: 12),
                          CorbelGlassPane(
                            radius: 18,
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    'Unconfirmed refund record: '
                                    '${formatMoney(((p['amountMinor'] ?? p['expectedRefundMinor']) as int))} by '
                                    '${methodLabel(p['method']).toLowerCase()}. Press '
                                    '"Retry same refund record" to check it safely. '
                                    'Do not return the money again.',
                                    style: TextStyle(
                                      color: colors.error,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                FilledButton.icon(
                                  onPressed:
                                      busy || !storageReady ? null : send,
                                  icon: const Icon(Icons.sync),
                                  label: Text(busy
                                      ? 'Checking…'
                                      : 'Retry same refund record'),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (b != null && p == null) ...[
                          const SizedBox(height: 12),
                          CorbelGlassPane(
                            radius: 18,
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Record money returned',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: AnrColors.ink,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                RefundActionButtons(
                                  enabled: blocked == null && !busy,
                                  onPart: () => startRefund(RefundAction.part),
                                  onFullBalance: () =>
                                      startRefund(RefundAction.fullBalance),
                                ),
                                if (blocked != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 10),
                                    child: Text(
                                      'Recording not available: $blocked',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13,
                                        color: AnrColors.muted,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                        if (busy && p != null)
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: LinearProgressIndicator(),
                          ),
                        if (message != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDCFCE7),
                              borderRadius: BorderRadius.circular(14),
                              border:
                                  Border.all(color: const Color(0xFF86EFAC)),
                            ),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                message!,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF166534),
                                ),
                              ),
                            ),
                          ),
                        ],
                        if (error != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: AnrColors.downSoft,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: AnrColors.down.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                error!,
                                style: TextStyle(
                                  color: colors.error,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 22),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Text(
                            'Refunds returned (${refunds.length})',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AnrColors.ink,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (refunds.isEmpty && b != null)
                          const CorbelGlassPane(
                            radius: 18,
                            padding: EdgeInsets.all(16),
                            child: Text(
                              'No refund has been recorded yet.',
                              style: TextStyle(color: AnrColors.muted),
                            ),
                          ),
                        for (final doc in refunds) refundEntryCard(doc),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _heroSeatBadge(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      );

  Widget refundEntryCard(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data();
    final reference = d['reference'] as String?;
    final remaining = d['remainingMinorAfter'] as int?;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: CorbelGlassPane(
        radius: 18,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${formatMoney(d['amountMinor'] as int)} returned',
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: AnrColors.ink,
                    ),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: AnrColors.cyanSoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    methodLabel(d['method']),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AnrColors.ocean,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              [
                '${formatTimestamp(d['recordedAt'])} (Sri Lankan time)',
                'Reference: ${reference?.isNotEmpty == true ? reference : '—'}',
                'Recorded by: ${d['recordedByName'] ?? d['recordedBy']}',
                if (remaining != null)
                  'Still to return after this: ${formatMoney(remaining)}',
                if (doc.id == 'full_refund') 'Full refund (earlier record)',
              ].join('\n'),
              style: const TextStyle(
                fontSize: 12.5,
                color: AnrColors.muted,
                height: 1.45,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Received / entitlement / returned / remaining / status, for a booking.
class RefundSummaryCard extends StatelessWidget {
  const RefundSummaryCard({super.key, required this.booking});
  final Booking booking;

  @override
  Widget build(BuildContext context) {
    final b = booking;
    final colors = Theme.of(context).colorScheme;
    Widget row(String label, String value, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: strong ? 14.5 : 13.5,
                  fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                  color: strong ? AnrColors.ink : AnrColors.muted,
                ),
              ),
            ),
            Text(
              value,
              style: TextStyle(
                fontSize: strong ? 15.5 : 14,
                fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
                color: strong && b.refundPending
                    ? colors.error
                    : AnrColors.ink,
              ),
            ),
          ]),
        );
    return CorbelGlassPane(
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        row('Originally received', formatMoney(b.paidMinor)),
        row('Full refund entitlement (no fee)', formatMoney(b.refundDueMinor)),
        row('Returned so far', formatMoney(b.refundedMinor)),
        const Divider(height: 16),
        row('Remaining refund due', formatMoney(b.refundOutstandingMinor),
            strong: true),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: b.refundPending
                ? AnrColors.downSoft
                : const Color(0xFFDCFCE7),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            refundStatusLabel(b.refundStatus),
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: b.refundPending
                  ? colors.error
                  : const Color(0xFF166534),
            ),
          ),
        ),
      ]),
    );
  }
}

/// The two compact refund shortcuts. They only open the review dialog;
/// nothing is recorded until it is confirmed there.
class RefundActionButtons extends StatelessWidget {
  const RefundActionButtons({
    super.key, required this.enabled, required this.onPart,
    required this.onFullBalance,
  });
  final bool enabled;
  final VoidCallback onPart;
  final VoidCallback onFullBalance;

  @override
  Widget build(BuildContext context) {
    return Wrap(spacing: 8, runSpacing: 8, children: [
      OutlinedButton.icon(
        onPressed: enabled ? onPart : null,
        icon: const Icon(Icons.call_split),
        label: const Text('Return part'),
      ),
      FilledButton.icon(
        onPressed: enabled ? onFullBalance : null,
        icon: const Icon(Icons.currency_exchange),
        label: const Text('Return full balance'),
      ),
    ]);
  }
}

/// What staff confirmed in the dialog.
class RefundEntry {
  const RefundEntry(this.amountMinor, this.method, this.reference);
  final int amountMinor;
  final String method;
  final String reference;
}

/// Amount, method, reference and an explicit "already returned" confirmation.
class RefundDialog extends StatefulWidget {
  const RefundDialog({
    super.key, required this.action, required this.passengerName,
    required this.refundedMinor, required this.remainingMinor,
  });
  final RefundAction action;
  final String passengerName;
  final int refundedMinor;
  final int remainingMinor;

  @override
  State<RefundDialog> createState() => _RefundDialogState();
}

class _RefundDialogState extends State<RefundDialog> {
  late final amount = TextEditingController(
      text: widget.action == RefundAction.fullBalance
          ? '${widget.remainingMinor ~/ 100}.'
              '${(widget.remainingMinor % 100).toString().padLeft(2, '0')}'
          : '');
  final reference = TextEditingController();
  String method = 'cash';
  bool confirmed = false;

  @override
  void dispose() {
    amount.dispose();
    reference.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final minor = parseRupees(amount.text);
    final amountError = amount.text.trim().isEmpty
        ? null
        : minor == null
            ? 'Use numbers only, at most two decimal places, no commas.'
            : minor <= 0
                ? 'Enter an amount above zero.'
                : minor > widget.remainingMinor
                    ? 'No more than ${formatMoney(widget.remainingMinor)}.'
                    : null;
    final bankMissing = method == 'bank' && reference.text.trim().isEmpty;
    final valid = minor != null && amountError == null && !bankMissing;
    final ready = valid && confirmed;
    final full = widget.action == RefundAction.fullBalance;
    return AlertDialog(
      title: Text(full ? 'Return the full remaining balance'
          : 'Return part of the refund'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Passenger: ${widget.passengerName}'),
              Text('Already returned: ${formatMoney(widget.refundedMinor)}'),
              Text('Remaining refund due: '
                  '${formatMoney(widget.remainingMinor)}',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              TextField(
                controller: amount,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Amount returned (Rs.)',
                  hintText: 'e.g. 1000 or 1000.50',
                  errorText: amountError,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'cash', label: Text('Cash'),
                      icon: Icon(Icons.payments_outlined)),
                  ButtonSegment(value: 'bank', label: Text('Bank'),
                      icon: Icon(Icons.account_balance_outlined)),
                ],
                selected: {method},
                onSelectionChanged: (s) => setState(() => method = s.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reference,
                maxLength: 100,
                decoration: InputDecoration(
                  labelText: method == 'bank'
                      ? 'Bank reference (required)'
                      : 'Reference (optional)',
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: confirmed,
                onChanged: (v) => setState(() => confirmed = v ?? false),
                title: const Text('I have already returned this money to the '
                    'passenger outside the app.'),
              ),
              if (valid)
                Semantics(
                  liveRegion: true,
                  child: Text('Will record ${formatMoney(minor)} returned by '
                      '${methodLabel(method).toLowerCase()}. Still to return '
                      'after this: '
                      '${formatMoney(widget.remainingMinor - minor)}.',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              const SizedBox(height: 4),
              const Text('This app does not send money. It only records it.'),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: !ready ? null : () => Navigator.pop(context,
              RefundEntry(minor, method, reference.text.trim())),
          child: Text(valid ? 'Record ${formatMoney(minor)} returned'
              : 'Record refund'),
        ),
      ],
    );
  }
}
