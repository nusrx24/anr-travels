import 'package:anr_travels/staff/set_password_screen.dart';
import 'package:anr_travels/staff/staff_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A setup link points at the app and carries only the code', () {
    final link = passwordSetupLink('CODE-123');
    final uri = Uri.parse(link);
    expect(uri.queryParameters, {'mode': 'resetPassword',
      'oobCode': 'CODE-123'});
    expect(setupCodeFromUrl(uri), 'CODE-123');
    expect(link, isNot(contains('newPassword')));
  });

  test('Only a password setup link opens the setup page', () {
    expect(setupCodeFromUrl(Uri.parse('http://x/?mode=resetPassword')),
        isNull);
    expect(setupCodeFromUrl(Uri.parse('http://x/?mode=verifyEmail&oobCode=a')),
        isNull);
    expect(setupCodeFromUrl(Uri.parse('http://x/')), isNull);
  });

  test('Password rules', () {
    bool ok(String p) => passwordChecks(p).every((c) => c.met);
    expect(ok('Ravi2026'), isTrue);
    expect(ok('short1'), isFalse);
    expect(ok('lettersonly'), isFalse);
    expect(ok('12345678'), isFalse);
  });

  test('Invalid, expired, used and disabled links are explained', () {
    expect(setupLinkProblem('expired-action-code'),
        'This setup link has expired. Ask the owner for a new one.');
    expect(setupLinkProblem('invalid-action-code'),
        contains('not valid or has already been used'));
    expect(setupLinkProblem('user-disabled'),
        contains('This account is turned off'));
  });

  test('Issuing a setup link is described without the link', () {
    expect(StaffHistory.describe({'action': 'staff_setup_link_issued',
      'actorName': 'Nusair', 'targetName': 'Ravi'}),
        'Nusair issued a new password setup link for Ravi');
  });
}
