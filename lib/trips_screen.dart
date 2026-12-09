import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'common/format.dart';
import 'common/seat_availability.dart';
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

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      itemCount: trips.length,
      itemBuilder: (context, index) {
        final trip = trips[index].data();
        final bus = buses[trip['busId']];
        final route = routes[trip['routeId']];
        final stops = route == null
            ? <String>[]
            : List<String>.from(route['stops'] as List);

        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Chip(label: Text(trip['status'] == 'open'
                    ? 'Open · local test' : 'Draft · bookings closed')),
                Text(
                  route?['name'] as String? ?? 'Route unavailable',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (stops.isNotEmpty)
                  Text('${stops.first} → ${stops.last}'),
                const SizedBox(height: 12),
                Text(
                  'Bus: ${bus?['registration'] ?? "Unavailable"}'
                  ' · ${bus?['isAc'] == true ? "AC" : "Non-AC"}',
                ),
                Text(
                  'Departure: '
                  '${formatSriLankaTime(trip['departureAt'] as Timestamp)}',
                ),
                Text(
                  'Arrival: '
                  '${formatSriLankaTime(trip['arrivalAt'] as Timestamp)}',
                ),
                Text(
                  'Per seat: ${formatMoney(trip['fareMinor'] as int)}',
                ),
                if (trip['status'] == 'open')
                  SeatAvailability(
                      key: ValueKey('${trips[index].id}-$loadCount'),
                      tripId: trips[index].id),
                const SizedBox(height: 8),
                const Text('All times are Sri Lankan time.'),
                const SizedBox(height: 12),
                if (trip['status'] == 'open' ||
                    StaffAccess.of(context).can(StaffAccess.manageFleet))
                  FilledButton.icon(
                    onPressed: () async {
                      await Navigator.of(context).push<void>(MaterialPageRoute(
                        builder: (_) =>
                            TripReviewScreen(tripId: trips[index].id),
                      ));
                      if (mounted) await load();
                    },
                    icon: const Icon(Icons.fact_check_outlined),
                    label: Text(trip['status'] == 'open'
                        ? 'View opened trip' : 'Review and open bookings'),
                  )
                else
                  const Text('Not open for bookings yet. Someone who manages '
                      'buses, routes and trips must open it.'),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Trips'),
        actions: [
          IconButton(
            onPressed: loading ? null : load,
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: const Text(
              'Review each trip before opening it for bookings (local test '
              'only). Open a trip to book seats, record payments, cancel '
              'and refund. Text messages are queued automatically; each '
              'booking shows their status. Upcoming trips first, '
              'soonest at the top (latest 50 trips).',
            ),
          ),
          Expanded(child: content()),
        ],
      ),
      floatingActionButton:
          !StaffAccess.of(context).can(StaffAccess.manageFleet)
              ? null
              : FloatingActionButton.extended(
                  onPressed: loading || error != null ? null : addTrip,
                  icon: const Icon(Icons.add),
                  label: const Text('Create trip draft'),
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

  // Keep the same document ID across retries.
  final draftRef =
      FirebaseFirestore.instance.collection('trip_drafts').doc();

  String? selectedBus;
  String? selectedRoute;
  DateTime? departureUtc;
  DateTime? arrivalUtc;

  bool saving = false;
  String? error;
  Map<String, dynamic>? pendingPayload;

  bool get locked => saving || pendingPayload != null;

  @override
  void dispose() {
    fareController.dispose();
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

      pendingPayload = {
        'routeId': selectedRoute,
        'busId': selectedBus,
        'departureAt': Timestamp.fromDate(departureUtc!),
        'arrivalAt': Timestamp.fromDate(arrivalUtc!),
        'fareMinor': parseFare()!,
        'status': 'draft',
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
      return Scaffold(
        appBar: AppBar(title: const Text('Create trip draft')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Add at least one bus and one active route first.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Create trip draft')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Form(
              key: formKey,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  const Text(
                    'All dates and times below are Sri Lankan time. '
                    'This saves a planning draft, not a confirmed '
                    'bus assignment.',
                  ),
                  const SizedBox(height: 24),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Route',
                      border: OutlineInputBorder(),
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
                        : (value) => setState(() => selectedRoute = value),
                    validator: (value) =>
                        value == null ? 'Choose a route' : null,
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Proposed bus',
                      border: OutlineInputBorder(),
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
                        : (value) => setState(() => selectedBus = value),
                    validator: (value) =>
                        value == null ? 'Choose a bus' : null,
                  ),
                  const SizedBox(height: 16),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.departure_board),
                    title: const Text('Departure date and time'),
                    subtitle: Text(
                      departureUtc == null
                          ? 'Tap to choose'
                          : formatSriLankaTime(
                              Timestamp.fromDate(departureUtc!),
                            ),
                    ),
                    onTap: locked ? null : () => chooseTime(true),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.flag_outlined),
                    title: const Text('Expected arrival date and time'),
                    subtitle: Text(
                      arrivalUtc == null
                          ? 'Choose the next date for overnight arrivals'
                          : formatSriLankaTime(
                              Timestamp.fromDate(arrivalUtc!),
                            ),
                    ),
                    onTap: locked ? null : () => chooseTime(false),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: fareController,
                    enabled: !locked,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Fixed fare per seat',
                      prefixText: 'Rs. ',
                      helperText: 'Example: 1500 or 1500.50; no commas',
                      border: OutlineInputBorder(),
                    ),
                    validator: (_) => parseFare() == null
                        ? 'Enter a fare above 0, up to Rs. 1,000,000'
                        : null,
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: saving ? null : save,
                    icon: const Icon(Icons.save_outlined),
                    label: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Text(
                        saving
                            ? 'Saving…'
                            : pendingPayload != null
                                ? 'Retry save'
                                : 'Save trip draft',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}