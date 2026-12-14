import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'common/anr_theme.dart';
import 'common/format.dart';
import 'fleet/bus_crew_widgets.dart';
import 'fleet/maintenance_screen.dart';
import 'seat_layout_screen.dart';
import 'staff/staff_access.dart';

export 'fleet/bus_crew_widgets.dart' show BusCrewMember, BusCrewAssignment;

class BusProfile {
  const BusProfile({
    required this.registration,
    required this.name,
    required this.isAc,
    required this.seatCount,
    this.driver = const BusCrewMember(),
    this.conductor = const BusCrewMember(),
  });

  final String registration;
  final String name;
  final bool isAc;
  final int seatCount;
  final BusCrewMember driver;
  final BusCrewMember conductor;
}

class _DraftSummary {
  const _DraftSummary({required this.revision, required this.cells});
  final int revision;
  final List<int> cells;
}

enum _FleetFilter { all, ac, nonAc }

/// 2026 Corbel Royal Blue Fleet & Seat Layouts workspace.
///
/// Desktop (>= 960px) uses a split Fleet Studio with an instant coach deck
/// preview; mobile presents rich fleet cards and a frosted bottom drawer.
class BusesScreen extends StatefulWidget {
  const BusesScreen({
    super.key,
    required this.buses,
  });

  final List<BusProfile> buses;

  @override
  State<BusesScreen> createState() => _BusesScreenState();
}

class _BusesScreenState extends State<BusesScreen> {
  bool loading = true;
  bool saving = false;
  String? loadError;

  final Map<String, _DraftSummary> draftsByBusId = {};
  final searchController = TextEditingController();
  String query = '';
  _FleetFilter filter = _FleetFilter.all;
  String? selectedBusId;

  static String busDocId(String registration) =>
      registration.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  @override
  void initState() {
    super.initState();
    loadBuses();
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  void showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> loadBuses() async {
    setState(() {
      loading = true;
      loadError = null;
    });

    try {
      final db = FirebaseFirestore.instance;
      const server = GetOptions(source: Source.server);
      final result =
          await db.collection('buses').orderBy('registration').get(server);

      final loaded = result.docs.map((document) {
        final data = document.data();
        return BusProfile(
          registration: data['registration'] as String,
          name: data['name'] as String,
          isAc: data['isAc'] as bool,
          seatCount: data['seatCount'] as int,
          driver: BusCrewMember(
            name: (data['driverName'] as String? ?? '').trim(),
            phone: (data['driverPhone'] as String? ?? '').trim(),
          ),
          conductor: BusCrewMember(
            name: (data['conductorName'] as String? ?? '').trim(),
            phone: (data['conductorPhone'] as String? ?? '').trim(),
          ),
        );
      }).toList();

      // Best-effort read of saved layout drafts so staff immediately see which
      // coaches already have saved seat plans vs still need a draft.
      final Map<String, _DraftSummary> nextDrafts = {};
      try {
        final draftSnap = await db.collection('bus_layout_drafts').get(server);
        for (final doc in draftSnap.docs) {
          final d = doc.data();
          final rev = d['revision'];
          final rawCells = d['cells'];
          if (rev is int && rawCells is List && rawCells.length % 6 == 0) {
            final parsed = [for (final v in rawCells) if (v is int) v else 0];
            if (parsed.length == rawCells.length) {
              nextDrafts[doc.id] = _DraftSummary(revision: rev, cells: parsed);
            }
          }
        }
      } catch (_) {
        // Safe fallback: cards still render cleanly without draft previews.
      }

      if (!mounted) return;
      setState(() {
        widget.buses
          ..clear()
          ..addAll(loaded);
        draftsByBusId
          ..clear()
          ..addAll(nextDrafts);
        if (loaded.isEmpty) {
          selectedBusId = null;
        } else if (selectedBusId == null ||
            !loaded.any((b) => busDocId(b.registration) == selectedBusId)) {
          selectedBusId = busDocId(loaded.first.registration);
        }
      });
    } on FirebaseException catch (error) {
      if (!mounted) return;
      setState(() {
        loadError = 'Could not load buses (${error.code}). '
            'Check your connection and owner permissions.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        loadError = 'Could not read bus records. '
            'Check the saved fields and try again.';
      });
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Map<String, dynamic> _crewFields(BusProfile bus) => {
        'driverName': bus.driver.name.trim(),
        'driverPhone': crewPhoneToSave(bus.driver.phone),
        'conductorName': bus.conductor.name.trim(),
        'conductorPhone': crewPhoneToSave(bus.conductor.phone),
      };

  Future<void> addBus() => _openBusForm();

  Future<void> editBus(BusProfile bus) => _openBusForm(existing: bus);

  Future<void> _copyCrewPhone(String role, String phone) async {
    final display = formatLocalSriLankanPhone(phone);
    if (display.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: display));
    showMessage('$role phone copied: $display');
  }

  Future<void> _openBusForm({BusProfile? existing}) async {
    if (loading || saving || loadError != null) return;

    setState(() => saving = true);

    try {
      final bus = await Navigator.of(context).push<BusProfile>(
        MaterialPageRoute(
          builder: (_) => AddBusScreen(
            existingRegistrations:
                widget.buses.map((bus) => bus.registration).toList(),
            initialBus: existing,
          ),
        ),
      );

      if (!mounted || bus == null) return;

      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        throw StateError('Please sign in again.');
      }

      final busId = busDocId(bus.registration);
      final reference =
          FirebaseFirestore.instance.collection('buses').doc(busId);

      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final snap = await transaction.get(reference);

        if (existing == null) {
          if (snap.exists) {
            throw StateError(
              'This registration already exists. Refresh the list.',
            );
          }
          transaction.set(reference, {
            'registration': bus.registration.trim().toUpperCase(),
            'name': bus.name.trim(),
            'isAc': bus.isAc,
            'seatCount': bus.seatCount,
            ..._crewFields(bus),
            'createdBy': user.uid,
            'createdAt': FieldValue.serverTimestamp(),
          });
        } else {
          if (!snap.exists) {
            throw StateError(
              'This coach record no longer exists. Refresh the list.',
            );
          }
          transaction.update(reference, {
            'name': bus.name.trim(),
            'isAc': bus.isAc,
            ..._crewFields(bus),
            'updatedBy': user.uid,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
      });

      if (!mounted) return;
      selectedBusId = busId;
      showMessage(existing == null
          ? 'Bus and crew profiles saved to the fleet.'
          : 'Coach and crew profiles updated.');
      await loadBuses();
    } on StateError catch (error) {
      showMessage(error.message);
    } on FirebaseException catch (error) {
      showMessage(
        'Could not confirm saving (${error.code}). '
        'Refresh the list before trying again.',
      );
    } catch (_) {
      showMessage(
        'Could not confirm saving. Refresh the list before trying again.',
      );
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _openLayoutEditor(BusProfile bus) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SeatLayoutScreen(
          busName: bus.name,
          registration: bus.registration,
          currentSeatCount: bus.seatCount,
        ),
      ),
    );
    if (mounted) await loadBuses();
  }

  Future<void> _openMaintenance(BusProfile bus) async {
    final busId = busDocId(bus.registration);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => MaintenanceScreen(
          busId: busId,
          registration: bus.registration,
        ),
      ),
    );
  }

  void openMobileInspector(BusProfile bus, bool canManage) {
    final busId = busDocId(bus.registration);
    final draft = draftsByBusId[busId];
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => DraggableScrollableSheet(
        initialChildSize: 0.78,
        minChildSize: 0.5,
        maxChildSize: 0.94,
        expand: false,
        builder: (_, controller) => Container(
          decoration: const BoxDecoration(
            color: AnrColors.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 4),
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0x400A2240),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  controller: controller,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                  children: [
                    _BusInspectorPane(
                      bus: bus,
                      draft: draft,
                      canManage: canManage,
                      onEditBus: () {
                        Navigator.of(sheetCtx).pop();
                        editBus(bus);
                      },
                      onEditLayout: () {
                        Navigator.of(sheetCtx).pop();
                        _openLayoutEditor(bus);
                      },
                      onMaintenance: () {
                        Navigator.of(sheetCtx).pop();
                        _openMaintenance(bus);
                      },
                      onCopyPhone: _copyCrewPhone,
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

  List<BusProfile> get _filteredBuses {
    final q = query.trim().toLowerCase();
    return widget.buses.where((bus) {
      if (filter == _FleetFilter.ac && !bus.isAc) return false;
      if (filter == _FleetFilter.nonAc && bus.isAc) return false;
      if (q.isEmpty) return true;
      return bus.name.toLowerCase().contains(q) ||
          bus.registration.toLowerCase().contains(q) ||
          bus.driver.matchesQuery(q) ||
          bus.conductor.matchesQuery(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final canManage =
        (context.dependOnInheritedWidgetOfExactType<StaffAccessScope>()?.access ??
                StaffAccess.read(context))
            .can(StaffAccess.manageFleet);

    final wideScreen = MediaQuery.sizeOf(context).width >= 960;
    final filtered = _filteredBuses;

    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const BarTitle('Buses & Seats'),
          actions: [
            if (wideScreen && canManage)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AnrColors.blue,
                    foregroundColor: Colors.white,
                  ),
                  onPressed:
                      loading || saving || loadError != null ? null : addBus,
                  icon: saving
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.add_rounded, size: 18),
                  label: Text(saving ? 'Adding…' : 'Add bus'),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: IconButton(
                style: IconButton.styleFrom(
                  backgroundColor: AnrColors.glassStrong,
                  side: const BorderSide(color: AnrColors.glassRim),
                ),
                onPressed: loading || saving ? null : loadBuses,
                tooltip: 'Refresh buses',
                icon: const Icon(Icons.refresh_rounded),
              ),
            ),
          ],
        ),
        floatingActionButton: (!wideScreen && canManage && !loading && loadError == null)
            ? FloatingActionButton.extended(
                backgroundColor: AnrColors.ocean,
                foregroundColor: Colors.white,
                onPressed: saving ? null : addBus,
                icon: const Icon(Icons.add_rounded),
                label: Text(saving ? 'Please wait…' : 'Add bus'),
              )
            : null,
        body: _buildBody(filtered, canManage),
      ),
    );
  }

  Widget _buildBody(List<BusProfile> filtered, bool canManage) {
    if (loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: AnrColors.blue),
            SizedBox(height: 14),
            Text(
              'Loading ANR fleet…',
              style: TextStyle(
                color: AnrColors.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    if (loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: CorbelGlassPane(
              color: AnrColors.downSoft,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline_rounded,
                      size: 42, color: AnrColors.down),
                  const SizedBox(height: 12),
                  Text(
                    loadError!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AnrColors.down,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: loadBuses,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Retry loading buses'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (widget.buses.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: CorbelGlassPane(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 68,
                    height: 68,
                    decoration: const BoxDecoration(
                      color: AnrColors.tileSky,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.directions_bus_rounded,
                        size: 34, color: AnrColors.ocean),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Add your first coach',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: AnrColors.navy,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Enter the registration plate, coach name, AC category, and '
                    'exact passenger seat capacity.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AnrColors.muted, height: 1.4),
                  ),
                  if (canManage) ...[
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AnrColors.blue,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: addBus,
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add first bus'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    final buses = widget.buses;
    final totalSeats = buses.fold<int>(0, (s, b) => s + b.seatCount);
    final acCount = buses.where((b) => b.isAc).length;
    final nonAcCount = buses.length - acCount;
    final savedLayoutCount = buses
        .where((b) => draftsByBusId.containsKey(busDocId(b.registration)))
        .length;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1400),
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 960;
            final pad = wide ? 24.0 : 14.0;

            final selectedBus = filtered.isEmpty
                ? null
                : filtered
                        .where((b) => busDocId(b.registration) == selectedBusId)
                        .firstOrNull ??
                    filtered.first;

            return ListView(
              padding: EdgeInsets.fromLTRB(pad, 6, pad, wide ? 28 : 96),
              children: [
                _fleetKpiStrip(
                  width: box.maxWidth,
                  busCount: buses.length,
                  totalSeats: totalSeats,
                  acCount: acCount,
                  nonAcCount: nonAcCount,
                  savedLayoutCount: savedLayoutCount,
                ),
                const SizedBox(height: 16),

                // Toolbar
                CorbelGlassPane(
                  padding: const EdgeInsets.all(14),
                  child: LayoutBuilder(
                    builder: (_, tBox) {
                      final stack = tBox.maxWidth < 680;
                      final search = TextField(
                        controller: searchController,
                        onChanged: (v) => setState(() => query = v),
                        decoration: InputDecoration(
                          hintText: 'Search bus, reg, driver or conductor…',
                          prefixIcon: const Icon(Icons.search_rounded),
                          suffixIcon: query.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.close_rounded),
                                  onPressed: () {
                                    searchController.clear();
                                    setState(() => query = '');
                                  },
                                )
                              : null,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                      );
                      final seg = CorbelSegmented<_FleetFilter>(
                        items: const [
                          (id: _FleetFilter.all, label: 'All'),
                          (id: _FleetFilter.ac, label: 'AC'),
                          (id: _FleetFilter.nonAc, label: 'Non-AC'),
                        ],
                        value: filter,
                        counts: {
                          _FleetFilter.all: buses.length,
                          _FleetFilter.ac: acCount,
                          _FleetFilter.nonAc: nonAcCount,
                        },
                        onChanged: (v) => setState(() => filter = v),
                      );
                      if (stack) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            search,
                            const SizedBox(height: 10),
                            seg,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: search),
                          const SizedBox(width: 14),
                          seg,
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(height: 18),

                if (filtered.isEmpty)
                  CorbelGlassPane(
                    padding: const EdgeInsets.symmetric(vertical: 42),
                    child: Column(
                      children: [
                        const Icon(Icons.directions_bus_outlined,
                            size: 40, color: AnrColors.blue),
                        const SizedBox(height: 10),
                        const Text(
                          'No matching coaches',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AnrColors.navy,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          query.trim().isNotEmpty
                              ? 'No bus matched "$query".'
                              : 'No buses in this climate category.',
                          style: const TextStyle(color: AnrColors.muted),
                        ),
                      ],
                    ),
                  )
                else if (wide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 5,
                        child: CorbelGlassPane(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(4, 2, 4, 12),
                                child: Row(
                                  children: [
                                    const Text(
                                      'ANR FLEET',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 1.1,
                                        color: AnrColors.ocean,
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      '${filtered.length} coach${filtered.length == 1 ? '' : 'es'}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: AnrColors.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              for (final bus in filtered)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: _FleetBusCard(
                                    bus: bus,
                                    draft: draftsByBusId[
                                        busDocId(bus.registration)],
                                    selected: selectedBus != null &&
                                        busDocId(selectedBus.registration) ==
                                            busDocId(bus.registration),
                                    onTap: () => setState(() =>
                                        selectedBusId =
                                            busDocId(bus.registration)),
                                    onEditCrew: canManage
                                        ? () => editBus(bus)
                                        : null,
                                    onMaintenance: () => _openMaintenance(bus),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        flex: 7,
                        child: selectedBus == null
                            ? const SizedBox.shrink()
                            : _BusInspectorPane(
                                bus: selectedBus,
                                draft: draftsByBusId[
                                    busDocId(selectedBus.registration)],
                                canManage: canManage,
                                onEditBus: () => editBus(selectedBus),
                                onEditLayout: () =>
                                    _openLayoutEditor(selectedBus),
                                onMaintenance: () =>
                                    _openMaintenance(selectedBus),
                                onCopyPhone: _copyCrewPhone,
                              ),
                      ),
                    ],
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final bus in filtered)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _FleetBusCard(
                            bus: bus,
                            draft: draftsByBusId[busDocId(bus.registration)],
                            selected: false,
                            onTap: () {
                              setState(() =>
                                  selectedBusId = busDocId(bus.registration));
                              openMobileInspector(bus, canManage);
                            },
                            onEditCrew:
                                canManage ? () => editBus(bus) : null,
                            onMaintenance: () => _openMaintenance(bus),
                          ),
                        ),
                    ],
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _fleetKpiStrip({
    required double width,
    required int busCount,
    required int totalSeats,
    required int acCount,
    required int nonAcCount,
    required int savedLayoutCount,
  }) {
    final cols = width >= 920 ? 4 : 2;
    final cards = [
      _FleetStatTile(
        color: AnrColors.tileSky,
        icon: Icons.directions_bus_rounded,
        eyebrow: 'FLEET COACHES',
        value: '$busCount',
        detail: '$acCount AC · $nonAcCount Non-AC',
      ),
      _FleetStatTile(
        color: AnrColors.tileMint,
        icon: Icons.event_seat_rounded,
        eyebrow: 'TOTAL SEATS',
        value: '$totalSeats',
        detail: 'Passenger seats across fleet',
      ),
      _FleetStatTile(
        color: AnrColors.tileMist,
        icon: Icons.ac_unit_rounded,
        eyebrow: 'AC SERVICE',
        value: '$acCount',
        detail: busCount == 0
            ? 'No coaches yet'
            : '${((acCount / busCount) * 100).round()}% climate controlled',
      ),
      _FleetStatTile(
        color: AnrColors.tileIce,
        icon: Icons.grid_on_rounded,
        eyebrow: 'LAYOUT DRAFTS',
        value: '$savedLayoutCount / $busCount',
        detail: savedLayoutCount == busCount
            ? 'Every coach has a saved draft'
            : '${busCount - savedLayoutCount} layout(s) awaiting draft',
      ),
    ];

    final rows = <List<Widget>>[];
    for (var i = 0; i < cards.length; i += cols) {
      rows.add(cards.sublist(i, (i + cols).clamp(0, cards.length)));
    }

    return Column(
      children: [
        for (var r = 0; r < rows.length; r++) ...[
          if (r > 0) const SizedBox(height: 12),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var c = 0; c < rows[r].length; c++) ...[
                  if (c > 0) const SizedBox(width: 12),
                  Expanded(child: rows[r][c]),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _FleetStatTile extends StatelessWidget {
  const _FleetStatTile({
    required this.color,
    required this.icon,
    required this.eyebrow,
    required this.value,
    required this.detail,
  });

  final Color color;
  final IconData icon;
  final String eyebrow;
  final String value;
  final String detail;

  @override
  Widget build(BuildContext context) => CorbelTile(
        color: color,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0x70FFFFFF),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, size: 15, color: AnrColors.ocean),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    eyebrow,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.45,
                      height: 1.15,
                      color: AnrColors.ocean,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 9),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  color: AnrColors.navy,
                ),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              detail,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AnrColors.muted,
              ),
            ),
          ],
        ),
      );
}

class _FleetBusCard extends StatelessWidget {
  const _FleetBusCard({
    required this.bus,
    required this.draft,
    required this.selected,
    required this.onTap,
    required this.onMaintenance,
    this.onEditCrew,
  });

  final BusProfile bus;
  final _DraftSummary? draft;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onMaintenance;
  final VoidCallback? onEditCrew;

  @override
  Widget build(BuildContext context) {
    final hasDraft = draft != null;
    return Material(
      color: selected ? AnrColors.tileIce : const Color(0xECFFFFFF),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: selected ? AnrColors.blue : const Color(0x280F3466),
          width: selected ? 1.8 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: selected
                            ? [AnrColors.navy, AnrColors.blue]
                            : bus.isAc
                                ? [AnrColors.tileSky, AnrColors.tileMint]
                                : [AnrColors.tileMist, AnrColors.tileIce],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      bus.isAc
                          ? Icons.ac_unit_rounded
                          : Icons.directions_bus_rounded,
                      size: 20,
                      color: selected ? Colors.white : AnrColors.ocean,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                bus.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: AnrColors.navy,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: selected
                                    ? Colors.white
                                    : AnrColors.tileIce,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                    color: const Color(0x281565C0)),
                              ),
                              child: Text(
                                bus.registration,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.4,
                                  color: AnrColors.ocean,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${bus.isAc ? 'AC Coach' : 'Non-AC'} · ${bus.seatCount} passenger ${bus.seatCount == 1 ? 'seat' : 'seats'}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AnrColors.muted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded,
                      color: AnrColors.faint),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  CrewBadgePill(
                    icon: Icons.drive_eta_outlined,
                    role: 'Driver',
                    member: bus.driver,
                    missingLabel: 'No driver assigned',
                  ),
                  CrewBadgePill(
                    icon: Icons.support_agent_rounded,
                    role: 'Conductor',
                    member: bus.conductor,
                    missingLabel: 'No conductor assigned',
                    warnIfMissingPhone: true,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: hasDraft ? AnrColors.upSoft : AnrColors.warnSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      hasDraft
                          ? 'Draft saved · Rev ${draft!.revision}'
                          : 'Layout verification pending',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: hasDraft ? AnrColors.up : AnrColors.warn,
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      if (onEditCrew != null)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            minimumSize: const Size(0, 32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: onEditCrew,
                          icon: const Icon(Icons.badge_outlined, size: 15),
                          label: const Text(
                            'Crew',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          minimumSize: const Size(0, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: onMaintenance,
                        icon: const Icon(Icons.build_outlined, size: 15),
                        label: const Text(
                          'Maintenance',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BusInspectorPane extends StatelessWidget {
  const _BusInspectorPane({
    required this.bus,
    required this.draft,
    required this.canManage,
    required this.onEditBus,
    required this.onEditLayout,
    required this.onMaintenance,
    required this.onCopyPhone,
  });

  final BusProfile bus;
  final _DraftSummary? draft;
  final bool canManage;
  final VoidCallback onEditBus;
  final VoidCallback onEditLayout;
  final VoidCallback onMaintenance;
  final void Function(String role, String phone) onCopyPhone;

  @override
  Widget build(BuildContext context) {
    final hasDraft = draft != null;
    final actualSeats =
        draft?.cells.where((n) => n > 0).length ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Royal Blue Coach Hero Banner
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: const LinearGradient(
              colors: [
                AnrColors.navy,
                AnrColors.ocean,
                Color(0xFF1A5CB8),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(color: const Color(0x5538BDF8), width: 1.2),
            boxShadow: const [
              BoxShadow(
                color: Color(0x380A2240),
                blurRadius: 28,
                spreadRadius: -8,
                offset: Offset(0, 14),
              ),
            ],
          ),
          child: Stack(
            children: [
              const Positioned(
                right: -20,
                top: -26,
                child: ExcludeSemantics(
                  child: Icon(
                    Icons.directions_bus_filled,
                    size: 136,
                    color: Color(0x1638BDF8),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x2838BDF8),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: const Color(0x5538BDF8)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                bus.isAc
                                    ? Icons.ac_unit_rounded
                                    : Icons.air_rounded,
                                size: 13,
                                color: AnrColors.tileSky,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                bus.isAc ? 'AC COACH' : 'NON-AC COACH',
                                style: const TextStyle(
                                  color: AnrColors.tileSky,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.0,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x1EFFFFFF),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'REG ${bus.registration}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      bus.name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${bus.seatCount} passenger ${bus.seatCount == 1 ? 'seat' : 'seats'} · Driver seat excluded',
                      style: const TextStyle(
                        color: Color(0xCCFFFFFF),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        if (canManage) ...[
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFFBAE6FD),
                              foregroundColor: AnrColors.navy,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 18),
                            ),
                            onPressed: onEditLayout,
                            icon: const Icon(Icons.grid_view_rounded, size: 18),
                            label: Text(
                              hasDraft
                                  ? 'Edit seat layout'
                                  : 'Configure seat layout',
                            ),
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              backgroundColor: const Color(0x1EFFFFFF),
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Color(0x557DD3FC)),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                            ),
                            onPressed: onEditBus,
                            icon: const Icon(Icons.edit_outlined, size: 17),
                            label: const Text('Edit coach & crew'),
                          ),
                        ],
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            backgroundColor: const Color(0x1EFFFFFF),
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Color(0x557DD3FC)),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 16),
                          ),
                          onPressed: onMaintenance,
                          icon: const Icon(Icons.build_outlined, size: 17),
                          label: const Text('Maintenance & availability'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Separate Driver & Conductor Crew Profiles
        CorbelGlassPane(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Crew profiles',
                          style: TextStyle(
                            fontSize: 17.5,
                            fontWeight: FontWeight.w700,
                            color: AnrColors.navy,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Separate driver and conductor profiles assigned to this coach.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AnrColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (canManage)
                    TextButton.icon(
                      onPressed: onEditBus,
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('Edit crew'),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (_, crewBox) {
                  final driverCard = _CrewProfileDisplayCard(
                    role: 'Driver',
                    icon: Icons.drive_eta_rounded,
                    tint: AnrColors.tileIce,
                    member: bus.driver,
                    emptyHint: 'No driver name or phone recorded yet.',
                    badgeText: 'CABIN DRIVER',
                    canManage: canManage,
                    onEdit: onEditBus,
                    onCopy: bus.driver.phone.isEmpty
                        ? null
                        : () => onCopyPhone('Driver', bus.driver.phone),
                  );
                  final conductorCard = _CrewProfileDisplayCard(
                    role: 'Conductor',
                    icon: Icons.support_agent_rounded,
                    tint: AnrColors.tileSky,
                    member: bus.conductor,
                    emptyHint:
                        'Add conductor phone to show Conductor No in booking SMS.',
                    badgeText: 'SMS CONDUCTOR NO',
                    canManage: canManage,
                    onEdit: onEditBus,
                    onCopy: bus.conductor.phone.isEmpty
                        ? null
                        : () => onCopyPhone('Conductor', bus.conductor.phone),
                  );
                  if (crewBox.maxWidth < 520) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        driverCard,
                        const SizedBox(height: 10),
                        conductorCard,
                      ],
                    );
                  }
                  return IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: driverCard),
                        const SizedBox(width: 12),
                        Expanded(child: conductorCard),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Coach Seat Plan / Verification Card
        CorbelGlassPane(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Coach seat layout',
                          style: TextStyle(
                            fontSize: 17.5,
                            fontWeight: FontWeight.w700,
                            color: AnrColors.navy,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Verified layout is snapshotted whenever a trip opens.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AnrColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: hasDraft ? AnrColors.upSoft : AnrColors.warnSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      hasDraft
                          ? 'Rev ${draft!.revision} · $actualSeats seats'
                          : 'No draft yet',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: hasDraft ? AnrColors.up : AnrColors.warn,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (hasDraft)
                _MiniCoachDeck(cells: draft!.cells)
              else
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: AnrColors.tileIce,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0x381565C0)),
                  ),
                  child: Column(
                    children: [
                      const Icon(Icons.airline_seat_recline_extra_rounded,
                          size: 36, color: AnrColors.blue),
                      const SizedBox(height: 10),
                      const Text(
                        'Seat map awaits verification',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AnrColors.navy,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Save the draft layout matching this coach’s exact '
                        'seat numbers, aisle spacing, and rear row before '
                        'opening bookings on new trips.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: AnrColors.muted,
                        ),
                      ),
                      if (canManage) ...[
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AnrColors.blue,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: onEditLayout,
                          icon: const Icon(Icons.edit_rounded, size: 17),
                          label: const Text('Open layout studio'),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MiniCoachDeck extends StatelessWidget {
  const _MiniCoachDeck({required this.cells});
  final List<int> cells;

  @override
  Widget build(BuildContext context) {
    final rowCount = cells.length ~/ 6;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
          decoration: BoxDecoration(
            color: const Color(0xFFF3F8FF),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0x381565C0), width: 1.4),
          ),
          child: Column(
            children: [
              // Windshield canopy
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: AnrColors.navy,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'DOOR',
                      style: TextStyle(
                        color: AnrColors.tileSky,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                      ),
                    ),
                    Text(
                      'FRONT ↑',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.album_outlined,
                            size: 13, color: AnrColors.tileSky),
                        SizedBox(width: 4),
                        Text(
                          'DRIVER',
                          style: TextStyle(
                            color: AnrColors.tileSky,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              for (var r = 0; r < rowCount; r++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Row(
                    children: [
                      for (var c = 0; c < 6; c++) ...[
                        if (c == 2) const SizedBox(width: 10),
                        Expanded(
                          child: _miniSeatCell(cells[r * 6 + c]),
                        ),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              const Text(
                'REAR OF COACH',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                  color: AnrColors.faint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniSeatCell(int num) {
    if (num <= 0) {
      return const SizedBox(height: 28);
    }
    return Container(
      height: 28,
      margin: const EdgeInsets.symmetric(horizontal: 2),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: const Color(0x551565C0)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F0F3466),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Text(
        num.toString().padLeft(2, '0'),
        style: const TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: AnrColors.navy,
        ),
      ),
    );
  }
}

/// Interactive Coach & Crew Studio for registering or editing a bus.
class AddBusScreen extends StatefulWidget {
  const AddBusScreen({
    super.key,
    required this.existingRegistrations,
    this.initialBus,
  });

  final List<String> existingRegistrations;
  final BusProfile? initialBus;

  @override
  State<AddBusScreen> createState() => _AddBusScreenState();
}

class _AddBusScreenState extends State<AddBusScreen> {
  final formKey = GlobalKey<FormState>();
  final registrationController = TextEditingController();
  final nameController = TextEditingController();
  final seatsController = TextEditingController();
  final driverNameController = TextEditingController();
  final driverPhoneController = TextEditingController();
  final conductorNameController = TextEditingController();
  final conductorPhoneController = TextEditingController();

  bool isAc = true;
  bool submitted = false;

  bool get isEditing => widget.initialBus != null;

  @override
  void initState() {
    super.initState();
    final b = widget.initialBus;
    if (b != null) {
      registrationController.text = b.registration;
      nameController.text = b.name;
      seatsController.text = '${b.seatCount}';
      isAc = b.isAc;
      driverNameController.text = b.driver.name;
      driverPhoneController.text = b.driver.displayPhone;
      conductorNameController.text = b.conductor.name;
      conductorPhoneController.text = b.conductor.displayPhone;
    }
    loadActiveCrewProfiles().then((list) {
      if (mounted) setState(() => savedProfiles = list);
    });
  }

  List<CrewProfileOption> savedProfiles = const [];

  String normalizeRegistration(String value) =>
      value.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  String _normalizedPhoneOrEmpty(TextEditingController controller) {
    final trimmed = controller.text.trim();
    if (trimmed.isEmpty) return '';
    return normalizeSriLankanPhone(trimmed) ?? trimmed;
  }

  @override
  void dispose() {
    registrationController.dispose();
    nameController.dispose();
    seatsController.dispose();
    driverNameController.dispose();
    driverPhoneController.dispose();
    conductorNameController.dispose();
    conductorPhoneController.dispose();
    super.dispose();
  }

  void saveBus() {
    if (submitted || !formKey.currentState!.validate()) return;
    submitted = true;
    Navigator.of(context).pop(
      BusProfile(
        registration: registrationController.text.trim().toUpperCase(),
        name: nameController.text.trim(),
        isAc: isAc,
        seatCount: int.parse(seatsController.text.trim()),
        driver: BusCrewMember(
          name: driverNameController.text.trim(),
          phone: _normalizedPhoneOrEmpty(driverPhoneController),
        ),
        conductor: BusCrewMember(
          name: conductorNameController.text.trim(),
          phone: _normalizedPhoneOrEmpty(conductorPhoneController),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final previewReg = registrationController.text.trim().isEmpty
        ? 'NP · BUS REG'
        : registrationController.text.trim().toUpperCase();
    final previewName = nameController.text.trim().isEmpty
        ? 'ANR Coach Name'
        : nameController.text.trim();
    final previewSeats = int.tryParse(seatsController.text.trim());
    final previewDriver = BusCrewMember(
      name: driverNameController.text.trim(),
      phone: driverPhoneController.text.trim(),
    );
    final previewConductor = BusCrewMember(
      name: conductorNameController.text.trim(),
      phone: conductorPhoneController.text.trim(),
    );

    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: BarTitle(isEditing ? 'Edit Coach & Crew' : 'Register New Coach'),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: LayoutBuilder(
              builder: (context, box) {
                final wide = box.maxWidth >= 900;
                final pad = wide ? 24.0 : 14.0;

                final formCard = Form(
                  key: formKey,
                  child: CorbelGlassPane(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Coach profile',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            color: AnrColors.navy,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Use the actual vehicle registration and capacity. '
                          'Exact seat numbering is verified in the layout studio next.',
                          style: TextStyle(
                            fontSize: 13,
                            color: AnrColors.muted,
                          ),
                        ),
                        const SizedBox(height: 22),
                        TextFormField(
                          controller: registrationController,
                          enabled: !isEditing,
                          readOnly: isEditing,
                          maxLength: 40,
                          textCapitalization: TextCapitalization.characters,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            labelText: 'Registration number',
                            hintText: 'e.g. NB-3993 or EP-5226',
                            helperText: isEditing
                                ? 'Registration stays fixed once added'
                                : null,
                            prefixIcon: const Icon(Icons.pin_outlined),
                          ),
                          validator: (value) {
                            if (isEditing) return null;
                            final text = (value ?? '').trim();
                            final normalized = normalizeRegistration(text);
                            if (normalized.isEmpty) {
                              return 'Enter the registration number';
                            }
                            if (text.length > 40) {
                              return 'Use at most 40 characters';
                            }
                            final duplicate =
                                widget.existingRegistrations.any(
                              (r) => normalizeRegistration(r) == normalized,
                            );
                            if (duplicate) {
                              return 'This bus registration already exists';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: nameController,
                          maxLength: 100,
                          textCapitalization: TextCapitalization.words,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Bus display name',
                            hintText: 'e.g. ANR Express · King 48',
                            prefixIcon: Icon(Icons.directions_bus_outlined),
                          ),
                          validator: (value) {
                            final name = (value ?? '').trim();
                            if (name.isEmpty) return 'Enter a display name';
                            if (name.length > 100) {
                              return 'Use at most 100 characters';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: seatsController,
                          enabled: !isEditing,
                          readOnly: isEditing,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            labelText: 'Passenger seat count',
                            helperText: isEditing
                                ? 'Seat capacity stays fixed to protect saved layouts'
                                : 'Total passenger seats (exclude the driver seat)',
                            prefixIcon: const Icon(Icons.event_seat_outlined),
                          ),
                          validator: (value) {
                            if (isEditing) return null;
                            final count = int.tryParse((value ?? '').trim());
                            if (count == null || count < 1 || count > 100) {
                              return 'Enter a seat count between 1 and 100';
                            }
                            return null;
                          },
                        ),
                        if (!isEditing) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              const Text(
                                'Quick presets:',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AnrColors.muted,
                                ),
                              ),
                              for (final n in [40, 45, 49, 54])
                                ChoiceChip(
                                  label: Text('$n seats'),
                                  selected: previewSeats == n,
                                  onSelected: (_) => setState(() {
                                    seatsController.text = '$n';
                                  }),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 18),
                        const Text(
                          'Coach climate category',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AnrColors.navy,
                          ),
                        ),
                        const SizedBox(height: 10),
                        LayoutBuilder(
                          builder: (_, cBox) {
                            final acCard = _ClimateOptionCard(
                              title: 'AC Coach',
                              subtitle: 'Air-conditioned service',
                              icon: Icons.ac_unit_rounded,
                              selected: isAc,
                              onTap: () => setState(() => isAc = true),
                            );
                            final nonAcCard = _ClimateOptionCard(
                              title: 'Non-AC Coach',
                              subtitle: 'Standard ventilation',
                              icon: Icons.air_rounded,
                              selected: !isAc,
                              onTap: () => setState(() => isAc = false),
                            );
                            if (cBox.maxWidth < 430) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  acCard,
                                  const SizedBox(height: 10),
                                  nonAcCard,
                                ],
                              );
                            }
                            return Row(
                              children: [
                                Expanded(child: acCard),
                                const SizedBox(width: 12),
                                Expanded(child: nonAcCard),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 20),
                        CrewFormSection(
                          title: 'Driver profile',
                          subtitle:
                              'Assigned coach driver details for staff & dispatch.',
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
                        const SizedBox(height: 14),
                        CrewFormSection(
                          title: 'Conductor profile',
                          subtitle:
                              'Shown to passengers as Conductor No on confirmation SMS & ticket page.',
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
                        const SizedBox(height: 24),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AnrColors.blue,
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(50),
                          ),
                          onPressed: saveBus,
                          icon: Icon(
                            isEditing ? Icons.check_rounded : Icons.add_rounded,
                          ),
                          label: Text(
                            isEditing
                                ? 'Save coach & crew'
                                : 'Add coach to fleet',
                          ),
                        ),
                      ],
                    ),
                  ),
                );

                final previewPane = Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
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
                        Border.all(color: const Color(0x5538BDF8), width: 1.2),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x380A2240),
                        blurRadius: 28,
                        spreadRadius: -8,
                        offset: Offset(0, 14),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            const Text(
                              'COACH CARD PREVIEW',
                              style: TextStyle(
                                color: AnrColors.tileSky,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.2,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0x2838BDF8),
                                borderRadius: BorderRadius.circular(999),
                                border:
                                    Border.all(color: const Color(0x5538BDF8)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    isAc
                                        ? Icons.ac_unit_rounded
                                        : Icons.air_rounded,
                                    size: 13,
                                    color: AnrColors.tileSky,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    isAc ? 'AC' : 'Non-AC',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          previewReg,
                          style: const TextStyle(
                            color: AnrColors.navy,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        previewName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.4,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        previewSeats == null
                            ? 'Enter seat count to preview capacity'
                            : '$previewSeats passenger seats · Ready for layout draft',
                        style: const TextStyle(
                          color: Color(0xCCFFFFFF),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0x1EFFFFFF),
                          borderRadius: BorderRadius.circular(16),
                          border:
                              Border.all(color: const Color(0x337DD3FC)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'CREW PROFILES',
                              style: TextStyle(
                                color: AnrColors.tileSky,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.0,
                              ),
                            ),
                            const SizedBox(height: 8),
                            _PreviewCrewRow(
                              icon: Icons.drive_eta_rounded,
                              role: 'Driver',
                              member: previewDriver,
                            ),
                            const SizedBox(height: 6),
                            _PreviewCrewRow(
                              icon: Icons.support_agent_rounded,
                              role: 'Conductor',
                              member: previewConductor,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0x1EFFFFFF),
                          borderRadius: BorderRadius.circular(16),
                          border:
                              Border.all(color: const Color(0x337DD3FC)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'NEXT STEP AFTER SAVING',
                              style: TextStyle(
                                color: AnrColors.tileSky,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.0,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Open this bus in the Seat Layout Studio to verify '
                              'aisle spacing, rear row, and exact seat numbers '
                              'before opening bookings.',
                              style: TextStyle(
                                color: Color(0xEBFFFFFF),
                                fontSize: 12.5,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );

                return ListView(
                  padding: EdgeInsets.fromLTRB(pad, 6, pad, 28),
                  children: [
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 7, child: formCard),
                          const SizedBox(width: 20),
                          Expanded(flex: 5, child: previewPane),
                        ],
                      )
                    else ...[
                      previewPane,
                      const SizedBox(height: 16),
                      formCard,
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _ClimateOptionCard extends StatelessWidget {
  const _ClimateOptionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? AnrColors.tileSky : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: selected ? AnrColors.blue : AnrColors.line,
            width: selected ? 1.6 : 1.0,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected ? AnrColors.navy : AnrColors.tileIce,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    icon,
                    size: 19,
                    color: selected ? Colors.white : AnrColors.ocean,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AnrColors.navy,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AnrColors.muted,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                if (selected)
                  const Icon(Icons.check_circle_rounded,
                      size: 18, color: AnrColors.navy),
              ],
            ),
          ),
        ),
      );
}

class _CrewProfileDisplayCard extends StatelessWidget {
  const _CrewProfileDisplayCard({
    required this.role,
    required this.icon,
    required this.tint,
    required this.member,
    required this.emptyHint,
    required this.badgeText,
    required this.canManage,
    required this.onEdit,
    required this.onCopy,
  });

  final String role;
  final IconData icon;
  final Color tint;
  final BusCrewMember member;
  final String emptyHint;
  final String badgeText;
  final bool canManage;
  final VoidCallback onEdit;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final phone = member.displayPhone;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0x2E1565C0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(icon, size: 17, color: AnrColors.ocean),
                    ),
                    const SizedBox(width: 9),
                    Text(
                      role,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AnrColors.navy,
                      ),
                    ),
                  ],
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    badgeText,
                    style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: AnrColors.ocean,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (member.isEmpty)
            Text(
              emptyHint,
              style: const TextStyle(
                fontSize: 12.5,
                color: AnrColors.muted,
                height: 1.35,
              ),
            )
          else ...[
            Text(
              member.name.isNotEmpty ? member.name : 'Name not added',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: member.name.isNotEmpty ? AnrColors.navy : AnrColors.muted,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(Icons.phone_outlined,
                    size: 15, color: AnrColors.ocean),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    phone.isNotEmpty ? phone : 'No phone number added',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color:
                          phone.isNotEmpty ? AnrColors.navy : AnrColors.warn,
                    ),
                  ),
                ),
                if (onCopy != null)
                  IconButton(
                    tooltip: 'Copy $role phone',
                    visualDensity: VisualDensity.compact,
                    onPressed: onCopy,
                    icon: const Icon(Icons.copy_rounded,
                        size: 16, color: AnrColors.ocean),
                  ),
              ],
            ),
          ],
          if (canManage && member.isEmpty) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onEdit,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: Text('Add $role'),
            ),
          ],
        ],
      ),
    );
  }
}

class _PreviewCrewRow extends StatelessWidget {
  const _PreviewCrewRow({
    required this.icon,
    required this.role,
    required this.member,
  });

  final IconData icon;
  final String role;
  final BusCrewMember member;

  @override
  Widget build(BuildContext context) {
    final text = member.isEmpty
        ? 'Not assigned yet'
        : [
            if (member.name.isNotEmpty) member.name,
            if (member.phone.isNotEmpty) member.phone,
          ].join(' · ');

    return Row(
      children: [
        Icon(icon, size: 15, color: AnrColors.tileSky),
        const SizedBox(width: 7),
        Text(
          '$role: ',
          style: const TextStyle(
            color: AnrColors.tileSky,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: member.isEmpty
                  ? const Color(0x99FFFFFF)
                  : const Color(0xEBFFFFFF),
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
