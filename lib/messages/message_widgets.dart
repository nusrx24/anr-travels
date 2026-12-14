import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import '../common/anr_theme.dart';
import '../common/browser_url.dart';
import '../history/booking_history.dart';
import '../staff/staff_access.dart';
import 'sms_message.dart';
import 'whatsapp_share.dart';
import '../common/server.dart';

HttpsCallable _fn(String name) =>
    serverAction(name);

String _newId() => FirebaseFirestore.instance.collection('_').doc().id;

/// One message: type, status, masked number, times and explanation.
class MessageTile extends StatelessWidget {
  const MessageTile({super.key, required this.message, this.showBooking = false,
    this.onChanged});
  final SmsMessage message;
  final bool showBooking;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final visual = _messageVisual(m);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: const Color(0xEBFFFFFF),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: visual.border, width: 1.15),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () async {
            await showDialog<void>(
              context: context,
              builder: (_) => MessageDetailsDialog(message: m),
            );
            onChanged?.call();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: visual.bg,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(visual.icon, color: visual.fg, size: 20),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 5,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            m.kindLabel,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: AnrColors.ink,
                              letterSpacing: -0.15,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: visual.bg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6.5,
                                  height: 6.5,
                                  decoration: BoxDecoration(
                                    color: visual.fg,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    m.statusLabel,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: visual.fg,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (showBooking && m.shortRef.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: AnrColors.tileIce,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Booking ${m.shortRef}',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: AnrColors.ocean,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        'To ${m.recipient} · ${m.timeLabel}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AnrColors.muted,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (m.explanation.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          m.explanation,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.35,
                            color: m.status == 'failed'
                                ? AnrColors.down
                                : m.status == 'unknown'
                                    ? AnrColors.warn
                                    : AnrColors.faint,
                            fontWeight: m.status == 'failed' ||
                                    m.status == 'unknown'
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                      if (m.requestedByName != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Resend asked by ${m.requestedByName}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AnrColors.blue,
                          ),
                        ),
                      ],
                      // 1-tap quick actions directly on failed / unknown / unsent SMS
                      if ((m.status == 'failed' ||
                              m.status == 'unknown' ||
                              m.status == 'skipped') &&
                          m.tripId.isNotEmpty &&
                          m.bookingId.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Builder(builder: (innerCtx) {
                          final access = innerCtx
                              .dependOnInheritedWidgetOfExactType<
                                  StaffAccessScope>()
                              ?.access;
                          final allowWa =
                              access != null && canSendWhatsApp(access);
                          return Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              if (allowWa)
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFF15803D),
                                    side: const BorderSide(
                                        color: Color(0x5515803D)),
                                    minimumSize: const Size(0, 34),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  onPressed: () => shareBookingOnWhatsApp(
                                    innerCtx,
                                    tripId: m.tripId,
                                    bookingId: m.bookingId,
                                    title: 'Send on WhatsApp instead',
                                  ),
                                  icon:
                                      const Icon(Icons.chat_outlined, size: 15),
                                  label: const Text(
                                    'Send WhatsApp',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AnrColors.ocean,
                                  minimumSize: const Size(0, 34),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10),
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: () async {
                                  await showDialog<void>(
                                    context: innerCtx,
                                    builder: (_) =>
                                        MessageDetailsDialog(message: m),
                                  );
                                  onChanged?.call();
                                },
                                icon:
                                    const Icon(Icons.refresh_rounded, size: 15),
                                label: const Text(
                                  'Resend / View',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          );
                        }),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                const Padding(
                  padding: EdgeInsets.only(top: 9),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: AnrColors.faint,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

({IconData icon, Color fg, Color bg, Color border}) _messageVisual(
    SmsMessage m) {
  if (m.status == 'accepted' || m.status == 'delivered') {
    if (m.simulated) {
      return (
        icon: Icons.mark_chat_read_outlined,
        fg: AnrColors.ocean,
        bg: AnrColors.tileIce,
        border: AnrColors.glassRim,
      );
    }
    return (
      icon: Icons.mark_email_read_outlined,
      fg: AnrColors.up,
      bg: AnrColors.upSoft,
      border: const Color(0x551B5E4A),
    );
  }
  if (m.status == 'failed') {
    return (
      icon: Icons.error_outline_rounded,
      fg: AnrColors.down,
      bg: AnrColors.downSoft,
      border: const Color(0x4CB1412A),
    );
  }
  if (m.status == 'unknown' || m.awaitingApproval) {
    return (
      icon: m.awaitingApproval
          ? Icons.verified_user_outlined
          : Icons.help_outline_rounded,
      fg: AnrColors.warn,
      bg: AnrColors.warnSoft,
      border: const Color(0x4C85580A),
    );
  }
  if (m.status == 'skipped') {
    return (
      icon: Icons.block_rounded,
      fg: AnrColors.muted,
      bg: AnrColors.well,
      border: AnrColors.line,
    );
  }
  return (
    icon: Icons.schedule_send_outlined,
    fg: AnrColors.blue,
    bg: AnrColors.cyanSoft,
    border: AnrColors.glassRim,
  );
}

/// The exact text with its length estimate, every attempt, any review, and
/// (when allowed) resend or review actions.
class MessageDetailsDialog extends StatelessWidget {
  const MessageDetailsDialog({super.key, required this.message});
  final SmsMessage message;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final access = StaffAccess.of(context);
    final review = m.review;
    return AlertDialog(
      title: Text(m.kindLabel),
      content: SizedBox(width: 480, child: SingleChildScrollView(child:
          Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${m.statusLabel}. ${m.explanation}',
            style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Text('To ${m.recipient}\n${m.timeLabel}'),
        if (m.mode != 'simulated') Text('Created in ${m.mode} mode'),
        if (m.testApprovedAt != null)
          Text('Test send approved by '
              '${m.testApprovedByName ?? 'name not recorded'} on '
              '${formatFriendlyTime(m.testApprovedAt)}'),
        if (m.providerRef != null) Text('Provider reference: ${m.providerRef}'),
        if (m.provider == 'notifylk' && m.status == 'accepted')
          const Text('Notify.lk gives no message reference; find it in its '
              'dashboard log by time and number.'),
        const SizedBox(height: 12),
        const Text('Message text', style: TextStyle(
            fontWeight: FontWeight.w600)),
        Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.all(10),
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Text(m.displayText),
        ),
        if (m.text.contains(SmsMessage.linkMark))
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 4, bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: AnrColors.tileIce,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AnrColors.line),
            ),
            child: const Text(
              'Note: #[private link] above is masked for staff privacy — the '
              'passenger receives their real working link in the SMS. Tap '
              '"Send on WhatsApp" below to share a live WhatsApp link.',
              style: TextStyle(fontSize: 12, color: AnrColors.navy),
            ),
          ),
        Text(m.lengthLabel),
        if (m.linkLabel != null) Text(m.linkLabel!),
        if (m.shortLinkLabel != null) Text(m.shortLinkLabel!),
        if (m.sentLengthLabel != null) Text(m.sentLengthLabel!),
        const SizedBox(height: 12),
        Text('Attempts: ${m.attempts}', style: const TextStyle(
            fontWeight: FontWeight.w600)),
        for (final a in m.attemptLog)
          Text('Attempt ${a['attempt'] ?? '?'}: '
              '${formatFriendlyTime((a['at'] as Timestamp?)?.toDate())} · '
              '${switch (a['outcome']) {
                'accepted' => 'accepted',
                'retry' => 'not taken, will retry',
                'failed' => 'refused',
                _ => 'no clear answer',
              }}'),
        if (review != null) ...[
          const SizedBox(height: 12),
          Text('Reviewed by ${review['byName'] ?? 'name not recorded'} on '
              '${formatFriendlyTime((review['at'] as Timestamp?)?.toDate())}: '
              '${review['outcome'] == 'sent' ? 'found in the Notify.lk log'
                  : 'not in the Notify.lk log'}'
              '${'${review['note'] ?? ''}'.isEmpty ? ''
                  : '. Note: ${review['note']}'}'),
        ],
        if (m.settled && !access.can(StaffAccess.resendMessages))
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text('Resend: ${access.deny(StaffAccess.resendMessages)}'),
          ),
      ]))),
      actions: [
        if (m.hasSimulatedLink && access.isOwner)
          TextButton(
            onPressed: () => _openTestPage(context, m),
            child: const Text('Open test customer page'),
          ),
        if (m.awaitingApproval && access.isOwner)
          TextButton(
            onPressed: () => _decline(context, m),
            child: const Text("Don't send…"),
          ),
        if (m.awaitingApproval && access.isOwner &&
            m.d['linkState'] == 'pending')
          TextButton(
            onPressed: () => _prepareLink(context, m),
            child: const Text('Prepare receipt link (no SMS)…'),
          ),
        if (m.awaitingApproval && access.isOwner)
          FilledButton.tonal(
            onPressed: () => _approve(context, m),
            child: const Text('Send this test message…'),
          ),
        if (m.status == 'unknown' && access.isOwner)
          TextButton(
            onPressed: () => _review(context, m),
            child: const Text('Record what the log shows'),
          ),
        if (m.settled && access.can(StaffAccess.resendMessages))
          TextButton(
            onPressed: () => _resend(context, m),
            child: const Text('Send again…'),
          ),
        if (canSendWhatsApp(access) &&
            m.tripId.isNotEmpty &&
            m.bookingId.isNotEmpty)
          TextButton.icon(
            onPressed: () {
              final pid = m.d['paymentId'] as String?;
              shareBookingOnWhatsApp(
                context,
                tripId: m.tripId,
                bookingId: m.bookingId,
                kind: m.kind,
                paymentId: pid,
                title: 'Send on WhatsApp',
              );
            },
            icon: const Icon(Icons.chat_outlined, size: 17),
            label: const Text('Send on WhatsApp'),
          ),
        FilledButton(onPressed: () => Navigator.pop(context),
            child: const Text('Close')),
      ],
    );
  }

  Future<void> _resend(BuildContext context, SmsMessage m) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final ok = await showDialog<bool>(context: context,
        builder: (_) => _ResendDialog(message: m));
    if (ok != true) return;
    try {
      final result = await _fn('resendMessage').call({
        'messageId': m.id, 'requestId': _newId(), 'confirmDuplicate': true});
      navigator.pop();
      messenger.showSnackBar(SnackBar(content: Text(
          (result.data as Map)['alreadyRequested'] == true
              ? 'This resend was already requested.'
              : 'Queued again. Its status appears in the list.')));
    } on FirebaseFunctionsException catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text('Not resent: ${e.message ?? e.code}')));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Result unknown. '
          'Refresh and check the list before trying again.')));
    }
  }

  /// Simulated mode only: open the customer page from THIS message's own
  /// link (as the passenger would), without creating another link.
  Future<void> _openTestPage(BuildContext context, SmsMessage m) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await _fn('openSimulatedCustomerPage')
          .call({'messageId': m.id});
      openInNewTab('${(result.data as Map)['url']}');
    } on FirebaseFunctionsException catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text('Cannot open: ${e.message ?? e.code}')));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(
          content: Text('Could not open the customer page.')));
    }
  }

  /// Test mode, owner: the real short link (and exact text) for a waiting
  /// message, made WITHOUT sending it; null when it has no public link.
  Future<PreparedSms?> _prepared(BuildContext context, SmsMessage m) async {
    if (m.d['linkState'] != 'pending') return null;
    try {
      final r = await _fn('prepareTestLink').call({'messageId': m.id});
      return PreparedSms.fromMap(Map<String, dynamic>.from(r.data as Map));
    } on FirebaseFunctionsException catch (e) {
      if (e.code == 'failed-precondition') return null;
      rethrow;
    }
  }

  Future<void> _prepareLink(BuildContext context, SmsMessage m) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final p = await _prepared(context, m);
      if (!context.mounted) return;
      if (p == null) {
        messenger.showSnackBar(const SnackBar(content: Text('This message '
            'has no public customer link, so no short link can be made.')));
        return;
      }
      await showDialog<void>(context: context,
          builder: (_) => _PreparedDialog(prepared: p, message: m));
    } on FirebaseFunctionsException catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text('No link made: ${e.message ?? e.code}')));
    }
  }

  Future<void> _approve(BuildContext context, SmsMessage m) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    // The exact outgoing text (with the real short link) before approval.
    PreparedSms? prepared;
    try {
      prepared = await _prepared(context, m);
    } on FirebaseFunctionsException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(
          'Not sent: the short link could not be made (${e.message ?? e.code})')));
      return;
    }
    if (!context.mounted) return;
    final ok = await showDialog<bool>(context: context,
        builder: (_) => _ApproveDialog(message: m, prepared: prepared));
    if (ok != true) return;
    try {
      final result = await _fn('approveTestMessage').call({
        'messageId': m.id, 'confirmRealSms': true});
      final state = '${(result.data as Map)['state']}';
      navigator.pop();
      messenger.showSnackBar(SnackBar(content: Text(switch (state) {
        'accepted' => 'Notify.lk accepted it. Check your phone and the '
            'Notify.lk log.',
        'unknown' => 'No clear answer from Notify.lk. Do NOT send again; '
            'check the Notify.lk log first.',
        'waiting' => 'Approved. It waits for an earlier message for this '
            'booking.',
        _ => 'Result: $state. Open the message for the explanation.',
      })));
    } on FirebaseFunctionsException catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text('Not sent: ${e.message ?? e.code}')));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Result unknown. '
          'Do not try again: refresh and check the message and the '
          'Notify.lk log.')));
    }
  }

  /// Test mode, owner: leave this held message unsent (e.g. the booking
  /// confirmation when only the payment SMS is to be tested).
  Future<void> _decline(BuildContext context, SmsMessage m) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final ok = await showDialog<bool>(context: context,
        builder: (_) => AlertDialog(
              title: const Text('Leave this test message unsent?'),
              content: Text('${m.kindLabel} to ${m.recipient}. Nothing is '
                  'sent and no SMS credit is used. The next message for '
                  'this booking can then be approved.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context, false),
                    child: const Text('Go back')),
                FilledButton(onPressed: () => Navigator.pop(context, true),
                    child: const Text("Don't send")),
              ],
            ));
    if (ok != true) return;
    try {
      await _fn('declineTestMessage').call({'messageId': m.id});
      navigator.pop();
      messenger.showSnackBar(const SnackBar(
          content: Text('Left unsent. Nothing was sent.')));
    } on FirebaseFunctionsException catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text('Not changed: ${e.message ?? e.code}')));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Result unknown. '
          'Refresh and check the message.')));
    }
  }

  Future<void> _review(BuildContext context, SmsMessage m) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final input = await showDialog<({String outcome, String note})>(
        context: context, builder: (_) => _ReviewDialog(message: m));
    if (input == null) return;
    try {
      await _fn('reviewMessageOutcome').call({'messageId': m.id,
        'requestId': _newId(), 'outcome': input.outcome,
        'note': input.note});
      navigator.pop();
      messenger.showSnackBar(const SnackBar(content: Text('Recorded.')));
    } on FirebaseFunctionsException catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text('Not recorded: ${e.message ?? e.code}')));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Result unknown. '
          'Refresh before trying again.')));
    }
  }
}

class _ResendDialog extends StatefulWidget {
  const _ResendDialog({required this.message});
  final SmsMessage message;

  @override
  State<_ResendDialog> createState() => _ResendDialogState();
}

class _ResendDialogState extends State<_ResendDialog> {
  bool understood = false;

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    return AlertDialog(
      title: const Text('Send this message again?'),
      content: SizedBox(width: 420, child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${m.kindLabel} to ${m.recipient}.'),
        const SizedBox(height: 8),
        Text(m.status == 'accepted' || m.status == 'unknown'
            ? 'The passenger may already have this message and may receive '
                'another copy.'
            : 'The passenger may receive this message twice if an earlier '
                'try reached them.'),
        const Text('The same text is sent. Your name and the time are '
            'recorded. Test-mode limits still apply.'),
        CheckboxListTile(contentPadding: EdgeInsets.zero, value: understood,
            onChanged: (v) => setState(() => understood = v ?? false),
            title: const Text('I understand the passenger may get another '
                'copy.')),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false),
            child: const Text('Go back')),
        FilledButton(onPressed: understood
            ? () => Navigator.pop(context, true) : null,
            child: const Text('Send again')),
      ],
    );
  }
}

/// What `prepareTestLink` returns: the exact text the phone will receive.
class PreparedSms {
  PreparedSms(this.text, this.shortUrl, this.units, this.segments,
      this.encoding);

  factory PreparedSms.fromMap(Map<String, dynamic> d) => PreparedSms(
      '${d['text']}', '${d['shortUrl']}', (d['units'] as num).toInt(),
      (d['segments'] as num).toInt(), '${d['encoding']}');

  final String text;
  final String shortUrl;
  final int units;
  final int segments;
  final String encoding;

  String get lengthLabel => '$segments SMS part${segments == 1 ? '' : 's'} '
      '(estimate; ${encoding == 'unicode' ? 'Unicode' : 'standard'} text, '
      '$units characters, including the short link). Notify.lk charges one '
      'credit per part.';
}

/// Shows the prepared short link to test on a phone (nothing is sent).
class _PreparedDialog extends StatelessWidget {
  const _PreparedDialog({required this.prepared, required this.message});
  final PreparedSms prepared;
  final SmsMessage message;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Receipt link ready (no SMS sent)'),
        content: SizedBox(width: 460, child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Open this short link on your phone using MOBILE DATA '
              '(Wi-Fi off). It asks for the last 4 digits of the booking\'s '
              'mobile number, then shows the receipt.'),
          const SizedBox(height: 8),
          SelectableText(prepared.shortUrl, style: const TextStyle(
              fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          Text('The SMS to ${message.recipient} will be exactly:'),
          Container(
            width: double.infinity,
            margin: const EdgeInsets.symmetric(vertical: 8),
            padding: const EdgeInsets.all(10),
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: SelectableText(prepared.text),
          ),
          Text(prepared.lengthLabel),
          const Text('Nothing is sent until you press "Send this test '
              'message…". The same short link is used then.'),
        ]))),
        actions: [
          FilledButton(onPressed: () => Navigator.pop(context),
              child: const Text('Close')),
        ],
      );
}

class _ApproveDialog extends StatefulWidget {
  const _ApproveDialog({required this.message, this.prepared});
  final SmsMessage message;
  /// The exact text with the real short link, when the message has one.
  final PreparedSms? prepared;

  @override
  State<_ApproveDialog> createState() => _ApproveDialogState();
}

class _ApproveDialogState extends State<_ApproveDialog> {
  bool understood = false;

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    return AlertDialog(
      title: const Text('Send ONE real test SMS?'),
      content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('This sends exactly this text through Notify.lk to '
            '${m.recipient} and uses Notify.lk credits:'),
        Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 8),
          padding: const EdgeInsets.all(10),
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: SelectableText(widget.prepared?.text ?? m.displayText),
        ),
        Text(widget.prepared?.lengthLabel ?? m.lengthLabel),
        const Text('The server only sends to approved test numbers and '
            "within today's test limit. An unclear result is never sent "
            'again automatically.'),
        CheckboxListTile(contentPadding: EdgeInsets.zero, value: understood,
            onChanged: (v) => setState(() => understood = v ?? false),
            title: const Text('I authorise sending this one test SMS.')),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false),
            child: const Text('Go back')),
        FilledButton(onPressed: understood
            ? () => Navigator.pop(context, true) : null,
            child: const Text('Send one SMS')),
      ],
    );
  }
}

class _ReviewDialog extends StatefulWidget {
  const _ReviewDialog({required this.message});
  final SmsMessage message;

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  String? outcome;
  final note = TextEditingController();

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    return AlertDialog(
      title: const Text('What does the Notify.lk log show?'),
      content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Open the Notify.lk dashboard log and look for a message to '
            '${m.recipient} around ${formatFriendlyTime(m.createdAt)} '
            '(Sri Lankan time).'),
        RadioGroup<String>(
          groupValue: outcome,
          onChanged: (v) => setState(() => outcome = v),
          child: const Column(children: [
            RadioListTile<String>(value: 'sent', contentPadding: EdgeInsets.zero,
                title: Text('It is in the log (sent)')),
            RadioListTile<String>(value: 'not_sent',
                contentPadding: EdgeInsets.zero,
                title: Text('It is not in the log')),
          ]),
        ),
        TextField(controller: note, maxLength: 200,
            decoration: const InputDecoration(labelText: 'Note (optional)')),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context),
            child: const Text('Go back')),
        FilledButton(onPressed: outcome == null ? null : () => Navigator.pop(
            context, (outcome: outcome!, note: note.text.trim())),
            child: const Text('Record')),
      ],
    );
  }
}

/// A booking's text messages, newest first (live).
class BookingMessages extends StatelessWidget {
  const BookingMessages({super.key, required this.tripId,
    required this.bookingId});
  final String tripId;
  final String bookingId;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('message_outbox')
          .where('bookingKey', isEqualTo: '$tripId/$bookingId').snapshots(),
      builder: (context, snap) {
        final messages = [
          for (final d in snap.data?.docs ?? const <
              QueryDocumentSnapshot<Map<String, dynamic>>>[])
            SmsMessage(d.id, d.data()),
        ]..sort((a, b) => (b.createdAt ?? DateTime(0))
            .compareTo(a.createdAt ?? DateTime(0)));
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Text messages (${messages.length})',
              style: Theme.of(context).textTheme.titleLarge),
          if (snap.hasError)
            const Text('Could not load text messages.')
          else if (!snap.hasData)
            const LinearProgressIndicator()
          else if (messages.isEmpty)
            const Text('No text messages for this booking. (Bookings made '
                'before text messages were added have none.)'),
          for (final m in messages) MessageTile(message: m),
        ]);
      },
    );
  }
}
