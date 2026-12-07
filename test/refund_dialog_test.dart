import 'package:anr_travels/models/booking.dart';
import 'package:anr_travels/refund_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opens [RefundDialog] on a screen of [size] and returns the dialog result.
Future<RefundEntry?> Function() openDialog(WidgetTester tester,
    RefundAction action, {Size size = const Size(1280, 900)}) {
  RefundEntry? result;
  var closed = false;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return () async {
    await tester.pumpWidget(MaterialApp(home: Builder(
      builder: (context) => Scaffold(body: Center(child: TextButton(
        onPressed: () async {
          result = await showDialog<RefundEntry>(context: context,
              builder: (_) => RefundDialog(action: action,
                  passengerName: 'Fathima', refundedMinor: 100000,
                  remainingMinor: 220000));
          closed = true;
        },
        child: const Text('open'),
      ))),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return closed ? result : null;
  };
}

Finder recordButton() => find.ancestor(
    of: find.textContaining(RegExp(r'^Record')),
    matching: find.byType(FilledButton));

bool enabled(WidgetTester tester, Finder f) =>
    tester.widget<FilledButton>(f).onPressed != null;

void main() {
  testWidgets('"Return full balance" prefills the remaining balance and '
      'records nothing until confirmed', (tester) async {
    await openDialog(tester, RefundAction.fullBalance)();
    expect(find.text('Return the full remaining balance'), findsOneWidget);
    expect(find.text('Remaining refund due: Rs. 2,200.00'), findsOneWidget);
    expect(find.widgetWithText(TextField, '2200.00'), findsOneWidget);
    expect(find.text('Will record Rs. 2,200.00 returned by cash. Still to '
        'return after this: Rs. 0.00.'), findsOneWidget);
    // Not confirmed yet: the record button is disabled.
    expect(enabled(tester, recordButton()), isFalse);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    expect(enabled(tester, recordButton()), isTrue);
    expect(find.text('Record Rs. 2,200.00 returned'), findsOneWidget);
  });

  testWidgets('Confirmed entry returns amount, method and reference',
      (tester) async {
    RefundEntry? entry;
    await tester.pumpWidget(MaterialApp(home: Builder(
      builder: (context) => Scaffold(body: TextButton(
        onPressed: () async => entry = await showDialog<RefundEntry>(
            context: context,
            builder: (_) => const RefundDialog(action: RefundAction.part,
                passengerName: 'Fathima', refundedMinor: 100000,
                remainingMinor: 220000)),
        child: const Text('open'),
      )),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1000');
    await tester.tap(find.text('Bank'));
    await tester.pump();
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    // Bank needs a reference before it can be recorded.
    expect(enabled(tester, recordButton()), isFalse);
    await tester.enterText(find.byType(TextField).last, ' BOC-77 ');
    await tester.pump();
    expect(find.text('Will record Rs. 1,000.00 returned by bank transfer. '
        'Still to return after this: Rs. 1,200.00.'), findsOneWidget);
    await tester.tap(recordButton());
    await tester.pumpAndSettle();
    expect(entry?.amountMinor, 100000);
    expect(entry?.method, 'bank');
    expect(entry?.reference, 'BOC-77');
  });

  testWidgets('Invalid amounts are explained and cannot be recorded',
      (tester) async {
    await openDialog(tester, RefundAction.part)();
    await tester.tap(find.byType(Checkbox));
    for (final (input, message) in [
      ('0', 'Enter an amount above zero.'),
      ('2200.01', 'No more than Rs. 2,200.00.'),
      ('1,000', 'Use numbers only, at most two decimal places, no commas.'),
      ('10.555', 'Use numbers only, at most two decimal places, no commas.'),
      ('-5', 'Use numbers only, at most two decimal places, no commas.'),
    ]) {
      await tester.enterText(find.byType(TextField).first, input);
      await tester.pump();
      expect(find.text(message), findsOneWidget, reason: input);
      expect(enabled(tester, recordButton()), isFalse, reason: input);
    }
  });

  testWidgets('Dialog and shortcut buttons fit a phone screen',
      (tester) async {
    await openDialog(tester, RefundAction.part,
        size: const Size(360, 640))();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(
      width: 300,
      child: RefundActionButtons(enabled: true, onPart: () {},
          onFullBalance: () {}),
    ))));
    expect(tester.takeException(), isNull);
    expect(find.text('Return part'), findsOneWidget);
    expect(find.text('Return full balance'), findsOneWidget);
  });

  test('Refund status wording follows the remaining balance', () {
    Booking b(String status, int refunded, {int paid = 320000}) =>
        Booking.fromMap('id', {
          'tripId': 't', 'passengerName': 'P', 'phone': '+94771234567',
          'seats': [1], 'status': 'cancelled', 'totalMinor': 320000,
          'paidMinor': paid, 'paymentStatus': 'paid', 'testOnly': true,
          'refundDueMinor': paid, 'refundedMinor': refunded,
          'refundStatus': status,
        });
    expect(b('pending', 0).refundSummary,
        'Refund pending: Rs. 3,200.00 to return');
    expect(b('partially_refunded', 100000).refundSummary,
        'Partially refunded: Rs. 1,000.00 returned, Rs. 2,200.00 still to '
        'return');
    expect(b('partially_refunded', 100000).refundPending, isTrue);
    expect(b('refunded', 320000).refundSummary,
        'Refunded in full: Rs. 3,200.00');
    expect(b('refunded', 320000).refundPending, isFalse);
    expect(b('not_required', 0, paid: 0).refundSummary,
        'No refund required (nothing was received)');
  });
}
