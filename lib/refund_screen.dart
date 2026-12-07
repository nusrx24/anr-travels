import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'common/format.dart';
import 'models/booking.dart';

class RefundScreen extends StatefulWidget {
  const RefundScreen({
    super.key, required this.tripId, required this.bookingId,
  });
  final String tripId;
  final String bookingId;

  @override
  State<RefundScreen> createState() => _RefundScreenState();
}

class _RefundScreenState extends State<RefundScreen> {
  static const localTest = bool.fromEnvironment('USE_FIREBASE_EMULATORS');
  final prefs = SharedPreferencesAsync();
  final reference = TextEditingController();
  late final String uid;
  late final String storageKey;
  bool loading = true;
  bool busy = false;
  bool storageReady = false;
  String method = 'cash';
  String? error;
  String? message;
  Booking? booking;
  Map<String, dynamic>? pending;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> refunds = [];

  DocumentReference<Map<String, dynamic>> get bookingRef =>
      FirebaseFirestore.instance.collection('trips').doc(widget.tripId)
          .collection('bookings').doc(widget.bookingId);

  @override
  void initState() {
    super.initState();
    uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    storageKey = 'anr_pending_refund_v1_demo_${uid}_'
        '${widget.tripId}_${widget.bookingId}';
    initialize();
  }

  @override
  void dispose() {
    reference.dispose();
    super.dispose();
  }

  Future<void> initialize() async {
    try {
      if (!localTest || uid.isEmpty) throw StateError('Use local owner login.');
      final saved = await prefs.getString(storageKey);
      if (saved != null) {
        final data = Map<String, dynamic>.from(jsonDecode(saved) as Map);
        if (data['tripId'] != widget.tripId ||
            data['bookingId'] != widget.bookingId ||
            data['expectedRefundMinor'] is! int ||
            data['confirmedReturned'] != true ||
            (data['method'] != 'cash' && data['method'] != 'bank') ||
            data['reference'] is! String) {
          throw StateError('Invalid pending refund.');
        }
        pending = data;
        method = data['method'] as String;
        reference.text = data['reference'] as String;
      }
      storageReady = true;
      await load();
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
        refunds = history.docs;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          booking = null;
          error = 'Could not load refund history. Check emulators and updated '
              'Firestore rules, then refresh.';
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
    if (busy || !localTest || !storageReady || booking == null) return;
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      setState(() => error = 'Your login changed. Reopen this screen.');
      return;
    }
    if (pending == null) {
      if (method == 'bank' && reference.text.trim().isEmpty) {
        setState(() => error = 'Enter the bank refund reference.');
        return;
      }
      final due = booking!.refundDueMinor;
      if (!booking!.refundPending || due <= 0) {
        return;
      }
      setState(() { busy = true; error = null; });
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Have you returned the money?'),
          content: Text('Record that you already returned ${formatMoney(due)} '
              'by ${methodLabel(method).toLowerCase()} to '
              '${booking!.passengerName}.\n\n'
              'This does not send money. Confirm only after the full amount '
              'has actually been returned.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false),
                child: const Text('Not yet')),
            FilledButton(onPressed: () => Navigator.pop(context, true),
                child: const Text('Yes, record full refund')),
          ],
        ),
      );
      if (!mounted) return;
      if (accepted != true) {
        setState(() => busy = false);
        return;
      }
      pending = {
        'tripId': widget.tripId, 'bookingId': widget.bookingId,
        'expectedRefundMinor': due, 'method': method,
        'reference': reference.text.trim(), 'confirmedReturned': true,
      };
    }
    setState(() { busy = true; error = null; message = null; });
    try {
      await prefs.setString(storageKey, jsonEncode(pending));
      final result = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('recordRefund', options: HttpsCallableOptions(
            timeout: const Duration(seconds: 70),
          )).call(pending);
      final data = Map<String, dynamic>.from(result.data as Map);
      await clearPending();
      if (!mounted) return;
      await load();
      if (mounted) {
        setState(() => message = data['alreadyRecorded'] == true
            ? 'This refund had already been recorded. It was not recorded '
                'twice.'
            : 'Full refund recorded. Original payment history is preserved.');
      }
    } on FirebaseFunctionsException catch (e) {
      final rejected = {
        'invalid-argument', 'failed-precondition', 'already-exists',
        'permission-denied', 'unauthenticated', 'not-found',
      }.contains(e.code);
      if (rejected) {
        try { await clearPending(); } catch (_) {
          // Preserve the frozen request if local cleanup failed.
        }
      }
      if (!mounted) return;
      await load();
      if (mounted) {
        setState(() => error = pending != null ?
            'Result unknown. Retry the same refund record. Do not return '
                'money again. (${e.code})' :
            '${e.message ?? 'Refund not recorded'} (${e.code}). '
                'Check refund history before trying again.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Result unknown. Retry the same refund record. '
            'Do not return money again.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Why a refund cannot be recorded, or null when it can.
  String? blockedReason(Booking b) {
    if (!localTest) return 'Refunds can be recorded in local test mode only.';
    if (!storageReady) return 'Reopen this screen before recording refunds.';
    if (!b.isCancelled) {
      return 'Refunds apply only to cancelled bookings. Cancel the booking '
          'first if the passenger is not travelling.';
    }
    return switch (b.refundStatus) {
      'refunded' => 'The full refund was already recorded on '
          '${formatTimestamp(b.refundRecordedAt)}.',
      'pending' when b.testOnly && b.refundDueMinor > 0 &&
          b.refundedMinor == 0 => null,
      'pending' => 'This refund record is inconsistent. Report it.',
      _ => 'No refund is needed: nothing was paid before cancellation.',
    };
  }

  @override
  Widget build(BuildContext context) {
    final data = booking;
    final blocked = data == null ? 'Booking not loaded.' : blockedReason(data);
    final canRecord = blocked == null;
    final frozen = busy || pending != null;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Refund'),
          actions: [IconButton(
            onPressed: busy || loading ? null :
                storageReady ? load : initialize,
            icon: const Icon(Icons.refresh), tooltip: 'Refresh refund',
          )],
        ),
        body: loading ? const Center(child: CircularProgressIndicator()) :
            Center(child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: ListView(padding: const EdgeInsets.all(20), children: [
                if (data != null) ...[
                  Text(data.passengerName,
                      style: Theme.of(context).textTheme.headlineSmall),
                  Text('Reference ${data.shortRef} · ${data.phone}'),
                  Text('Original seats: ${data.seats.join(', ')}'),
                  Text('Booking: ${bookingStatusLabel(data.status)}'
                      '${data.isCancelled ? ' on '
                          '${formatTimestamp(data.cancelledAt)}' : ''}'),
                  if (data.isCancelled)
                    Text('Reason: ${data.cancellationReason ?? 'not recorded'}'),
                  const SizedBox(height: 16),
                  Text('Originally received: ${formatMoney(data.paidMinor)}'),
                  Text('Full refund due (no fee): '
                      '${formatMoney(data.refundDueMinor)}'),
                  Text('Returned: ${formatMoney(data.refundedMinor)}'),
                  Text('Still to return: '
                      '${formatMoney(data.refundOutstandingMinor)}'),
                  Text(refundStatusLabel(data.refundStatus),
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 16),
                  const Text('Cancellation already released the seats. '
                      'They may now belong to another passenger. Recording '
                      'this refund does not change any seats.'),
                  if (blocked != null && pending == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text('Recording not available: $blocked',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                ],
                if (pending != null) ...[
                  const SizedBox(height: 12),
                  Text('Unconfirmed refund record for '
                      '${formatMoney(pending!['expectedRefundMinor'] as int)} '
                      'by ${methodLabel(pending!['method']).toLowerCase()}. '
                      'Press "Retry same refund record" to check it. '
                      'Do not return the money twice.',
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ],
                if (canRecord || pending != null) ...[
                  const SizedBox(height: 20),
                  const Text('Return the full amount outside the app first. '
                      'Then record how you returned it.'),
                  DropdownButtonFormField<String>(
                    initialValue: method,
                    items: const [
                      DropdownMenuItem(value: 'cash', child: Text('Cash')),
                      DropdownMenuItem(value: 'bank', child: Text('Bank transfer')),
                    ],
                    onChanged: frozen ? null :
                        (v) => setState(() => method = v ?? 'cash'),
                    decoration: const InputDecoration(labelText: 'Refund method'),
                  ),
                  TextField(
                    controller: reference, enabled: !frozen, maxLength: 100,
                    decoration: InputDecoration(labelText: method == 'bank' ?
                        'Bank refund reference (required)' :
                        'Refund reference (optional)'),
                  ),
                  FilledButton.icon(
                    onPressed: busy || !storageReady ? null : submit,
                    icon: const Icon(Icons.currency_exchange),
                    label: Text(busy ? 'Recording…' : pending != null ?
                        'Retry same refund record' : 'Record full refund returned'),
                  ),
                ],
                if (message != null) ...[
                  const SizedBox(height: 12),
                  Semantics(liveRegion: true, child: Text(message!,
                      style: const TextStyle(fontWeight: FontWeight.w600))),
                ],
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(error!, style: TextStyle(
                      color: Theme.of(context).colorScheme.error)),
                ],
                const SizedBox(height: 24),
                Text('Refund history (${refunds.length})',
                    style: Theme.of(context).textTheme.titleLarge),
                for (final doc in refunds)
                  Card(child: ListTile(
                    title: Text('${formatMoney(doc.data()['amountMinor'] as int)}'
                        ' returned · ${methodLabel(doc.data()['method'])}'),
                    subtitle: Text('${formatTimestamp(doc.data()['recordedAt'])}'
                        ' (Sri Lankan time)\n'
                        'Reference: ${(doc.data()['reference'] as String?)
                            ?.isNotEmpty == true ? doc.data()['reference']
                            : '—'}\n'
                        'Recorded by: ${doc.data()['recordedBy']}'),
                  )),
              ]),
            )),
      ),
    );
  }
}
