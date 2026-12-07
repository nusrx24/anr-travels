import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  Map<String, dynamic>? booking;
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
      final data = (await bookingRef.get(source)).data();
      if (data == null) throw StateError('Booking not found.');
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

  String money(int n) => 'Rs. ${(n / 100).toStringAsFixed(2)}';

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
      final due = (booking!['refundDueMinor'] ?? 0) as int;
      if (booking!['status'] != 'cancelled' ||
          booking!['refundStatus'] != 'pending' || due <= 0) return;
      setState(() { busy = true; error = null; });
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Have you returned the money?'),
          content: Text('Record that you already returned ${money(due)} '
              'by ${method == 'cash' ? 'cash' : 'bank'} to this passenger.\n\n'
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
      await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('recordRefund', options: HttpsCallableOptions(
            timeout: const Duration(seconds: 70),
          )).call(pending);
      await clearPending();
      if (!mounted) return;
      await load();
      if (mounted) {
        setState(() => message =
            'Full refund recorded. Original payment history is preserved.');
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

  @override
  Widget build(BuildContext context) {
    final data = booking;
    final due = (data?['refundDueMinor'] ?? 0) as int;
    final returned = (data?['refundedMinor'] ?? 0) as int;
    final canRecord = localTest && storageReady &&
        data?['status'] == 'cancelled' && data?['refundStatus'] == 'pending' &&
        data?['testOnly'] == true && due > 0 && returned == 0;
    final frozen = busy || pending != null;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Refund · local test'),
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
                  Text('${data['passengerName']}',
                      style: Theme.of(context).textTheme.headlineSmall),
                  Text('Booking: ${widget.bookingId}'),
                  Text('Original seats: ${(data['seats'] as List).join(', ')}'),
                  Text('Booking status: ${data['status']}'),
                  const SizedBox(height: 16),
                  Text('Originally received: '
                      '${money(data['paidMinor'] as int)}'),
                  Text('Full refund entitlement: ${money(due)}'),
                  Text('Returned: ${money(returned)}'),
                  Text('Refund still due: ${money(due - returned)}'),
                  Text('Refund status: ${data['refundStatus'] ?? 'not_required'}'),
                  const SizedBox(height: 16),
                  const Text('Cancellation has already released the seats. '
                      'They may now belong to another passenger. Recording '
                      'this refund will not change those seats.'),
                ],
                if (pending != null) ...[
                  const SizedBox(height: 12),
                  Text('Pending result for '
                      '${money(pending!['expectedRefundMinor'] as int)} '
                      'by ${pending!['method']}. Retry recording only; '
                      'do not return the money twice.'),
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
                  const SizedBox(height: 12), Text(message!),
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
                    title: Text('${money(doc.data()['amountMinor'] as int)} · '
                        '${doc.data()['method']}'),
                    subtitle: Text('${time(doc.data()['recordedAt'])} '
                        '(Sri Lanka)\n'
                        'Reference: ${doc.data()['reference']}\n'
                        'Recorded by: ${doc.data()['recordedBy']}'),
                  )),
              ]),
            )),
      ),
    );
  }
}
