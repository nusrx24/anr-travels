import 'package:cloud_firestore/cloud_firestore.dart';
import '../history/booking_history.dart';

/// "Booking confirmation", "Payment received", "Cancellation notice",
/// "Refund recorded".
String messageKindLabel(Object? kind) => switch (kind) {
      'booking_confirmed' => 'Booking confirmation',
      'payment_received' => 'Payment received',
      'booking_cancelled' => 'Cancellation notice',
      'seats_cancelled' => 'Seats cancelled notice',
      'refund_recorded' => 'Refund recorded',
      'booking_updated' => 'Booking updated',
      'seats_changed' => 'Seats updated',
      _ => 'Text message',
    };

/// One customer text message (`message_outbox/{id}`), as the server
/// recorded it. Shows only safe explanations, never raw provider errors.
class SmsMessage {
  SmsMessage(this.id, this.d);

  factory SmsMessage.fromSnapshot(DocumentSnapshot<Map<String, dynamic>> s) =>
      SmsMessage(s.id, s.data() ?? const {});

  final String id;
  final Map<String, dynamic> d;

  static String? _s(Object? v) => v is String && v.isNotEmpty ? v : null;
  static int _i(Object? v) => v is int ? v : 0;
  static DateTime? _t(Object? v) => v is Timestamp ? v.toDate() : null;

  String get kind => '${d['kind'] ?? ''}';
  String get status => '${d['status'] ?? ''}';
  String? get reason => _s(d['statusReason']);
  String get recipient => _s(d['recipientMasked']) ?? 'number hidden';
  String get text => '${d['text'] ?? ''}';
  String get shortRef => '${d['shortRef'] ?? ''}';
  String get tripId => '${d['tripId'] ?? ''}';
  String get bookingId => '${d['bookingId'] ?? ''}';
  bool get unicode => d['encoding'] == 'unicode';
  int get segments => _i(d['segments']);
  int get units => _i(d['units']);
  int get attempts => _i(d['attempts']);
  String? get provider => _s(d['provider']);
  String? get providerRef => _s(d['providerRef']);
  String? get resendOf => _s(d['resendOf']);
  String? get requestedByName => _s(d['requestedByName']);
  DateTime? get createdAt => _t(d['createdAt']);
  DateTime? get finishedAt => _t(d['finishedAt']);
  DateTime? get nextAttemptAt => _t(d['nextAttemptAt']);
  Map<String, dynamic>? get review => d['review'] is Map
      ? Map<String, dynamic>.from(d['review'] as Map) : null;
  List<Map<String, dynamic>> get attemptLog => [
        for (final a in (d['attemptLog'] as List? ?? const []))
          if (a is Map) Map<String, dynamic>.from(a),
      ];

  bool get simulated => provider == 'simulated';

  /// Stands for the customer link's token until the message is sent
  /// (functions/src/customer_link.ts). The real token is never stored.
  static const linkMark = '@@CUSTOMERLINKTOKEN@@@';

  /// A simulated message that carried a customer link (the owner may open
  /// it on the local demo to inspect the automatic flow).
  bool get hasSimulatedLink => simulated && d['linkState'] == 'created';

  /// Whether a short link was used, in plain words (the link is never
  /// shown or stored), or null.
  String? get shortLinkLabel => switch (d['shortLinkState']) {
        'shortened' => d['shortLinkBy'] == 'tinyurl'
            ? 'The link was sent as a TinyURL short link.'
            : 'The link was sent as a simulated short link (not real).',
        'failed_full_link_sent' => 'A short link could not be made, so the '
            'full customer link was sent.',
        _ => null,
      };

  /// "Sent as 1 SMS part" after a send, from the text actually sent.
  String? get sentLengthLabel {
    final parts = d['sentSegments'];
    return parts is int
        ? 'Sent as $parts SMS part${parts == 1 ? '' : 's'} (estimate).'
        : null;
  }

  /// The text as staff may see it: the private link is not shown.
  String get displayText => text.replaceAll(linkMark, '[private link]');

  /// The customer link, in plain words, or null when not applicable.
  String? get linkLabel => switch (d['linkState']) {
        'pending' => 'Includes a private customer link (made when sent).',
        'created' => 'Includes a private customer link.',
        'withdrawn_not_sent' => 'Its customer link was withdrawn because '
            'the message was not sent.',
        'omitted' => 'Sent without a customer link: the link address is not '
            'allowed for this mode.',
        'none' => switch (d['linkOmittedReason']) {
            'not_configured' => 'No customer link: the public address is '
                'not set up yet.',
            null => null,
            _ => 'No customer link: the public address setting is not usable '
                'for this mode.',
          },
        _ => null,
      };

  /// The text message mode it was created in (older messages: simulated).
  String get mode => _s(d['mode']) ?? 'simulated';
  String? get testApprovedByName => _s(d['testApprovedByName']);
  DateTime? get testApprovedAt => _t(d['testApprovedAt']);

  /// A test-mode message that waits for the owner's explicit approval.
  bool get awaitingApproval =>
      status == 'queued' && mode == 'test' && testApprovedAt == null;

  /// No longer queued or being sent.
  bool get settled => status != 'queued' && status != 'processing';

  String get kindLabel =>
      messageKindLabel(kind) + (resendOf != null ? ' (resent copy)' : '');

  String get statusLabel => switch (status) {
        'queued' when awaitingApproval => 'Held for owner approval (test)',
        'queued' => reason == null ? 'Queued' : 'Waiting to retry',
        'processing' => 'Sending',
        'accepted' => simulated ? 'Simulated (not sent)'
            : 'Accepted by provider',
        'delivered' => 'Delivered',
        'failed' => 'Failed',
        'unknown' => 'Outcome unknown',
        'skipped' => 'Not sent',
        _ => 'Status not recorded',
      };

  /// Plain-language explanation of the status.
  String get explanation {
    if (status == 'accepted' && reason == null) {
      return simulated
          ? 'Simulated only: no text message was sent to the passenger.'
          : 'The provider accepted it. Notify.lk does not report whether '
              'it reached the phone.';
    }
    if (awaitingApproval) {
      return 'Test mode: nothing is sent to Notify.lk until the owner '
          'presses "Send this test message" for this message.';
    }
    if (status == 'queued' && reason == null) {
      return 'Waiting to be sent.';
    }
    if (status == 'processing') return 'Being sent now.';
    return explainReason(reason);
  }

  /// "1 SMS part (estimate; standard text, 159 characters)".
  String get lengthLabel => '$segments SMS part${segments == 1 ? '' : 's'} '
      '(estimate; ${unicode ? 'Unicode' : 'standard'} text, $units '
      'characters). The provider may count differently.';

  String get timeLabel => 'Queued ${formatFriendlyTime(createdAt)}'
      '${finishedAt == null ? '' : ' · Finished '
          '${formatFriendlyTime(finishedAt)}'}';
}

const _unknownOutcome = 'No clear answer from the provider: it may or may '
    'not have been sent. It is not retried automatically, to avoid a '
    'duplicate. The owner should check the Notify.lk log.';

/// Safe wording for each server reason code.
String explainReason(String? reason) => switch (reason) {
      null => '',
      'not_mobile' => 'Not sent: the phone number is not a Sri Lankan '
          'mobile number.',
      'superseded_cancelled' => 'Not sent: the booking was cancelled before '
          'this confirmation went out.',
      'departed' => 'Not sent: the trip had already departed.',
      'expired' => 'Not sent: it waited too long (over 6 hours). Resend it '
          'if it is still useful.',
      'booking_missing' => 'Not sent: the booking could not be found.',
      'production_disabled' => 'Not sent: real sending is not enabled '
          'here.',
      'daily_limit_reached' => "Not sent: today's text message limit was "
          'reached. Tell the passenger another way (call or WhatsApp), or '
          'resend it tomorrow if still useful.',
      'settings_invalid' => 'Not sent: the text message settings on the '
          'server are invalid.',
      'mode_changed' => 'Not sent: it was created under different text '
          'message settings (for example before or after test mode). Send '
          'it again on purpose if it is still needed.',
      'not_test_recipient' => 'Not sent: test mode sends only to approved '
          'test numbers.',
      'test_limit_reached' => "Not sent: today's test sending limit was "
          'reached.',
      'declined_by_owner' => 'Not sent: the owner chose not to send this '
          'test message.',
      'not_configured' => 'Failed: the Notify.lk settings on the server are '
          'incomplete.',
      'invalid_number' => 'Failed: the provider refused the phone number.',
      'insufficient_credit' => 'Failed: not enough SMS credit on the '
          'provider account.',
      'sender_id_rejected' => 'Failed: the provider refused the sender name.',
      'provider_auth' => 'Failed: the provider did not accept the account '
          'details.',
      'provider_rejected' => 'Failed: the provider refused the message.',
      'retries_exhausted' => 'Failed: the provider could not take it after '
          'several tries.',
      'rate_limited' => 'The provider asked to slow down; it will be tried '
          'again.',
      'provider_unavailable' => 'The provider was unavailable; it will be '
          'tried again.',
      'network_unreachable' => 'The provider could not be reached; it will '
          'be tried again.',
      'confirmed_in_provider_log' => 'The owner found it in the Notify.lk '
          'log.',
      'not_in_provider_log' => 'The owner found it is not in the Notify.lk '
          'log. It can be resent on purpose.',
      'interrupted' || 'timeout' || 'connection_lost' || 'response_lost' ||
      'unreadable_response' || 'unrecognized_response' ||
      'worker_error' => _unknownOutcome,
      _ when reason.startsWith('http_') => _unknownOutcome,
      _ => 'See the owner for details.',
    };

/// Status filters for the owner's queue (null = all).
const messageStatusFilters = <({String? value, String label})>[
  (value: null, label: 'All'),
  (value: 'queued', label: 'Queued'),
  (value: 'processing', label: 'Sending'),
  (value: 'accepted', label: 'Accepted'),
  (value: 'unknown', label: 'Outcome unknown'),
  (value: 'failed', label: 'Failed'),
  (value: 'skipped', label: 'Not sent'),
];
