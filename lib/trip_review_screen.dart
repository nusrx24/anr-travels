import 'package:flutter/material.dart';
import 'booking_screen.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'common/app_environment.dart';
import 'common/format.dart';
import 'staff/staff_access.dart';
import 'common/server.dart';

class TripReviewScreen extends StatefulWidget {
  const TripReviewScreen({super.key, required this.tripId});
  final String tripId;

  @override
  State<TripReviewScreen> createState() => _TripReviewScreenState();
}

class _TripReviewScreenState extends State<TripReviewScreen> {
  bool loading = true;
  bool saving = false;
  bool layoutConfirmed = false;
  bool availabilityConfirmed = false;
  bool opened = false;
  String? error;
  Map<String, dynamic>? trip;
  Map<String, dynamic>? bus;
  Map<String, dynamic>? route;
  Map<String, dynamic>? layout;
  List<int> cells = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  String time(Timestamp value) => formatSriLankaDateTime(value.toDate());

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
      trip = null;
      layoutConfirmed = false;
      availabilityConfirmed = false;
    });
    try {
      final db = FirebaseFirestore.instance;
      const source = GetOptions(source: Source.server);
      final published = await db.collection('trips').doc(widget.tripId).get(source);
      Map<String, dynamic>? t;
      Map<String, dynamic>? b;
      Map<String, dynamic>? r;
      Map<String, dynamic>? l;
      if (published.exists) {
        t = published.data()!;
        b = Map<String, dynamic>.from(t['bus'] as Map);
        r = Map<String, dynamic>.from(t['route'] as Map);
        l = Map<String, dynamic>.from(t['layout'] as Map);
      } else {
        t = (await db.collection('trip_drafts').doc(widget.tripId).get(source)).data();
        if (t == null) throw StateError('Trip draft not found.');
        b = (await db.collection('buses').doc(t['busId'] as String).get(source)).data();
        r = (await db.collection('routes').doc(t['routeId'] as String).get(source)).data();
        l = (await db.collection('bus_layout_drafts')
            .doc(t['busId'] as String).get(source)).data();
      }
      if (b == null || r == null || l == null) {
        throw StateError('Save the bus, route, and seat-layout draft first.');
      }
      final raw = l['cells'];
      if (l['columns'] != 6 || raw is! List || raw.isEmpty ||
          raw.length > 180 || raw.length % 6 != 0 ||
          raw.any((n) => n is! int || n < 0 || n > 999)) {
        throw StateError('The layout is invalid. Correct and save its draft.');
      }
      final numbers = List<int>.from(raw);
      final seats = numbers.where((n) => n > 0).toList();
      final capacity = published.exists ? t['seatCount'] : b['seatCount'];
      if (seats.length != capacity || seats.toSet().length != seats.length ||
          l['seatCount'] != capacity || l['revision'] is! int) {
        throw StateError('Seat count or numbering is invalid. Correct the layout.');
      }
      if (!mounted) return;
      setState(() {
        trip = t;
        bus = b;
        route = r;
        layout = l;
        cells = numbers;
        opened = published.exists;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        error = e is StateError ? e.message.toString() :
            'Could not load the review. Check your connection and permissions.';
      });
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> openTrip() async {
    if (saving || opened || !operationsEnabled ||
        !layoutConfirmed || !availabilityConfirmed) {
      return;
    }
    setState(() { saving = true; error = null; });
    try {
      await serverAction('openTrip')
          .call(<String, dynamic>{
        'tripId': widget.tripId,
        'layoutRevision': layout!['revision'],
        'confirmedLayout': true,
        'confirmedAvailability': true,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(isProductionBuild
            ? 'Trip opened. Its seat layout is now fixed.'
            : 'Test trip opened. Its seat layout is now fixed.'),
      ));
      await load();
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() => error = '${e.message ?? 'Could not confirm opening.'} '
          '(${e.code})\nYou may retry safely or reload to check the result.');
    } catch (_) {
      if (!mounted) return;
      setState(() => error = 'Could not confirm opening. Reload or retry; '
          'the same trip will not be created twice.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(
          title: Text(opened
              ? (isProductionBuild ? 'Opened trip' : 'Opened test trip')
              : 'Review trip'),
          actions: [IconButton(
            onPressed: loading || saving ? null : load,
            tooltip: 'Reload', icon: const Icon(Icons.refresh),
          )],
        ),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : Center(child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    if (trip != null) ...[
                      Text(route!['name'] as String,
                          style: Theme.of(context).textTheme.headlineSmall),
                      Text('${bus!['name']} · ${bus!['registration']}'),
                      Text((route!['stops'] as List).join(' → ')),
                      const SizedBox(height: 12),
                      Text('Departure: ${time(trip!['departureAt'] as Timestamp)}'),
                      Text('Arrival: ${time(trip!['arrivalAt'] as Timestamp)}'),
                      const Text('All times are Sri Lankan time.'),
                      Text('Fare per seat: '
                          '${formatMoney(trip!['fareMinor'] as int)}'),
                      const SizedBox(height: 16),
                      Text('${layout!['seatCount']} seats · '
                          'layout revision ${layout!['revision']}'),
                      const SizedBox(height: 12),
                      const Center(child: Text('FRONT OF BUS ↑')),
                      const SizedBox(height: 8),
                      for (int row = 0; row < cells.length ~/ 6; row++)
                        Row(children: [
                          for (int col = 0; col < 6; col++)
                            Expanded(child: Padding(
                              padding: const EdgeInsets.all(3),
                              child: SizedBox(height: 48,
                                child: cells[row * 6 + col] == 0
                                    ? const Center(child: Text('—'))
                                    : DecoratedBox(
                                        decoration: BoxDecoration(
                                          border: Border.all(color:
                                              Theme.of(context).colorScheme.outline),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Center(child: Text(
                                          cells[row * 6 + col].toString().padLeft(2, '0'),
                                        )),
                                      ),
                              ),
                            )),
                        ]),
                      const Center(child: Text('BACK OF BUS')),
                      const SizedBox(height: 20),
                      if (opened) ...[
                        const Text('This trip uses its saved seat layout.'),
                        const SizedBox(height: 12),
                        if (!StaffAccess.of(context)
                            .can(StaffAccess.viewBookings))
                          Text(StaffAccess.of(context)
                              .deny(StaffAccess.viewBookings)!),
                        FilledButton.icon(
                          onPressed: operationsEnabled && StaffAccess.of(context)
                              .can(StaffAccess.viewBookings)
                              ? () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) =>
                              BookingScreen(tripId: widget.tripId)),
                          ) : null,
                          icon: const Icon(Icons.event_seat),
                          label: const Text('Passenger bookings'),
                        ),
                      ]
                      else ...[
                        if ((trip!['departureAt'] as Timestamp)
                            .toDate()
                            .isBefore(DateTime.now())) ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .errorContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              'This trip draft\'s departure time has already '
                              'passed. Create a new trip draft with a future '
                              'departure date and time before opening bookings.',
                              style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onErrorContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        Text(isProductionBuild
                            ? 'The server checks for overlapping opened trips '
                                'and requires at least 30 minutes between '
                                'them. Maintenance, positioning, and travel '
                                'time to the departure point require your '
                                'manual check.'
                            : 'Local test only. The server checks for '
                                'overlapping opened trips and requires at '
                                'least 30 minutes between them. Maintenance, '
                                'positioning, and travel time to the departure '
                                'point require your manual check.'),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: layoutConfirmed,
                          onChanged: saving ? null : (v) => setState(() =>
                              layoutConfirmed = v ?? false),
                          title: Text(isProductionBuild
                              ? 'I reviewed this layout, seat numbers, aisles '
                                  'and doors for this trip.'
                              : 'I reviewed this layout, seat numbers, aisles '
                                  'and doors for this test trip.'),
                        ),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: availabilityConfirmed,
                          onChanged: saving ? null : (v) => setState(() =>
                              availabilityConfirmed = v ?? false),
                          title: const Text('I checked that the bus is '
                              'serviceable and can reach the departure point '
                              'on time, including turnaround and repositioning.'),
                        ),
                        if (!operationsEnabled)
                          const Text('This feature is not available in this version.'),
                        if (!StaffAccess.of(context)
                            .can(StaffAccess.manageFleet))
                          Text(StaffAccess.of(context)
                              .deny(StaffAccess.manageFleet)!),
                        FilledButton.icon(
                          onPressed: saving || !operationsEnabled || !layoutConfirmed ||
                              !availabilityConfirmed ||
                              (trip!['departureAt'] as Timestamp)
                                  .toDate()
                                  .isBefore(DateTime.now()) ||
                              !StaffAccess.of(context)
                                  .can(StaffAccess.manageFleet)
                              ? null : openTrip,
                          icon: const Icon(Icons.lock_open),
                          label: Text(saving
                              ? 'Checking and opening…'
                              : isProductionBuild
                                  ? 'Open bookings'
                                  : 'Open bookings — local test'),
                        ),
                      ],
                    ],
                    if (error != null) ...[
                      const SizedBox(height: 16),
                      Text(error!, style: TextStyle(color:
                          Theme.of(context).colorScheme.error)),
                      TextButton(onPressed: saving ? null : load,
                          child: const Text('Reload review')),
                    ],
                  ],
                ),
              )),
      ),
    );
  }
}
