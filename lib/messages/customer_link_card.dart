import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../common/app_environment.dart';
import '../history/booking_history.dart';
import '../staff/staff_access.dart';

HttpsCallable _fn(String name) =>
    FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable(name,
        options: HttpsCallableOptions(timeout: const Duration(seconds: 40)));

String _newId() => FirebaseFirestore.instance.collection('_').doc().id;

const _functionsPort =
    int.fromEnvironment('FUNCTIONS_EMULATOR_PORT', defaultValue: 5001);

/// The address of a new link. The server gives it when a public address is
/// configured; on the local demo only, the emulator's own page is used.
String? customerLinkUrl(Map<String, dynamic> result) {
  final url = result['url'];
  if (url is String && url.isNotEmpty) return url;
  final token = result['token'];
  if (!isDemoEnvironment || token is! String) return null;
  return 'http://127.0.0.1:$_functionsPort/demo-anr-travels/us-central1/'
      'customerPage/#$token';
}

/// Owner tools for a booking's customer confirmation links.
class CustomerLinkCard extends StatelessWidget {
  const CustomerLinkCard({super.key, required this.tripId,
    required this.bookingId});
  final String tripId;
  final String bookingId;

  @override
  Widget build(BuildContext context) {
    if (!StaffAccess.of(context).isOwner) return const SizedBox.shrink();
    return Card(child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Customer link', style: Theme.of(context).textTheme.titleMedium),
        const Text('Text messages include a private link where the '
            'passenger sees this booking (no sign-in). Anyone with the link '
            'can see it. Links stop working 30 days after the trip.'),
        Wrap(spacing: 8, children: [
          TextButton.icon(
            onPressed: () => _create(context),
            icon: const Icon(Icons.link),
            label: const Text('Create a link to share…'),
          ),
          TextButton.icon(
            onPressed: () => _revoke(context),
            icon: const Icon(Icons.link_off),
            label: const Text('Revoke all links…'),
          ),
        ]),
      ]),
    ));
  }

  Future<void> _create(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = Map<String, dynamic>.from((await _fn('createCustomerLink')
          .call({'tripId': tripId, 'bookingId': bookingId,
            'requestId': _newId()})).data as Map);
      final url = customerLinkUrl(result);
      if (!context.mounted) return;
      if (url == null) {
        messenger.showSnackBar(const SnackBar(content: Text('The link was '
            'created, but no public address is configured, so it cannot be '
            'shared yet.')));
        return;
      }
      await showDialog<void>(context: context, builder: (dialogContext) =>
          AlertDialog(
            title: const Text('Share privately with the passenger'),
            content: SizedBox(width: 460, child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Anyone with this link can see this booking. It is '
                  'shown only now and is not saved in the app.'),
              const SizedBox(height: 8),
              // Plain text (readable by screen readers); "Copy link" copies.
              Semantics(liveRegion: true, child: Text(url)),
              const SizedBox(height: 8),
              Text('Valid until ${formatFriendlyTime(
                  DateTime.fromMillisecondsSinceEpoch(
                      (result['expiresAtMs'] as num).toInt(), isUtc: true))} '
                  '(Sri Lankan time).'),
            ]))),
            actions: [
              TextButton(
                onPressed: () => Clipboard.setData(ClipboardData(text: url)),
                child: const Text('Copy link'),
              ),
              FilledButton(onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Done')),
            ],
          ));
    } on FirebaseFunctionsException catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text('No link created: ${e.message ?? e.code}')));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Result unknown. '
          'If needed, revoke all links and create a new one.')));
    }
  }

  Future<void> _revoke(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(context: context, builder: (c) =>
        AlertDialog(
          title: const Text('Revoke all customer links?'),
          content: const Text('Every link already sent or shared for this '
              'booking stops working at once. Later text messages bring a '
              'new link. The booking itself is not changed.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false),
                child: const Text('Go back')),
            FilledButton(onPressed: () => Navigator.pop(c, true),
                child: const Text('Revoke links')),
          ],
        ));
    if (ok != true) return;
    try {
      final result = Map<String, dynamic>.from((await _fn('revokeCustomerLinks')
          .call({'tripId': tripId, 'bookingId': bookingId,
            'requestId': _newId()})).data as Map);
      messenger.showSnackBar(SnackBar(content: Text(
          'Revoked ${result['revoked']} link(s).')));
    } on FirebaseFunctionsException catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text('Not revoked: ${e.message ?? e.code}')));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Result unknown. '
          'Try again; revoking twice is harmless.')));
    }
  }
}
