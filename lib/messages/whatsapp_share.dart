import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../common/anr_theme.dart';
import '../common/browser_url.dart';
import '../common/server.dart';
import '../staff/staff_access.dart';

String _newId() => FirebaseFirestore.instance.collection('_').doc().id;

/// The two supported delivery channels (plus sending on both together).
enum MessageDeliveryMethod { sms, whatsapp, both }

extension MessageDeliveryMethodX on MessageDeliveryMethod {
  String get apiValue => switch (this) {
        MessageDeliveryMethod.sms => 'sms',
        MessageDeliveryMethod.whatsapp => 'whatsapp',
        MessageDeliveryMethod.both => 'both',
      };

  String get label => switch (this) {
        MessageDeliveryMethod.sms => 'Normal SMS',
        MessageDeliveryMethod.whatsapp => 'WhatsApp',
        MessageDeliveryMethod.both => 'Both',
      };

  String get helperText => switch (this) {
        MessageDeliveryMethod.sms => 'Sends automatically via Notify.lk SMS',
        MessageDeliveryMethod.whatsapp =>
          'Opens WhatsApp with the formatted ticket & link (0 SMS credits)',
        MessageDeliveryMethod.both =>
          'Sends Notify.lk SMS automatically and opens WhatsApp',
      };
}

bool canSendWhatsApp(StaffAccess access) {
  if (!access.active) return false;
  if (access.role == 'owner') return true;
  if (!access.can(StaffAccess.viewBookings)) return false;
  return access.can(StaffAccess.createBookings) ||
      access.can(StaffAccess.recordPayments) ||
      access.can(StaffAccess.cancelBookings) ||
      access.can(StaffAccess.recordRefunds) ||
      access.can(StaffAccess.resendMessages);
}

/// Reusable segmented delivery selector ("Normal SMS", "WhatsApp", "Both").
class DeliveryMethodSelector extends StatelessWidget {
  const DeliveryMethodSelector({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.label = 'Send passenger message via',
  });

  final MessageDeliveryMethod value;
  final ValueChanged<MessageDeliveryMethod> onChanged;
  final bool enabled;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AnrColors.tileIce,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AnrColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13,
              color: AnrColors.navy,
            ),
          ),
          const SizedBox(height: 8),
          SegmentedButton<MessageDeliveryMethod>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: MessageDeliveryMethod.sms,
                icon: Icon(Icons.sms_outlined, size: 16),
                label: Text('Normal SMS'),
              ),
              ButtonSegment(
                value: MessageDeliveryMethod.whatsapp,
                icon: Icon(Icons.chat_outlined, size: 16),
                label: Text('WhatsApp'),
              ),
              ButtonSegment(
                value: MessageDeliveryMethod.both,
                icon: Icon(Icons.done_all_rounded, size: 16),
                label: Text('Both'),
              ),
            ],
            selected: {value},
            onSelectionChanged: enabled
                ? (set) {
                    if (set.isNotEmpty) onChanged(set.first);
                  }
                : null,
          ),
          const SizedBox(height: 6),
          Text(
            value.helperText,
            style: const TextStyle(fontSize: 12, color: AnrColors.muted),
          ),
        ],
      ),
    );
  }
}

/// Calls `prepareWhatsAppMessage` on the backend so a real private link and
/// the full formatted ANR message are ready, then lets staff open WhatsApp or
/// copy the message synchronously (never blocked by browser popup blockers).
Future<void> shareBookingOnWhatsApp(
  BuildContext context, {
  required String tripId,
  required String bookingId,
  String kind = 'auto',
  String? paymentId,
  String title = 'Send via WhatsApp',
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final nav = Navigator.of(context, rootNavigator: true);
  var progressOpen = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => const AlertDialog(
      content: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          SizedBox(width: 14),
          Flexible(child: Text('Preparing WhatsApp message & ticket link…')),
        ],
      ),
    ),
  ).whenComplete(() => progressOpen = false);

  Map<String, dynamic> data;
  try {
    final result = await serverAction('prepareWhatsAppMessage').call({
      'tripId': tripId,
      'bookingId': bookingId,
      'requestId': _newId(),
      'kind': kind,
      if (paymentId != null && paymentId.isNotEmpty) 'paymentId': paymentId,
    });
    data = Map<String, dynamic>.from(result.data as Map);
  } on FirebaseFunctionsException catch (e) {
    if (progressOpen && nav.canPop()) nav.pop();
    messenger.showSnackBar(SnackBar(
      content: Text('WhatsApp message unavailable: ${e.message ?? e.code}'),
    ));
    return;
  } catch (_) {
    if (progressOpen && nav.canPop()) nav.pop();
    messenger.showSnackBar(const SnackBar(
      content: Text('Could not prepare the WhatsApp message. Try again.'),
    ));
    return;
  }

  if (progressOpen && nav.canPop()) nav.pop();
  if (!context.mounted) return;

  if (data['alreadyPrepared'] == true || data['whatsappUrl'] is! String) {
    messenger.showSnackBar(const SnackBar(
      content: Text('Tap WhatsApp again to generate a fresh message link.'),
    ));
    return;
  }

  final whatsappUrl = data['whatsappUrl'] as String;
  final text = '${data['text'] ?? ''}';
  final phoneMasked = '${data['phoneMasked'] ?? ''}';

  await showDialog<void>(
    context: context,
    builder: (dialogCtx) => AlertDialog(
      title: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: const Color(0xFFDCFCE7),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.chat_rounded,
              color: Color(0xFF15803D),
              size: 19,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(title)),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (phoneMasked.isNotEmpty)
                Text(
                  'To $phoneMasked (uses your WhatsApp — 0 SMS credits)',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AnrColors.muted,
                  ),
                ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(dialogCtx).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AnrColors.line),
                ),
                child: SelectableText(
                  text,
                  style: const TextStyle(fontSize: 13, height: 1.4),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Includes a working private customer link. Tap "Open in '
                'WhatsApp" below and press Send in WhatsApp.',
                style: TextStyle(fontSize: 12, color: AnrColors.muted),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: text));
            messenger.showSnackBar(const SnackBar(
              content: Text('WhatsApp message copied to clipboard.'),
            ));
          },
          icon: const Icon(Icons.copy_rounded, size: 17),
          label: const Text('Copy text'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogCtx).pop(),
          child: const Text('Close'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF15803D),
            foregroundColor: Colors.white,
          ),
          onPressed: () {
            openInNewTab(whatsappUrl);
            Navigator.of(dialogCtx).pop();
          },
          icon: const Icon(Icons.chat_rounded, size: 17),
          label: const Text('Open in WhatsApp'),
        ),
      ],
    ),
  );
}

