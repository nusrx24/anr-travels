import 'package:flutter/material.dart';
import 'booking_screen.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'common/anr_theme.dart';
import 'common/app_environment.dart';
import 'common/format.dart';
import 'fleet/bus_crew_widgets.dart';
import 'fleet/trip_finance_screen.dart';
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
  BusCrewAssignment? crewOverride;

  BusCrewAssignment get effectiveCrew {
    if (crewOverride != null) return crewOverride!;
    if (!opened) {
      final fromDraft = BusCrewAssignment.fromMap(trip);
      if (!fromDraft.isEmpty) return fromDraft;
    }
    return BusCrewAssignment.fromMap(bus);
  }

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
        crewOverride = null;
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
        if (!effectiveCrew.isEmpty) 'crew': effectiveCrew.toPayload(),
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

  Future<void> _editCrew() async {
    final res = await showEditTripCrewDialog(
      context,
      tripId: widget.tripId,
      initial: effectiveCrew,
      saveRemote: opened,
    );
    if (!mounted || res == null) return;
    if (opened) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Trip crew updated.')),
      );
      await load();
    } else {
      setState(() => crewOverride = res);
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = StaffAccess.of(context);
    final isPast = trip != null &&
        (trip!['departureAt'] as Timestamp).toDate().isBefore(DateTime.now());
    final canOpenNow = !opened &&
        trip != null &&
        !saving &&
        operationsEnabled &&
        layoutConfirmed &&
        availabilityConfirmed &&
        !isPast &&
        access.can(StaffAccess.manageFleet);

    return CorbelBackdrop(
      child: PopScope(
        canPop: !saving,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: BarTitle(opened
                ? (isProductionBuild ? 'Opened trip' : 'Opened test trip')
                : 'Review & open trip'),
            actions: [
              IconButton(
                onPressed: loading || saving ? null : load,
                tooltip: 'Reload',
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          bottomNavigationBar: trip == null || loading
              ? null
              : Container(
                  decoration: const BoxDecoration(
                    color: Color(0xFAF7FAFF),
                    border: Border(
                      top: BorderSide(color: Color(0x220F3466)),
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Center(
                      heightFactor: 1,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                          child: opened
                              ? Row(
                                  children: [
                                    Expanded(
                                      child: FilledButton.icon(
                                        onPressed: operationsEnabled &&
                                                access.can(
                                                    StaffAccess.viewBookings)
                                            ? () => Navigator.of(context).push(
                                                  MaterialPageRoute(
                                                    builder: (_) =>
                                                        BookingScreen(
                                                            tripId:
                                                                widget.tripId),
                                                  ),
                                                )
                                            : null,
                                        style: FilledButton.styleFrom(
                                          backgroundColor: AnrColors.blue,
                                          foregroundColor: Colors.white,
                                          minimumSize:
                                              const Size.fromHeight(46),
                                        ),
                                        icon: const Icon(Icons.event_seat),
                                        label: const Text('Passenger bookings'),
                                      ),
                                    ),
                                    if (access.can(StaffAccess.viewReports) ||
                                        access.can(StaffAccess.manageFleet)) ...[
                                      const SizedBox(width: 10),
                                      FilledButton.tonalIcon(
                                        onPressed: () =>
                                            Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) => TripFinanceScreen(
                                                tripId: widget.tripId),
                                          ),
                                        ),
                                        style: FilledButton.styleFrom(
                                          minimumSize: const Size(0, 46),
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 14),
                                        ),
                                        icon: const Icon(
                                            Icons.trending_up_rounded,
                                            size: 18),
                                        label: const Text('Crew & profit'),
                                      ),
                                    ],
                                  ],
                                )
                              : SizedBox(
                                  width: double.infinity,
                                  child: FilledButton.icon(
                                    onPressed: canOpenNow ? openTrip : null,
                                    style: FilledButton.styleFrom(
                                      backgroundColor: AnrColors.blue,
                                      foregroundColor: Colors.white,
                                      minimumSize: const Size.fromHeight(48),
                                    ),
                                    icon: const Icon(Icons.lock_open_rounded),
                                    label: Text(saving
                                        ? 'Checking and opening…'
                                        : isProductionBuild
                                            ? 'Open bookings'
                                            : 'Open bookings — local test'),
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
          body: loading
              ? const Center(child: CircularProgressIndicator())
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
                      children: [
                        if (trip != null) ...[
                          // Royal Blue trip summary hero card
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              gradient: const LinearGradient(
                                colors: [
                                  AnrColors.navy,
                                  AnrColors.ocean,
                                  Color(0xFF1A5CB8),
                                ],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              border:
                                  Border.all(color: const Color(0x4438BDF8)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      route!['name'] as String,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 22,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.3,
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 11, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: opened
                                            ? const Color(0x3310B981)
                                            : const Color(0x28FFFFFF),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(
                                          color: opened
                                              ? const Color(0x7734D399)
                                              : const Color(0x44FFFFFF),
                                        ),
                                      ),
                                      child: Text(
                                        opened
                                            ? 'Open for bookings'
                                            : 'Draft · Ready to review',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${bus!['name']} · ${bus!['registration']} · '
                                  '${formatMoney(trip!['fareMinor'] as int)} / seat',
                                  style: const TextStyle(
                                    color: AnrColors.tileSky,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  (route!['stops'] as List).join(' → '),
                                  style: const TextStyle(
                                    color: Color(0xD8FFFFFF),
                                    fontSize: 12.5,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: const Color(0x1EFFFFFF),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                        color: const Color(0x30FFFFFF)),
                                  ),
                                  child: Wrap(
                                    spacing: 16,
                                    runSpacing: 8,
                                    children: [
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Text(
                                            'DEPARTURE (SRI LANKA)',
                                            style: TextStyle(
                                              color: AnrColors.tileSky,
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: 0.9,
                                            ),
                                          ),
                                          Text(
                                            time(trip!['departureAt']
                                                as Timestamp),
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w800,
                                              fontSize: 13.5,
                                            ),
                                          ),
                                        ],
                                      ),
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Text(
                                            'EXPECTED ARRIVAL',
                                            style: TextStyle(
                                              color: AnrColors.tileSky,
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: 0.9,
                                            ),
                                          ),
                                          Text(
                                            time(
                                                trip!['arrivalAt'] as Timestamp),
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w800,
                                              fontSize: 13.5,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                                CrewAssignmentRow(
                                  crew: effectiveCrew,
                                  dark: true,
                                  onEdit: access.can(StaffAccess.manageFleet) &&
                                          (!opened ||
                                              (operationsEnabled &&
                                                  trip?['status'] !=
                                                      'cancelled'))
                                      ? _editCrew
                                      : null,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          if (!opened) ...[
                            if (isPast) ...[
                              CorbelGlassPane(
                                color: AnrColors.downSoft,
                                padding: const EdgeInsets.all(14),
                                child: const Text(
                                  'This trip draft\'s departure time has already '
                                  'passed. Create a new trip draft with a future '
                                  'departure date and time before opening bookings.',
                                  style: TextStyle(
                                    color: AnrColors.down,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                            ],
                            CorbelGlassPane(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Pre-departure checks',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: AnrColors.navy,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    isProductionBuild
                                        ? 'The server checks for overlapping opened trips '
                                            'and requires at least 30 minutes between them.'
                                        : 'Local test only. The server checks for '
                                            'overlapping trips with a 30-minute buffer.',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: AnrColors.muted,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  CheckboxListTile(
                                    contentPadding: EdgeInsets.zero,
                                    value: layoutConfirmed,
                                    onChanged: saving
                                        ? null
                                        : (v) => setState(
                                            () => layoutConfirmed = v ?? false),
                                    title: Text(
                                      isProductionBuild
                                          ? 'I reviewed the seat layout, numbers, aisles and doors.'
                                          : 'I reviewed the layout, seat numbers, aisles and doors for this test trip.',
                                      style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  CheckboxListTile(
                                    contentPadding: EdgeInsets.zero,
                                    value: availabilityConfirmed,
                                    onChanged: saving
                                        ? null
                                        : (v) => setState(() =>
                                            availabilityConfirmed = v ?? false),
                                    title: const Text(
                                      'I checked that the bus and crew are ready to reach departure on time.',
                                      style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  if (!operationsEnabled)
                                    const Text(
                                        'This feature is not available in this version.'),
                                  if (!access.can(StaffAccess.manageFleet))
                                    Text(access.deny(StaffAccess.manageFleet)!),
                                ],
                              ),
                            ),
                            const SizedBox(height: 14),
                          ] else if (!access.can(StaffAccess.viewBookings)) ...[
                            CorbelGlassPane(
                              padding: const EdgeInsets.all(14),
                              child: Text(
                                  access.deny(StaffAccess.viewBookings)!),
                            ),
                            const SizedBox(height: 14),
                          ],
                          // Seat layout snapshot preview
                          CorbelGlassPane(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    const Expanded(
                                      child: Text(
                                        'Seat layout snapshot',
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w800,
                                          color: AnrColors.navy,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: AnrColors.tileIce,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        '${layout!['seatCount']} seats · rev ${layout!['revision']}',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: AnrColors.ocean,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                const Center(
                                  child: Text(
                                    'FRONT OF BUS ↑',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1.0,
                                      color: AnrColors.muted,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                for (int row = 0;
                                    row < cells.length ~/ 6;
                                    row++)
                                  Row(children: [
                                    for (int col = 0; col < 6; col++)
                                      Expanded(
                                        child: Padding(
                                          padding: const EdgeInsets.all(2.5),
                                          child: SizedBox(
                                            height: 40,
                                            child: cells[row * 6 + col] == 0
                                                ? const Center(
                                                    child: Text(
                                                      '·',
                                                      style: TextStyle(
                                                          color:
                                                              AnrColors.faint),
                                                    ),
                                                  )
                                                : DecoratedBox(
                                                    decoration: BoxDecoration(
                                                      color: Colors.white,
                                                      border: Border.all(
                                                        color: const Color(
                                                            0x441565C0),
                                                      ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              9),
                                                    ),
                                                    child: Center(
                                                      child: Text(
                                                        cells[row * 6 + col]
                                                            .toString()
                                                            .padLeft(2, '0'),
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          fontSize: 12.5,
                                                          color: AnrColors.navy,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                          ),
                                        ),
                                      ),
                                  ]),
                                const SizedBox(height: 8),
                                const Center(
                                  child: Text(
                                    'BACK OF BUS',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1.0,
                                      color: AnrColors.muted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (error != null) ...[
                          const SizedBox(height: 14),
                          CorbelGlassPane(
                            color: AnrColors.downSoft,
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  error!,
                                  style: const TextStyle(
                                    color: AnrColors.down,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                TextButton(
                                  onPressed: saving ? null : load,
                                  child: const Text('Reload review'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
