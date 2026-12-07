import 'dart:convert';
import 'refund_screen.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  static const localTest = bool.fromEnvironment('USE_FIREBASE_EMULATORS');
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
  Map<String, dynamic>? booking;
  Map<String, dynamic>? pending;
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
      if (!localTest || uid.isEmpty) {
        throw StateError('Sign in using local test mode.');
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
      final data = (await bookingRef.get(source)).data();
      if (data == null || data['totalMinor'] is! int ||
          data['paidMinor'] is! int) {
        throw StateError('Booking payment data is invalid.');
      }
      final history = await bookingRef.collection('payments').get(source);
      if (!mounted) return;
      setState(() {
        booking = data;
        tripOpen = trip?['status'] == 'open' && trip?['testOnly'] == true;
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

  String money(int n) => 'Rs. ${(n / 100).toStringAsFixed(2)}';

  int? parseAmount(String text) {
    final value = text.trim();
    if (!RegExp(r'^\d{1,9}(\.\d{1,2})?$').hasMatch(value)) return null;
    final parts = value.split('.');
    return int.parse(parts[0]) * 100 +
        (parts.length == 2 ? int.parse(parts[1].padRight(2, '0')) : 0);
  }

  String time(dynamic value) {
    if (value is! Timestamp) return 'Time pending';
    final d = value.toDate().toUtc().add(const Duration(hours: 5, minutes: 30));
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} '
        '${two(d.hour)}:${two(d.minute)}';
  }

  Future<void> clearPending() async {
    await prefs.remove(storageKey);
    pending = null;
  }

  Future<void> submit() async {
    if (busy || !storageReady || !localTest || booking == null) return;
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      setState(() => error = 'Your login changed. Reopen this screen.');
      return;
    }
    if (pending == null) {
      final minor = parseAmount(amount.text);
      final balance = (booking!['totalMinor'] as int) -
          (booking!['paidMinor'] as int);
      if (minor == null || minor <= 0 || minor > balance) {
        setState(() => error = 'Enter an amount above zero, no more than '
            '${money(balance)}, with at most two decimal places.');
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
          content: Text('Record ${money(minor)} by '
              '${method == 'cash' ? 'cash' : 'bank'}?\n\n'
              'Confirm that you already received this money. '
              'This action does not collect a payment.'),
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
      pending = {
        'tripId': widget.tripId, 'bookingId': widget.bookingId,
        'amountMinor': minor,
        'expectedPaidMinor': booking!['paidMinor'],
        'method': method, 'reference': reference.text.trim(),
      };
    }
    setState(() { busy = true; error = null; message = null; });
    try {
      // Save the exact retry payload BEFORE calling the server.
      await prefs.setString(storageKey, jsonEncode(pending));
      final result = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('recordPayment', options: HttpsCallableOptions(
            timeout: const Duration(seconds: 70),
          )).call(pending);
      final data = Map<String, dynamic>.from(result.data as Map);
      await clearPending();
      if (!mounted) return;
      amount.clear();
      reference.clear();
      await load();
      if (mounted) {
        setState(() => message = 'Payment saved. Reference: '
            '${data['paymentId']}. No SMS has been sent.');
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
      await load();
      if (mounted) {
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

  @override
  Widget build(BuildContext context) {
    final data = booking;
    final total = data?['totalMinor'] as int? ?? 0;
    final paid = data?['paidMinor'] as int? ?? 0;
    final confirmed = data?['status'] == 'confirmed';
    final canRecord = localTest && storageReady && tripOpen && confirmed &&
        total > paid && data?['testOnly'] == true;
    final frozen = busy || pending != null;
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Payments and refunds · local test'),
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
                  Text('${data['passengerName']}',
                      style: Theme.of(context).textTheme.headlineSmall),
                  Text('Seats: ${(data['seats'] as List).join(', ')}'),
                  Text('Booking: ${widget.bookingId}'),
                  Text('Status: ${data['status']}'),
                  const SizedBox(height: 16),
                  Text('Booking total: ${money(total)}'),
                  Text('Received: ${money(paid)}'),
                  Text(confirmed ? 'Remaining: ${money(total - paid)}' :
                      'Cancelled booking — no payment due'),
                  Text('${confirmed ? '' : 'Original payment: '}'
                      '${paid == 0 ? 'Unpaid' : paid == total ? 'Fully paid' : 'Advance paid'}'),
                  const SizedBox(height: 16),
                  const Text('Record cash or bank money already received. '
                      'This is not an online payment gateway.'),
                  if (!confirmed && data['status'] == 'cancelled') ...[
                    const SizedBox(height: 16),
                    Text('Refund status: ${data['refundStatus'] ?? 'not_required'}'),
                    Text('Refund due: ${money(((data['refundDueMinor'] ?? 0) as int) - ((data['refundedMinor'] ?? 0) as int))}'),
                    Text('Returned: ${money((data['refundedMinor'] ?? 0) as int)}'),
                    const Text('Original payment receipts remain below. '
                        'Seats are already released; refund recording '
                        'does not affect new bookings.'),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: busy || pending != null ? null : () async {
                        await Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => RefundScreen(
                            tripId: widget.tripId, bookingId: widget.bookingId),
                        ));
                        if (mounted) await load();
                      },
                      icon: const Icon(Icons.currency_exchange),
                      label: const Text('Refund details and recording'),
                    ),
                  ],
                ],
                if (pending != null) ...[
                  const SizedBox(height: 16),
                  Text('Pending result: ${money(pending!['amountMinor'] as int)} '
                      'by ${pending!['method']}. Retry this exact payment.'),
                ],
                if (canRecord || pending != null) ...[
                  const SizedBox(height: 16),
                  TextField(
                    controller: amount, enabled: !frozen,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Amount received (Rs.)', hintText: '500.00'),
                  ),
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
                  const SizedBox(height: 12), SelectableText(message!),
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
                    title: Text('${money(doc.data()['amountMinor'] as int)} · '
                        '${doc.data()['method']}'),
                    subtitle: Text('${time(doc.data()['recordedAt'])} '
                        '(Sri Lanka)\n'
                        'Reference: ${doc.data()['reference']}\n'
                        'Receipt: ${doc.id}'),
                  )),
              ]),
            )),
      ),
    );
  }
}
