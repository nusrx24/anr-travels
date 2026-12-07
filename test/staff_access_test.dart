import 'dart:io';
import 'package:anr_travels/staff/staff_access.dart';
import 'package:anr_travels/staff/staff_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

StaffAccess coworker(Map<String, bool> permissions, {bool active = true}) =>
    StaffAccess.fromProfile('u1', {'role': 'coworker', 'active': active,
      'name': 'Ravi', 'permissions': permissions});

void main() {
  test('Owners can do everything; disabled owners nothing', () {
    final owner = StaffAccess.fromProfile('o', {'role': 'owner',
      'active': true});
    final off = StaffAccess.fromProfile('o', {'role': 'owner',
      'active': false});
    for (final p in StaffAccess.all) {
      expect(owner.can(p.key), isTrue);
      expect(off.can(p.key), isFalse);
    }
    expect(owner.isOwner, isTrue);
  });

  test('A coworker only has the permissions assigned, with dependencies', () {
    final cashier = coworker({'viewBookings': true, 'cancelBookings': true});
    expect(cashier.can(StaffAccess.cancelBookings), isTrue);
    expect(cashier.can(StaffAccess.recordRefunds), isFalse);
    expect(cashier.deny(StaffAccess.recordRefunds),
        'You do not have permission to record refunds (part or full). '
        'Ask the owner.');
    expect(cashier.isOwner, isFalse);
    // Without its dependency a permission is unusable.
    expect(coworker({'createBookings': true}).can(StaffAccess.createBookings),
        isFalse);
    expect(coworker({}).canSeeTrips, isFalse);
    expect(coworker({'manageFleet': true}).canSeeTrips, isTrue);
    expect(coworker({'viewBookings': true}, active: false)
        .can(StaffAccess.viewBookings), isFalse);
  });

  test('Malformed permission values are ignored, not trusted', () {
    final s = StaffAccess.fromProfile('u', {'role': 'coworker',
      'active': true, 'permissions': {'viewBookings': 'yes', 5: true}});
    expect(s.can(StaffAccess.viewBookings), isFalse);
  });

  test('App permission list matches the server list', () {
    final server = File('functions/src/permissions.ts').readAsStringSync();
    for (final p in StaffAccess.all) {
      expect(server, contains('"${p.key}"'), reason: p.key);
      for (final needed in p.requires) {
        expect(RegExp('${p.key}: \\["$needed"\\]').hasMatch(server), isTrue,
            reason: '${p.key} requires $needed');
      }
    }
  });

  testWidgets('Screens rebuild when the owner changes permissions',
      (tester) async {
    final notifier = ValueNotifier<StaffAccess?>(coworker({}));
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => ValueListenableBuilder<StaffAccess?>(
        valueListenable: notifier,
        builder: (context, access, _) =>
            StaffAccessScope(access: access, child: child!),
      ),
      home: Builder(builder: (context) => Text(
          StaffAccess.of(context).can(StaffAccess.recordRefunds)
              ? 'refunds allowed' : 'refunds blocked')),
    ));
    expect(find.text('refunds blocked'), findsOneWidget);
    notifier.value = coworker({'viewBookings': true, 'recordRefunds': true});
    await tester.pump();
    expect(find.text('refunds allowed'), findsOneWidget);
    notifier.value = null; // signed out / disabled
    await tester.pump();
    expect(find.text('refunds blocked'), findsOneWidget);
  });

  test('Staff history describes each change in plain words', () {
    expect(StaffHistory.describe({'action': 'staff_created',
      'actorName': 'Nusair', 'targetName': 'Ravi'}),
        'Nusair added Ravi (no permissions)');
    expect(StaffHistory.describe({'action': 'staff_disabled',
      'actorName': 'Nusair', 'targetName': 'Ravi'}),
        'Nusair turned access OFF for Ravi');
    expect(StaffHistory.describe({'action': 'staff_access_changed',
      'actorName': 'Nusair', 'targetName': 'Ravi',
      'before': {'role': 'coworker', 'permissions': {'viewBookings': true}},
      'after': {'role': 'coworker', 'permissions': {'viewBookings': true,
        'createBookings': true}}}),
        'Nusair changed Ravi: + Create bookings');
  });
}
