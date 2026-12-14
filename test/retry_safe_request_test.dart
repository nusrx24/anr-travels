import 'package:anr_travels/common/server.dart';
import 'package:anr_travels/fleet/trip_finance_screen.dart'
    show attendanceOnlyCategories, expenseCategoryLabels;
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';

FirebaseFunctionsException answer(String code) =>
    FirebaseFunctionsException(code: code, message: 'Server said $code');

void main() {
  test('After an unclear answer, Save again reuses the request ID', () {
    final request = RetrySafeRequest();
    final first = request.id;
    expect(request.id, first);
    for (final code in ['unavailable', 'deadline-exceeded', 'internal',
      'unknown', 'cancelled']) {
      expect(request.failed(answer(code)), RetrySafeRequest.unknownOutcome);
      expect(request.id, first, reason: code);
    }
    // A clear refusal: the next save is a new request.
    expect(request.failed(answer('invalid-argument')),
        'Server said invalid-argument');
    expect(request.id, isNot(first));
  });

  test('Driver and conductor pay is not offered as a separate expense', () {
    final offered = expenseCategoryLabels.keys
        .where((k) => !attendanceOnlyCategories.contains(k));
    expect(offered, isNot(contains('driver_wage')));
    expect(offered, isNot(contains('conductor_wage')));
    expect(offered, containsAll(['fuel', 'toll', 'crew_allowance']));
    // Existing wage entries still show their names.
    expect(expenseCategoryLabels['driver_wage'], 'Driver wage');
  });
}
