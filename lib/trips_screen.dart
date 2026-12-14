import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'booking_screen.dart';
import 'common/anr_theme.dart';
import 'common/app_environment.dart';
import 'common/format.dart';
import 'common/seat_availability.dart';
import 'fleet/bus_crew_widgets.dart';
import 'fleet/trip_finance_screen.dart';
import 'trip_review_screen.dart';
import 'staff/staff_access.dart';

// All business times are Sri Lankan time; see common/format.dart.
String formatSriLankaTime(Timestamp timestamp) =>
    formatSriLankaDateTime(timestamp.toDate());

/// Upcoming trips first (soonest at the top), then past trips (most recent
/// first). Trips without a departure time go last.
List<T> upcomingFirst<T extends DocumentSnapshot<Map<String, dynamic>>>(
    List<T> trips, DateTime now) {
  DateTime? at(T t) => (t.data()?['departureAt'] as Timestamp?)?.toDate();
  final upcoming = trips.where((t) => at(t)?.isAfter(now) ?? false).toList()
    ..sort((a, b) => at(a)!.compareTo(at(b)!));
  final past = trips.where((t) => !(at(t)?.isAfter(now) ?? false)).toList()
    ..sort((a, b) {
      final x = at(a);
      final y = at(b);
      if (x == null || y == null) return x == null ? (y == null ? 0 : 1) : -1;
      return y.compareTo(x);
    });
  return [...upcoming, ...past];
}

class TripsScreen extends StatefulWidget {
  /// [visit] increases each time the Trips tab is opened; the list (and each
  /// trip's seat count and maintenance status) then reloads.
  const TripsScreen({super.key, this.visit = 0});
  final int visit;

  @override
  State<TripsScreen> createState() => _TripsScreenState();
}

class _TripsScreenState extends State<TripsScreen> {
  bool loading = true;
  String? error;

  List<QueryDocumentSnapshot<Map<String, dynamic>>> trips = [];
  Map<String, Map<String, dynamic>> openTrips = {};
  Map<String, Map<String, dynamic>> buses = {};
  Map<String, Map<String, dynamic>> routes = {};

  /// Changes on every load so seat counts and holds are fetched again.
  int loadCount = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(TripsScreen old) {
    super.didUpdateWidget(old);
    if (widget.visit != old.visit) load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
      loadCount++;
    });

    try {
      final db = FirebaseFirestore.instance;

      final results = await Future.wait([
        db.collection('trip_drafts')
            .orderBy('departureAt', descending: true)
            .limit(50)
            .get(const GetOptions(source: Source.server)),
        db.collection('buses')
            .get(const GetOptions(source: Source.server)),
        db.collection('routes')
            .get(const GetOptions(source: Source.server)),
        db.collection('trips')
            .orderBy('departureAt', descending: true)
            .limit(50)
            .get(const GetOptions(source: Source.server)),
      ]);

      if (!mounted) return;

      setState(() {
        // Upcoming trips first, soonest at the top (the next bus a caller
        // asks about), then past trips, most recent first.
        trips = upcomingFirst(results[0].docs, DateTime.now());
        buses = {
          for (final document in results[1].docs)
            document.id: document.data(),
        };
        routes = {
          for (final document in results[2].docs)
            document.id: document.data(),
        };
        openTrips = {
          for (final document in results[3].docs)
            document.id: document.data(),
        };
      });
    } catch (exception) {
      if (!mounted) return;

      setState(() {
        error = 'Could not load trips'
            '${exception is FirebaseException ? " (${exception.code})" : ""}. '
            'Check your connection and Firestore rules.';
      });
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> addTrip() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AddTripScreen(
          buses: buses,
          routes: {
            for (final entry in routes.entries)
              if (entry.value['active'] == true)
                entry.key: entry.value,
          },
        ),
      ),
    );

    if (mounted) await load();
  }

  Widget content() {
    if (loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: load,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    if (trips.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No trip drafts yet.\n'
            'Create a draft using a saved bus and route.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return LayoutBuilder(builder: (context, box) {
      // Desktop: two trip cards side by side; phone: one column.
      final columns = box.maxWidth >= 900 ? 2 : 1;
      final width = ((box.maxWidth.clamp(0, 1400) - 48 - 16 * (columns - 1)) /
          columns).floorToDouble();
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          Center(child: Wrap(spacing: 16, runSpacing: 14, children: [
            for (final doc in trips)
              SizedBox(width: width, child: tripCard(doc)),
          ])),
        ],
      );
    });
  }

  /// One trip: route, departure → arrival, bus, AC, fare, free seats and
  /// the next action (book seats, or review a draft).
  Widget tripCard(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final trip = doc.data();
    final bus = buses[trip['busId']];
    final route = routes[trip['routeId']];
    final stops = route == null
        ? <String>[]
        : List<String>.from(route['stops'] as List);
    final open = trip['status'] == 'open';
    final departure = trip['departureAt'] as Timestamp;
    final arrival = trip['arrivalAt'] as Timestamp;
    final access = StaffAccess.of(context);
    final text = Theme.of(context).textTheme;
    Widget time(Timestamp at, CrossAxisAlignment align) => Column(
          crossAxisAlignment: align,
          children: [
            Text(sriLankaClock(at.toDate()), style: const TextStyle(
                fontSize: 26, fontWeight: FontWeight.w800,
                color: AnrColors.navy)),
            Text(sriLankaDay(at.toDate()), style: const TextStyle(
                color: AnrColors.muted, fontWeight: FontWeight.w600)),
          ],
        );
    Future<void> openScreen(Widget screen) async {
      await Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => screen));
      if (mounted) await load();
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(
                route?['name'] as String? ?? 'Route unavailable',
                style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800,
                    color: AnrColors.navy),
              )),
              const SizedBox(width: 8),
              StatusPill(
                open
                    ? (isProductionBuild ? 'Open' : 'Open · local test')
                    : 'Draft · bookings closed',
                  good: open),
            ]),
            const SizedBox(height: 14),
            // Departure → arrival, read out as one sentence.
            Semantics(
              label: 'Departure ${formatSriLankaTime(departure)}, arrival '
                  '${formatSriLankaTime(arrival)}, Sri Lankan time',
              child: ExcludeSemantics(child: Row(children: [
                time(departure, CrossAxisAlignment.start),
                Expanded(child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Column(children: [
                    Text(travelTime(departure.toDate(), arrival.toDate()),
                        style: const TextStyle(color: AnrColors.muted,
                            fontSize: 12.5, fontWeight: FontWeight.w600)),
                    const Row(children: [
                      Icon(Icons.circle_outlined, size: 10,
                          color: AnrColors.blue),
                      Expanded(child: Divider(color: AnrColors.outline,
                          thickness: 1.4)),
                      Icon(Icons.directions_bus, size: 18,
                          color: AnrColors.blue),
                      Expanded(child: Divider(color: AnrColors.outline,
                          thickness: 1.4)),
                      Icon(Icons.circle, size: 10, color: AnrColors.blue),
                    ]),
                  ]),
                )),
                time(arrival, CrossAxisAlignment.end),
              ])),
            ),
            if (stops.length >= 2)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(children: [
                  Expanded(child: Text(stops.first, style: text.bodyMedium)),
                  Text(stops.last, style: text.bodyMedium),
                ]),
              ),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              InfoTag(Icons.directions_bus_outlined,
                  'Bus ${bus?['registration'] ?? "unavailable"}'),
              InfoTag(bus?['isAc'] == true ? Icons.ac_unit : Icons.air,
                  bus?['isAc'] == true ? 'AC' : 'Non-AC'),
              InfoTag(Icons.payments_outlined,
                  '${formatMoney(trip['fareMinor'] as int)} per seat'),
            ]),
            const SizedBox(height: 8),
            Builder(builder: (_) {
              final opened = openTrips[doc.id];
              final draftCrew = BusCrewAssignment.fromMap(trip);
              final crewSource = open && opened?['bus'] is Map
                  ? opened!['bus'] as Map
                  : open && trip['bus'] is Map
                      ? trip['bus'] as Map
                      : (!draftCrew.isEmpty ? trip : bus);
              final crew = BusCrewAssignment.fromMap(crewSource);
              return CrewAssignmentRow(
                crew: crew,
                onEdit: open &&
                        operationsEnabled &&
                        access.can(StaffAccess.manageFleet)
                    ? () async {
                        final res = await showEditTripCrewDialog(
                          context,
                          tripId: doc.id,
                          initial: crew,
                          saveRemote: true,
                        );
                        if (res != null && mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Trip crew updated.')),
                          );
                          await load();
                        }
                      }
                    : null,
              );
            }),
            if (open) ...[
              const SizedBox(height: 12),
              SeatAvailability(key: ValueKey('${doc.id}-$loadCount'),
                  tripId: doc.id),
              if (access.can(StaffAccess.viewReports) ||
                  access.can(StaffAccess.manageFleet))
                _tripFinanceStrip(openTrips[doc.id]),
            ],
            const SizedBox(height: 14),
            if (open)
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(
                  onPressed: operationsEnabled &&
                          access.can(StaffAccess.viewBookings)
                      ? () => openScreen(BookingScreen(tripId: doc.id))
                      : null,
                  icon: const Icon(Icons.event_seat),
                  label: const Text('Book seats'),
                ),
                if (access.can(StaffAccess.viewReports) ||
                    access.can(StaffAccess.manageFleet))
                  FilledButton.tonalIcon(
                    onPressed: () =>
                        openScreen(TripFinanceScreen(tripId: doc.id)),
                    icon: const Icon(Icons.trending_up_rounded, size: 18),
                    label: const Text('Crew & profit'),
                  ),
                OutlinedButton.icon(
                  onPressed: () =>
                      openScreen(TripReviewScreen(tripId: doc.id)),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('View opened trip'),
                ),
              ])
            else if (access.can(StaffAccess.manageFleet))
              FilledButton.icon(
                onPressed: () => openScreen(TripReviewScreen(tripId: doc.id)),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Review and open bookings'),
              )
            else
              const Text('Not open for bookings yet. Someone who manages '
                  'buses, routes and trips must open it.'),
          ],
        ),
      ),
    );
  }

  Widget _tripFinanceStrip(Map<String, dynamic>? opened) {
    if (opened == null) return const SizedBox.shrink();
    final fin = opened['financeSummary'] is Map
        ? opened['financeSummary'] as Map
        : const {};
    final att = opened['attendanceSummary'] is Map
        ? opened['attendanceSummary'] as Map
        : const {};
    final crewSpend = (fin['crewSpendMinor'] as num?)?.toInt() ?? 0;
    final totalExp = (fin['totalExpenseMinor'] as num?)?.toInt() ?? 0;
    String attText(String role, String label) {
      final entry = att[role];
      if (entry is! Map) return '$label: —';
      final st = '${entry['status'] ?? ''}';
      return switch (st) {
        'present' => '$label: ✓',
        'substitute' => '$label: Sub',
        'absent' => '$label: Absent',
        _ => '$label: —',
      };
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: const Color(0xFFF0F6FF),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFD0E3FA)),
        ),
        child: Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.how_to_reg_outlined,
                    size: 15, color: AnrColors.ocean),
                const SizedBox(width: 4),
                Text(
                  '${attText('driver', 'Driver')} · '
                  '${attText('conductor', 'Conductor')}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AnrColors.navy,
                  ),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.receipt_long_outlined,
                    size: 15, color: AnrColors.ocean),
                const SizedBox(width: 4),
                Text(
                  'Crew ${formatMoney(crewSpend)} · '
                  'Total exp ${formatMoney(totalExp)}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AnrColors.ocean,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final manager = StaffAccess.of(context).can(StaffAccess.manageFleet);
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: pageBar('Trips', actions: [
        IconButton(
          onPressed: loading ? null : load,
          tooltip: 'Refresh',
          icon: const Icon(Icons.refresh),
        ),
        if (manager)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: OutlinedButton.icon(
              onPressed: loading || error != null ? null : addTrip,
              icon: const Icon(Icons.add),
              label: Text(
                MediaQuery.sizeOf(context).width < 430
                    ? 'New draft'
                    : 'Create trip draft',
              ),
            ),
          ),
      ]),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text('Upcoming trips first, soonest at the top. All times '
                'are Sri Lankan time.', style: TextStyle(
                    color: AnrColors.muted)),
          ),
          Expanded(child: content()),
        ],
      ),
    );
  }
}

class AddTripScreen extends StatefulWidget {
  const AddTripScreen({
    super.key,
    required this.buses,
    required this.routes,
  });

  final Map<String, Map<String, dynamic>> buses;
  final Map<String, Map<String, dynamic>> routes;

  @override
  State<AddTripScreen> createState() => _AddTripScreenState();
}

class _AddTripScreenState extends State<AddTripScreen> {
  final formKey = GlobalKey<FormState>();
  final fareController = TextEditingController();
  final driverNameController = TextEditingController();
  final driverPhoneController = TextEditingController();
  final conductorNameController = TextEditingController();
  final conductorPhoneController = TextEditingController();

  // Keep the same document ID across retries.
  final draftRef =
      FirebaseFirestore.instance.collection('trip_drafts').doc();

  String? selectedBus;
  String? selectedRoute;
  DateTime? departureUtc;
  DateTime? arrivalUtc;
  List<CrewProfileOption> savedProfiles = const [];

  bool saving = false;
  String? error;
  Map<String, dynamic>? pendingPayload;

  bool get locked => saving || pendingPayload != null;

  @override
  void initState() {
    super.initState();
    loadActiveCrewProfiles().then((list) {
      if (mounted) setState(() => savedProfiles = list);
    });
  }

  void _applyBusDefaultCrew(String? busId) {
    final b = busId == null ? null : widget.buses[busId];
    final crew = BusCrewAssignment.fromMap(b);
    driverNameController.text = crew.driver.name;
    driverPhoneController.text = crew.driver.displayPhone;
    conductorNameController.text = crew.conductor.name;
    conductorPhoneController.text = crew.conductor.displayPhone;
  }

  @override
  void dispose() {
    fareController.dispose();
    driverNameController.dispose();
    driverPhoneController.dispose();
    conductorNameController.dispose();
    conductorPhoneController.dispose();
    super.dispose();
  }

  int? parseFare() {
    final text = fareController.text.trim();
    if (!RegExp(r'^\d{1,7}(\.\d{1,2})?$').hasMatch(text)) {
      return null;
    }

    final parts = text.split('.');
    final rupees = int.parse(parts[0]);
    final cents = parts.length == 2
        ? int.parse(parts[1].padRight(2, '0'))
        : 0;

    final minor = rupees * 100 + cents;
    if (minor <= 0 || minor > 100000000) return null;

    return minor;
  }

  Future<void> chooseTime(bool departure) async {
    if (locked) return;

    final now = DateTime.now().toUtc().add(sriLankaOffset);
    final previous = departure
        ? departureUtc
        : arrivalUtc ?? departureUtc;

    final shown = previous?.add(sriLankaOffset) ?? now;

    final date = await showDatePicker(
      context: context,
      initialDate: DateTime(shown.year, shown.month, shown.day),
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 3, 12, 31),
      helpText: departure
          ? 'Departure date — Sri Lanka'
          : 'Arrival date — Sri Lanka',
    );

    if (!mounted || date == null) return;

    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: shown.hour, minute: shown.minute),
      helpText: 'Sri Lankan time',
    );

    if (!mounted || time == null) return;

    final utc = fromSriLanka(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );

    setState(() {
      if (departure) {
        departureUtc = utc;
      } else {
        arrivalUtc = utc;
      }
    });
  }

  Future<void> save() async {
    if (saving) return;

    if (pendingPayload == null) {
      if (!formKey.currentState!.validate()) return;

      if (departureUtc == null || arrivalUtc == null) {
        setState(() => error = 'Choose departure and arrival date/time.');
        return;
      }

      if (!arrivalUtc!.isAfter(departureUtc!)) {
        setState(() {
          error = 'Arrival must be after departure. '
              'For an overnight trip, select the next day.';
        });
        return;
      }

      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        setState(() => error = 'Please sign in again.');
        return;
      }

      String normalizedOrEmpty(TextEditingController c) {
        final t = c.text.trim();
        if (t.isEmpty) return '';
        return normalizeSriLankanPhone(t) ?? t;
      }

      pendingPayload = {
        'routeId': selectedRoute,
        'busId': selectedBus,
        'departureAt': Timestamp.fromDate(departureUtc!),
        'arrivalAt': Timestamp.fromDate(arrivalUtc!),
        'fareMinor': parseFare()!,
        'status': 'draft',
        'driverName': driverNameController.text.trim(),
        'driverPhone': normalizedOrEmpty(driverPhoneController),
        'conductorName': conductorNameController.text.trim(),
        'conductorPhone': normalizedOrEmpty(conductorPhoneController),
        'createdBy': user.uid,
      };
    }

    setState(() {
      saving = true;
      error = null;
    });

    try {
      final payload = pendingPayload!;

      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final existing = await transaction.get(draftRef);

        if (existing.exists) {
          final saved = existing.data()!;

          for (final key in payload.keys) {
            if (saved[key] != payload[key]) {
              throw StateError(
                'This draft differs from the saved record. '
                'Return to the list and refresh.',
              );
            }
          }

          return;
        }

        transaction.set(draftRef, {
          ...payload,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });

      if (!mounted) return;

      setState(() => saving = false);

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Trip draft saved.')),
      );

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    } catch (exception) {
      if (!mounted) return;

      setState(() {
        saving = false;
        error = exception is StateError
            ? exception.message
            : 'Save could not be confirmed'
                '${exception is FirebaseException ? " (${exception.code})" : ""}. '
                'Retry saving, or return to the list and refresh. '
                'The form is locked until this attempt is resolved.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.buses.isEmpty || widget.routes.isEmpty) {
      return CorbelBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const BarTitle('Create trip draft'),
          ),
          body: const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CorbelGlassPane(
                radius: 20,
                padding: EdgeInsets.all(20),
                child: Text(
                  'Add at least one bus and one active route first.',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return CorbelBackdrop(
      child: PopScope(
        canPop: !saving,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const BarTitle('Create trip draft'),
          ),
          bottomNavigationBar: Container(
            decoration: const BoxDecoration(
              color: Color(0xFAF7FAFF),
              border: Border(top: BorderSide(color: Color(0x220F3466))),
            ),
            child: SafeArea(
              top: false,
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: saving ? null : save,
                        style: FilledButton.styleFrom(
                          backgroundColor: AnrColors.blue,
                          foregroundColor: Colors.white,
                          minimumSize: const Size.fromHeight(48),
                        ),
                        icon: const Icon(Icons.save_outlined),
                        label: Text(
                          saving
                              ? 'Saving…'
                              : pendingPayload != null
                                  ? 'Retry save'
                                  : 'Save trip draft',
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Form(
                key: formKey,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                  children: [
                    CorbelGlassPane(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Route, coach & schedule',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AnrColors.navy,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'All times are Sri Lankan time. Review the seat layout on the next screen to open bookings.',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AnrColors.muted,
                            ),
                          ),
                          const SizedBox(height: 16),
                          DropdownButtonFormField<String>(
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Route',
                              prefixIcon: Icon(Icons.route_outlined),
                              filled: true,
                              fillColor: Colors.white,
                            ),
                            items: [
                              for (final entry in widget.routes.entries)
                                DropdownMenuItem(
                                  value: entry.key,
                                  child: Text(
                                    entry.value['name'] as String,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: locked
                                ? null
                                : (value) =>
                                    setState(() => selectedRoute = value),
                            validator: (value) =>
                                value == null ? 'Choose a route' : null,
                          ),
                          const SizedBox(height: 14),
                          DropdownButtonFormField<String>(
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Proposed bus',
                              prefixIcon: Icon(Icons.directions_bus_outlined),
                              filled: true,
                              fillColor: Colors.white,
                            ),
                            items: [
                              for (final entry in widget.buses.entries)
                                DropdownMenuItem(
                                  value: entry.key,
                                  child: Text(
                                    '${entry.value['registration']} · '
                                    '${entry.value['isAc'] == true ? "AC" : "Non-AC"}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: locked
                                ? null
                                : (value) => setState(() {
                                      selectedBus = value;
                                      _applyBusDefaultCrew(value);
                                    }),
                            validator: (value) =>
                                value == null ? 'Choose a bus' : null,
                          ),
                          const SizedBox(height: 14),
                          LayoutBuilder(builder: (context, tBox) {
                            final stackTimes = tBox.maxWidth < 420;
                            Widget timeCard({
                              required String label,
                              required String value,
                              required IconData icon,
                              required bool set,
                              required VoidCallback? onTap,
                            }) {
                              return Material(
                                color: set ? AnrColors.tileIce : Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  side: BorderSide(
                                    color: set
                                        ? const Color(0x551565C0)
                                        : AnrColors.line,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: onTap,
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Row(
                                      children: [
                                        Icon(icon,
                                            size: 20, color: AnrColors.ocean),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                label,
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: AnrColors.muted,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                value,
                                                style: TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: set
                                                      ? FontWeight.w800
                                                      : FontWeight.w600,
                                                  color: set
                                                      ? AnrColors.navy
                                                      : AnrColors.faint,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }

                            final depCard = timeCard(
                              label: 'Departure',
                              value: departureUtc == null
                                  ? 'Tap to pick date & time'
                                  : formatSriLankaTime(
                                      Timestamp.fromDate(departureUtc!)),
                              icon: Icons.departure_board_rounded,
                              set: departureUtc != null,
                              onTap: locked ? null : () => chooseTime(true),
                            );
                            final arrCard = timeCard(
                              label: 'Expected arrival',
                              value: arrivalUtc == null
                                  ? 'Tap to pick arrival'
                                  : formatSriLankaTime(
                                      Timestamp.fromDate(arrivalUtc!)),
                              icon: Icons.flag_outlined,
                              set: arrivalUtc != null,
                              onTap: locked ? null : () => chooseTime(false),
                            );
                            if (stackTimes) {
                              return Column(
                                children: [
                                  depCard,
                                  const SizedBox(height: 10),
                                  arrCard,
                                ],
                              );
                            }
                            return Row(
                              children: [
                                Expanded(child: depCard),
                                const SizedBox(width: 10),
                                Expanded(child: arrCard),
                              ],
                            );
                          }),
                          const SizedBox(height: 14),
                          TextFormField(
                            controller: fareController,
                            enabled: !locked,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Fixed fare per seat',
                              prefixText: 'Rs. ',
                              prefixIcon: Icon(Icons.payments_outlined),
                              helperText:
                                  'Example: 1500 or 1500.50; no commas',
                              filled: true,
                              fillColor: Colors.white,
                            ),
                            validator: (_) => parseFare() == null
                                ? 'Enter a fare above 0, up to Rs. 1,000,000'
                                : null,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    CrewFormSection(
                      title: 'Driver profile',
                      subtitle:
                          'Auto-filled from the bus. Pick any saved driver for this trip.',
                      icon: Icons.drive_eta_rounded,
                      tint: AnrColors.tileIce,
                      nameLabel: 'Driver name',
                      nameHint: 'e.g. M. Kamal',
                      phoneLabel: 'Driver phone number',
                      phoneHint: 'e.g. 0771234567',
                      nameController: driverNameController,
                      phoneController: driverPhoneController,
                      savedProfiles: savedProfiles
                          .where((p) => p.role == 'driver')
                          .toList(),
                      onChanged: () => setState(() {}),
                    ),
                    const SizedBox(height: 12),
                    CrewFormSection(
                      title: 'Conductor profile',
                      subtitle:
                          'Auto-filled from the bus. Shown as Conductor No on passenger SMS.',
                      icon: Icons.support_agent_rounded,
                      tint: AnrColors.tileSky,
                      nameLabel: 'Conductor name',
                      nameHint: 'e.g. A. Jiffry',
                      phoneLabel: 'Conductor number',
                      phoneHint: 'e.g. 0778775252',
                      nameController: conductorNameController,
                      phoneController: conductorPhoneController,
                      savedProfiles: savedProfiles
                          .where((p) => p.role == 'conductor')
                          .toList(),
                      onChanged: () => setState(() {}),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 14),
                      CorbelGlassPane(
                        color: AnrColors.downSoft,
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          error!,
                          style: const TextStyle(
                            color: AnrColors.down,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}