import 'package:anr_travels/history/booking_history.dart';
import 'package:anr_travels/messages/customer_link_card.dart';
import 'package:anr_travels/messages/sms_message.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Staff never see the link token; the link state is explained', () {
    final m = SmsMessage('x', {
      'text': 'Booking confirmed!\nANR Travels\nBooking: X\n'
          'View your booking:\n'
          'https://book.example.lk/t/#${SmsMessage.linkMark}\n\n'
          'Thank you for travelling with ANR!',
      'linkState': 'pending', 'status': 'queued',
    });
    expect(m.displayText, contains('View your booking:\n'
        'https://book.example.lk/t/#[private link]\n'));
    expect(m.linkLabel, contains('made when sent'));
    expect(SmsMessage('y', {'linkState': 'none',
      'linkOmittedReason': 'not_configured'}).linkLabel,
        contains('not set up yet'));
    expect(SmsMessage('z', {'linkState': 'withdrawn_not_sent'}).linkLabel,
        contains('withdrawn'));
    expect(SmsMessage('o', {}).linkLabel, isNull);
  });

  test('Short links are described, never shown', () {
    expect(SmsMessage('a', {'shortLinkState': 'shortened',
      'shortLinkBy': 'tinyurl', 'sentSegments': 1}).shortLinkLabel,
        'The link was sent as a TinyURL short link.');
    expect(SmsMessage('a', {'shortLinkState': 'shortened',
      'shortLinkBy': 'simulated'}).shortLinkLabel, contains('simulated'));
    expect(SmsMessage('b', {'shortLinkState': 'failed_full_link_sent'})
        .shortLinkLabel, contains('full customer link was sent'));
    expect(SmsMessage('c', {'shortLinkState': 'not_used'}).shortLinkLabel,
        isNull);
    expect(SmsMessage('d', {'sentSegments': 1}).sentLengthLabel,
        'Sent as 1 SMS part (estimate).');
    expect(SmsMessage('e', {}).sentLengthLabel, isNull);
  });

  test('A shared link uses the configured address, else the local demo page',
      () {
    expect(customerLinkUrl({'url': 'https://book.example.lk/t/#abc',
      'token': 'abc'}), 'https://book.example.lk/t/#abc');
    expect(customerLinkUrl({'url': null, 'token': 'tok'}),
        'http://127.0.0.1:5001/demo-anr-travels/us-central1/customerPage/#tok');
    expect(customerLinkUrl({'url': null}), isNull);
  });

  test('Link creation and revocation read clearly in the history', () {
    final made = describeEvent('customer_link_c1', {
      'action': 'customer_link_created', 'actorName': 'Nusair',
      'expiresAt': Timestamp.fromDate(DateTime.utc(2027, 1, 8, 4, 30)),
    });
    expect(made.title, 'Nusair created a customer link to share');
    expect(made.details, ['Valid until 8 Jan 2027, 10:00 AM']);
    final revoked = describeEvent('customer_links_revoked_v1', {
      'action': 'customer_links_revoked', 'actorName': 'Nusair',
      'revokedCount': 3,
    });
    expect(revoked.details, ['3 link(s) stopped working']);
  });
}
