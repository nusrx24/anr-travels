import 'package:anr_travels/buses_screen.dart';
import 'package:anr_travels/common/anr_theme.dart';
import 'package:anr_travels/fleet/bus_crew_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('BusCrewMember formats local phone and matches search queries', () {
    const member = BusCrewMember(name: 'A. Jiffry', phone: '+94778775252');
    expect(member.isEmpty, isFalse);
    expect(member.displayPhone, '0778775252');
    expect(member.matchesQuery('jiffry'), isTrue);
    expect(member.matchesQuery('0778775252'), isTrue);
    expect(member.matchesQuery('+94778775252'), isTrue);
    expect(member.matchesQuery('0711111111'), isFalse);

    const empty = BusCrewMember();
    expect(empty.isEmpty, isTrue);
    expect(empty.displayPhone, '');
  });

  testWidgets(
      'AddBusScreen creates bus with separate driver and conductor profiles '
      'on 320px narrow phone', (tester) async {
    tester.view.physicalSize = const Size(320, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    BusProfile? saved;

    await tester.pumpWidget(
      MaterialApp(
        theme: anrTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.25),
          ),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  saved = await Navigator.of(context).push<BusProfile>(
                    MaterialPageRoute(
                      builder: (_) => const AddBusScreen(
                        existingRegistrations: ['NP-1001'],
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Driver profile'), findsOneWidget);
    expect(find.text('Conductor profile'), findsOneWidget);
    expect(find.text('CREW PROFILES'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Registration number'),
      'NJ-5252',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Bus display name'),
      'ANR Nightliner',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Passenger seat count'),
      '49',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Driver name'),
      'M. Kamal',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Driver phone number'),
      '12345',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Conductor name'),
      'A. Jiffry',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Conductor number'),
      '077 877 5252',
    );

    final submitBtn = find.widgetWithText(FilledButton, 'Add coach to fleet');
    await tester.scrollUntilVisible(
      submitBtn,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    final driverPhoneField =
        find.widgetWithText(TextFormField, 'Driver phone number');
    await tester.scrollUntilVisible(
      driverPhoneField,
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Use a valid number: 0771234567 or +94771234567'),
        findsOneWidget);
    expect(saved, isNull);

    await tester.enterText(driverPhoneField, '+94 71 234 5678');
    await tester.scrollUntilVisible(
      submitBtn,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(saved, isNotNull);
    expect(saved!.registration, 'NJ-5252');
    expect(saved!.name, 'ANR Nightliner');
    expect(saved!.seatCount, 49);
    expect(saved!.driver.name, 'M. Kamal');
    expect(saved!.driver.phone, '+94712345678');
    expect(saved!.conductor.name, 'A. Jiffry');
    expect(saved!.conductor.phone, '0778775252');
  });

  testWidgets('AddBusScreen edits existing bus and crew while locking reg/seats',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    const existing = BusProfile(
      registration: 'EP-5226',
      name: 'ANR Star',
      isAc: false,
      seatCount: 54,
      driver: BusCrewMember(name: 'Raja', phone: '+94771112233'),
      conductor: BusCrewMember(name: 'Safa', phone: '0769998877'),
    );

    BusProfile? updated;

    await tester.pumpWidget(
      MaterialApp(
        theme: anrTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  updated = await Navigator.of(context).push<BusProfile>(
                    MaterialPageRoute(
                      builder: (_) => const AddBusScreen(
                        existingRegistrations: ['EP-5226'],
                        initialBus: existing,
                      ),
                    ),
                  );
                },
                child: const Text('Edit'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    expect(find.text('Edit Coach & Crew'), findsOneWidget);

    final regField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Registration number'),
    );
    final seatsField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Passenger seat count'),
    );
    expect(regField.enabled, isFalse);
    expect(seatsField.enabled, isFalse);
    expect(find.text('0771112233'), findsOneWidget);
    expect(find.text('0769998877'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Conductor number'),
      '0778775252',
    );
    final saveBtn = find.widgetWithText(FilledButton, 'Save coach & crew');
    await tester.scrollUntilVisible(
      saveBtn,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(updated, isNotNull);
    expect(updated!.registration, 'EP-5226');
    expect(updated!.seatCount, 54);
    expect(updated!.isAc, isFalse);
    expect(updated!.driver.name, 'Raja');
    expect(updated!.driver.phone, '0771112233');
    expect(updated!.conductor.name, 'Safa');
    expect(updated!.conductor.phone, '0778775252');
  });

  testWidgets(
      'CrewAssignmentRow renders light & dark crew badges cleanly at 320px '
      'and triggers edit callback', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final crew = BusCrewAssignment.fromMap({
      'driverName': 'M. Kamal',
      'driverPhone': '+94711112222',
      'conductorName': 'A. Jiffry',
      'conductorPhone': '+94778775252',
    });
    var edited = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: anrTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.25)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              CrewAssignmentRow(crew: crew, onEdit: () => edited++),
              const SizedBox(height: 16),
              Container(
                color: AnrColors.navy,
                padding: const EdgeInsets.all(14),
                child: CrewAssignmentRow(crew: crew, dark: true),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('M. Kamal · 0711112222'), findsNWidgets(2));
    expect(find.textContaining('A. Jiffry · 0778775252'), findsNWidgets(2));

    await tester.tap(find.text('Edit crew'));
    await tester.pumpAndSettle();
    expect(edited, 1);
  });

  testWidgets(
      'showEditTripCrewDialog edits crew cleanly on 320px phone without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    BusCrewAssignment? updated;
    const initial = BusCrewAssignment(
      driver: BusCrewMember(name: 'M. Kamal', phone: '+94771112233'),
      conductor: BusCrewMember(name: 'A. Jiffry', phone: ''),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: anrTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.2)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  updated = await showEditTripCrewDialog(
                    context,
                    tripId: 'trip_1',
                    initial: initial,
                    saveRemote: false,
                  );
                },
                child: const Text('Edit trip crew'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Edit trip crew'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Conductor number'),
      '077 877 5252',
    );
    await tester.tap(find.text('Save crew'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(updated, isNotNull);
    expect(updated!.driver.name, 'M. Kamal');
    expect(updated!.driver.phone, '0771112233');
    expect(updated!.conductor.name, 'A. Jiffry');
    expect(updated!.conductor.phone, '0778775252');
  });
}

