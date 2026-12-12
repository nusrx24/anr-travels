import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'common/anr_theme.dart';
import 'staff/staff_access.dart';

enum _RouteFilter { all, timed, needsTiming }

/// 2026 Corbel Royal Blue Routes & Stops workspace.
///
/// Desktop (>= 960px) presents a split master-detail corridor studio with a
/// live vertical transit timeline; mobile presents compact corridor cards
/// and a frosted bottom drawer inspector.
class RoutesScreen extends StatefulWidget {
  const RoutesScreen({super.key});

  @override
  State<RoutesScreen> createState() => _RoutesScreenState();
}

class _RoutesScreenState extends State<RoutesScreen> {
  bool loading = true;
  String? error;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> routes = [];

  final searchController = TextEditingController();
  String query = '';
  _RouteFilter filter = _RouteFilter.all;
  String? selectedRouteId;

  @override
  void initState() {
    super.initState();
    loadRoutes();
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  Future<void> loadRoutes() async {
    setState(() {
      loading = true;
      error = null;
    });

    try {
      final result = await FirebaseFirestore.instance
          .collection('routes')
          .orderBy('name')
          .get(const GetOptions(source: Source.server));

      if (!mounted) return;
      setState(() {
        routes = result.docs;
        if (routes.isEmpty) {
          selectedRouteId = null;
        } else if (selectedRouteId == null ||
            !routes.any((r) => r.id == selectedRouteId)) {
          selectedRouteId = routes.first.id;
        }
      });
    } on FirebaseException catch (exception) {
      if (!mounted) return;
      setState(() {
        error = 'Could not load routes (${exception.code}). '
            'Check your connection and Firestore rules.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => error = 'Could not load routes. Please retry.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> addRoute() async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const AddRouteScreen(),
      ),
    );

    if (created == true && mounted) await loadRoutes();
  }

  static List<String> stopsOf(Map<String, dynamic> route) {
    final raw = route['stops'];
    if (raw is! List) return const [];
    return [for (final s in raw) '$s'];
  }

  static List<int>? parseSavedOffsets(Map<String, dynamic> route, int count) {
    final raw = route['stopOffsets'];
    if (raw is! List || raw.length != count) return null;
    if (raw.any((v) => v is! int || v < 0 || v > 2880)) return null;
    return List<int>.from(raw);
  }

  static String formatDurationBadge(int mins) {
    if (mins <= 0) return 'Departure (0m)';
    final h = mins ~/ 60;
    final m = mins % 60;
    if (h == 0) return '+${m}m';
    if (m == 0) return '+${h}h';
    return '+${h}h ${m}m';
  }

  static String formatOffset(int index, List<int>? offsets, int stopCount) {
    if (offsets != null && index < offsets.length) {
      final mins = offsets[index];
      if (mins == 0) return 'Departure point (+0 min)';
      final h = mins ~/ 60;
      final m = mins % 60;
      if (h == 0) return '+$m min after departure';
      if (m == 0) return '+${h}h after departure';
      return '+${h}h ${m}m after departure';
    }
    if (index == 0) return 'Departure stand';
    if (index == stopCount - 1) return 'Final destination (ETA not set)';
    return 'Intermediate stand (ETA not set)';
  }

  Future<void> editStopOffsets(
      QueryDocumentSnapshot<Map<String, dynamic>> doc) async {
    final route = doc.data();
    final stops = stopsOf(route);
    if (stops.length < 2) return;
    final existing = parseSavedOffsets(route, stops.length);
    final totalMinutes = List<int>.generate(
      stops.length,
      (i) => existing != null ? existing[i] : 0,
    );
    String? dialogError;
    bool saving = false;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Widget stopRow(int i) {
            final hrs = totalMinutes[i] ~/ 60;
            final mins = totalMinutes[i] % 60;
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: i == 0 ? AnrColors.tileIce : Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: i == 0
                      ? const Color(0x441565C0)
                      : AnrColors.line,
                ),
              ),
              child: LayoutBuilder(
                builder: (_, box) {
                  final compact = box.maxWidth < 400;
                  final labelBlock = Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: i == 0
                              ? AnrColors.ocean
                              : AnrColors.tileSky,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: i == 0 ? Colors.white : AnrColors.navy,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              stops[i],
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                                color: AnrColors.ink,
                              ),
                            ),
                            Text(
                              i == 0
                                  ? 'Origin · ${formatDurationBadge(totalMinutes[i])}'
                                  : '${i == stops.length - 1 ? 'Destination' : 'Stand #${i + 1}'} · ${formatDurationBadge(totalMinutes[i])}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AnrColors.muted,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );

                  final controls = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _TimeBoxStepper(
                        label: 'Hours',
                        value: hrs,
                        max: 48,
                        enabled: !saving,
                        onChanged: (newH) => setDialogState(() {
                          final adjustedM = newH == 48 ? 0 : mins;
                          totalMinutes[i] =
                              (newH * 60 + adjustedM).clamp(0, 2880);
                          dialogError = null;
                        }),
                      ),
                      const SizedBox(width: 8),
                      _TimeBoxStepper(
                        label: 'Mins',
                        value: mins,
                        max: 59,
                        enabled: !saving && hrs < 48,
                        onChanged: (newM) => setDialogState(() {
                          totalMinutes[i] =
                              (hrs * 60 + newM).clamp(0, 2880);
                          dialogError = null;
                        }),
                      ),
                    ],
                  );

                  if (compact) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        labelBlock,
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: controls,
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: labelBlock),
                      const SizedBox(width: 12),
                      controls,
                    ],
                  );
                },
              ),
            );
          }

          return Dialog(
            backgroundColor: AnrColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560, maxHeight: 680),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Royal Blue header
                  Container(
                    padding: const EdgeInsets.fromLTRB(22, 20, 18, 18),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [AnrColors.navy, AnrColors.ocean],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(24),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: const Color(0x2838BDF8),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.schedule_rounded,
                              color: AnrColors.tileSky),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Stand Passing Times',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                '${route['name']} · Time after departure',
                                style: const TextStyle(
                                  color: Color(0xCCFFFFFF),
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: saving
                              ? null
                              : () => Navigator.of(ctx).pop(false),
                          icon: const Icon(Icons.close_rounded,
                              color: Colors.white70),
                        ),
                      ],
                    ),
                  ),

                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < stops.length; i++) stopRow(i),
                          if (dialogError != null) ...[
                            const SizedBox(height: 6),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AnrColors.downSoft,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                dialogError!,
                                style: const TextStyle(
                                  color: AnrColors.down,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: saving
                              ? null
                              : () => Navigator.of(ctx).pop(false),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AnrColors.blue,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: saving
                              ? null
                              : () async {
                                  for (var i = 0; i < stops.length; i++) {
                                    if (totalMinutes[i] < 0 ||
                                        totalMinutes[i] > 2880) {
                                      setDialogState(() => dialogError =
                                          'Stand "${stops[i]}" must be between 0m and 48h.');
                                      return;
                                    }
                                  }
                                  final user =
                                      FirebaseAuth.instance.currentUser;
                                  if (user == null) {
                                    setDialogState(() =>
                                        dialogError = 'Please sign in again.');
                                    return;
                                  }
                                  setDialogState(() {
                                    saving = true;
                                    dialogError = null;
                                  });
                                  try {
                                    await doc.reference.update({
                                      'stopOffsets': totalMinutes,
                                      'updatedBy': user.uid,
                                      'updatedAt':
                                          FieldValue.serverTimestamp(),
                                    });
                                    if (ctx.mounted) {
                                      Navigator.of(ctx).pop(true);
                                    }
                                  } on FirebaseException catch (e) {
                                    setDialogState(() {
                                      saving = false;
                                      dialogError =
                                          'Could not save stand times (${e.code}).';
                                    });
                                  } catch (_) {
                                    setDialogState(() {
                                      saving = false;
                                      dialogError =
                                          'Could not save stand times.';
                                    });
                                  }
                                },
                          icon: const Icon(Icons.check_rounded, size: 18),
                          label: Text(saving ? 'Saving…' : 'Save stand times'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Estimated stand times saved.')),
      );
      await loadRoutes();
    }
  }

  void openMobileInspector(
      QueryDocumentSnapshot<Map<String, dynamic>> doc, bool canManage) {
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
                    _RouteInspectorPane(
                      doc: doc,
                      canManage: canManage,
                      onEditStandTimes: () {
                        Navigator.of(sheetCtx).pop();
                        editStopOffsets(doc);
                      },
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

  List<QueryDocumentSnapshot<Map<String, dynamic>>> get _filteredRoutes {
    final q = query.trim().toLowerCase();
    return routes.where((doc) {
      final d = doc.data();
      final stops = stopsOf(d);
      final hasTiming = parseSavedOffsets(d, stops.length) != null;
      if (filter == _RouteFilter.timed && !hasTiming) return false;
      if (filter == _RouteFilter.needsTiming && hasTiming) return false;
      if (q.isEmpty) return true;
      final nameMatch = '${d['name'] ?? ''}'.toLowerCase().contains(q);
      final stopMatch = stops.any((s) => s.toLowerCase().contains(q));
      return nameMatch || stopMatch;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final canManage =
        (context.dependOnInheritedWidgetOfExactType<StaffAccessScope>()?.access ??
                StaffAccess.read(context))
            .can(StaffAccess.manageFleet);

    final filtered = _filteredRoutes;
    final wideScreen = MediaQuery.sizeOf(context).width >= 960;

    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const BarTitle('Routes & Stops'),
          actions: [
            if (wideScreen && canManage)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AnrColors.blue,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: loading ? null : addRoute,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add route'),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: IconButton(
                style: IconButton.styleFrom(
                  backgroundColor: AnrColors.glassStrong,
                  side: const BorderSide(color: AnrColors.glassRim),
                ),
                onPressed: loading ? null : loadRoutes,
                tooltip: 'Refresh routes',
                icon: const Icon(Icons.refresh_rounded),
              ),
            ),
          ],
        ),
        body: _buildBody(filtered, canManage),
        floatingActionButton: (!wideScreen && canManage && !loading && error == null)
            ? FloatingActionButton.extended(
                backgroundColor: AnrColors.ocean,
                foregroundColor: Colors.white,
                onPressed: addRoute,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add route'),
              )
            : null,
      ),
    );
  }

  Widget _buildBody(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> filtered,
    bool canManage,
  ) {
    if (loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: AnrColors.blue),
            SizedBox(height: 14),
            Text(
              'Loading ANR corridors…',
              style: TextStyle(
                color: AnrColors.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    if (error != null) {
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
                    error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AnrColors.down,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: loadRoutes,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (routes.isEmpty) {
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
                    child: const Icon(Icons.route_rounded,
                        size: 34, color: AnrColors.ocean),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'No bus corridors yet',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: AnrColors.navy,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Add your origin, boarding stands, and destination in travel '
                    'order. Staff will pick stands from here when booking.',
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
                      onPressed: addRoute,
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Create first route'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    final totalStops =
        routes.fold<int>(0, (s, doc) => s + stopsOf(doc.data()).length);
    final timedCount = routes.where((doc) {
      final d = doc.data();
      return parseSavedOffsets(d, stopsOf(d).length) != null;
    }).length;
    final untimedCount = routes.length - timedCount;
    final intermediateRoutes =
        routes.where((doc) => stopsOf(doc.data()).length > 2).length;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1400),
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 960;
            final pad = wide ? 24.0 : 14.0;

            final selectedDoc = filtered.isEmpty
                ? null
                : filtered.where((r) => r.id == selectedRouteId).firstOrNull ??
                    filtered.first;

            return ListView(
              padding: EdgeInsets.fromLTRB(pad, 6, pad, wide ? 28 : 96),
              children: [
                _kpiStrip(
                  width: box.maxWidth,
                  totalRoutes: routes.length,
                  totalStops: totalStops,
                  timedCount: timedCount,
                  intermediateCount: intermediateRoutes,
                ),
                const SizedBox(height: 16),

                // Toolbar: search + status segmented pill
                CorbelGlassPane(
                  padding: const EdgeInsets.all(14),
                  child: LayoutBuilder(
                    builder: (_, tBox) {
                      final stack = tBox.maxWidth < 680;
                      final search = TextField(
                        controller: searchController,
                        onChanged: (v) => setState(() => query = v),
                        decoration: InputDecoration(
                          hintText: 'Search corridor or boarding stand…',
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
                      final seg = CorbelSegmented<_RouteFilter>(
                        items: const [
                          (id: _RouteFilter.all, label: 'All'),
                          (id: _RouteFilter.timed, label: 'ETAs set'),
                          (id: _RouteFilter.needsTiming, label: 'Needs ETAs'),
                        ],
                        value: filter,
                        counts: {
                          _RouteFilter.all: routes.length,
                          _RouteFilter.timed: timedCount,
                          _RouteFilter.needsTiming: untimedCount,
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
                        const Icon(Icons.search_off_rounded,
                            size: 40, color: AnrColors.blue),
                        const SizedBox(height: 10),
                        const Text(
                          'No matching routes',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AnrColors.navy,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          query.trim().isNotEmpty
                              ? 'Nothing matched "$query".'
                              : 'No routes match this ETA filter.',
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
                                      'CORRIDORS',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 1.1,
                                        color: AnrColors.ocean,
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      '${filtered.length} shown',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: AnrColors.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              for (final doc in filtered)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: _CorridorCard(
                                    doc: doc,
                                    selected: selectedDoc?.id == doc.id,
                                    onTap: () => setState(
                                        () => selectedRouteId = doc.id),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        flex: 7,
                        child: selectedDoc == null
                            ? const SizedBox.shrink()
                            : _RouteInspectorPane(
                                doc: selectedDoc,
                                canManage: canManage,
                                onEditStandTimes: () =>
                                    editStopOffsets(selectedDoc),
                              ),
                      ),
                    ],
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final doc in filtered)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _CorridorCard(
                            doc: doc,
                            selected: false,
                            onTap: () {
                              setState(() => selectedRouteId = doc.id);
                              openMobileInspector(doc, canManage);
                            },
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

  Widget _kpiStrip({
    required double width,
    required int totalRoutes,
    required int totalStops,
    required int timedCount,
    required int intermediateCount,
  }) {
    final cols = width >= 920 ? 4 : 2;
    final cards = [
      _RouteStatTile(
        color: AnrColors.tileSky,
        icon: Icons.route_rounded,
        eyebrow: 'CORRIDORS',
        value: '$totalRoutes',
        detail: 'One-way directional routes',
      ),
      _RouteStatTile(
        color: AnrColors.tileMint,
        icon: Icons.pin_drop_rounded,
        eyebrow: 'BOARDING STANDS',
        value: '$totalStops',
        detail: 'Across all active routes',
      ),
      _RouteStatTile(
        color: AnrColors.tileMist,
        icon: Icons.schedule_rounded,
        eyebrow: 'STAND ETAS SET',
        value: '$timedCount / $totalRoutes',
        detail: timedCount == totalRoutes
            ? 'All routes auto-calculate stand ETAs'
            : '${totalRoutes - timedCount} route(s) need stand times',
      ),
      _RouteStatTile(
        color: AnrColors.tileIce,
        icon: Icons.alt_route_rounded,
        eyebrow: 'MULTI-STOP',
        value: '$intermediateCount',
        detail: 'With intermediate pickup stands',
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

class _RouteStatTile extends StatelessWidget {
  const _RouteStatTile({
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
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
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

class _CorridorCard extends StatelessWidget {
  const _CorridorCard({
    required this.doc,
    required this.selected,
    required this.onTap,
  });

  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = doc.data();
    final name = '${d['name'] ?? 'Route'}';
    final stops = _RoutesScreenState.stopsOf(d);
    final offsets = _RoutesScreenState.parseSavedOffsets(d, stops.length);
    final hasTiming = offsets != null;
    final origin = stops.isEmpty ? 'Origin' : stops.first;
    final dest = stops.length < 2 ? 'Destination' : stops.last;
    final totalEta = hasTiming && offsets.isNotEmpty
        ? _RoutesScreenState.formatDurationBadge(offsets.last)
        : null;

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
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: selected
                            ? [AnrColors.navy, AnrColors.blue]
                            : [AnrColors.tileSky, AnrColors.tileMist],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      Icons.route_rounded,
                      size: 19,
                      color: selected ? Colors.white : AnrColors.ocean,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: AnrColors.navy,
                          ),
                        ),
                        Text(
                          '${stops.length} stand${stops.length == 1 ? '' : 's'}'
                          '${totalEta != null ? ' · Est. $totalEta' : ''}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AnrColors.muted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: hasTiming ? AnrColors.upSoft : AnrColors.warnSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          hasTiming
                              ? Icons.check_circle_outline_rounded
                              : Icons.schedule_rounded,
                          size: 13,
                          color: hasTiming ? AnrColors.up : AnrColors.warn,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          hasTiming ? 'ETAs set' : 'Needs ETAs',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: hasTiming ? AnrColors.up : AnrColors.warn,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // Mini visual route track strip
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(
                  color: selected ? Colors.white : const Color(0xFFF3F8FF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0x1C1565C0)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: AnrColors.blue,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 1.5),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        origin,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AnrColors.ink,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Icon(
                        Icons.east_rounded,
                        size: 15,
                        color: selected ? AnrColors.blue : AnrColors.faint,
                      ),
                    ),
                    Flexible(
                      child: Text(
                        dest,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AnrColors.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Container(
                      width: 9,
                      height: 9,
                      decoration: const BoxDecoration(
                        color: AnrColors.navy,
                        shape: BoxShape.circle,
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
}

class _RouteInspectorPane extends StatelessWidget {
  const _RouteInspectorPane({
    required this.doc,
    required this.canManage,
    required this.onEditStandTimes,
  });

  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  final bool canManage;
  final VoidCallback onEditStandTimes;

  @override
  Widget build(BuildContext context) {
    final route = doc.data();
    final name = '${route['name'] ?? 'Route'}';
    final stops = _RoutesScreenState.stopsOf(route);
    final offsets = _RoutesScreenState.parseSavedOffsets(route, stops.length);
    final origin = stops.isEmpty ? 'Origin' : stops.first;
    final dest = stops.length < 2 ? 'Destination' : stops.last;
    final totalEta = offsets != null && offsets.isNotEmpty
        ? _RoutesScreenState.formatDurationBadge(offsets.last)
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Deep Royal Blue Hero Corridor Banner
        Container(
          padding: const EdgeInsets.all(22),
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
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
                    child: const Text(
                      'CORRIDOR PROFILE',
                      style: TextStyle(
                        color: AnrColors.tileSky,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                      ),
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
                      '${stops.length} stops${totalEta != null ? ' · Est. $totalEta' : ''}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    origin,
                    style: const TextStyle(
                      color: AnrColors.tileSky,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Icon(Icons.arrow_forward_rounded,
                      size: 16, color: Color(0xFF7DD3FC)),
                  Text(
                    dest,
                    style: const TextStyle(
                      color: AnrColors.tileSky,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              if (canManage) ...[
                const SizedBox(height: 18),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFBAE6FD),
                    foregroundColor: AnrColors.navy,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                  ),
                  onPressed: onEditStandTimes,
                  icon: const Icon(Icons.schedule_rounded, size: 18),
                  label: Text(
                    offsets == null
                        ? 'Set estimated stand times'
                        : 'Edit estimated stand times',
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Vertical Transit Timeline Glass Card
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
                          'Stops in travel order',
                          style: TextStyle(
                            fontSize: 17.5,
                            fontWeight: FontWeight.w700,
                            color: AnrColors.navy,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Passengers pick boarding & drop-off stands from this sequence.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AnrColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (offsets == null && canManage)
                    TextButton.icon(
                      onPressed: onEditStandTimes,
                      icon: const Icon(Icons.add_alarm_rounded, size: 17),
                      label: const Text('Add ETAs'),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              for (var i = 0; i < stops.length; i++)
                _TimelineStopNode(
                  index: i,
                  total: stops.length,
                  stopName: stops[i],
                  subtitle: _RoutesScreenState.formatOffset(
                      i, offsets, stops.length),
                  badge: offsets != null && i < offsets.length
                      ? _RoutesScreenState.formatDurationBadge(offsets[i])
                      : null,
                  onTap: canManage ? onEditStandTimes : null,
                ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: AnrColors.tileIce,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0x301565C0)),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.auto_awesome_outlined,
                        size: 18, color: AnrColors.blue),
                    SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        'Estimated stand times automatically calculate when the '
                        'bus passes each stand during seat booking and SMS alerts.',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: AnrColors.ink,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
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

class _TimelineStopNode extends StatelessWidget {
  const _TimelineStopNode({
    required this.index,
    required this.total,
    required this.stopName,
    required this.subtitle,
    this.badge,
    this.onTap,
  });

  final int index;
  final int total;
  final String stopName;
  final String subtitle;
  final String? badge;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isFirst = index == 0;
    final isLast = index == total - 1;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Track rail + node
          SizedBox(
            width: 36,
            child: Column(
              children: [
                Expanded(
                  flex: 2,
                  child: Container(
                    width: 2.5,
                    color: isFirst
                        ? Colors.transparent
                        : const Color(0x551565C0),
                  ),
                ),
                Container(
                  width: isFirst || isLast ? 28 : 24,
                  height: isFirst || isLast ? 28 : 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: isFirst
                        ? AnrColors.blue
                        : isLast
                            ? AnrColors.navy
                            : Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isFirst || isLast ? Colors.white : AnrColors.blue,
                      width: 2.2,
                    ),
                    boxShadow: isFirst || isLast
                        ? const [
                            BoxShadow(
                              color: Color(0x381565C0),
                              blurRadius: 8,
                              offset: Offset(0, 3),
                            ),
                          ]
                        : null,
                  ),
                  child: isFirst
                      ? const Icon(Icons.play_arrow_rounded,
                          size: 15, color: Colors.white)
                      : isLast
                          ? const Icon(Icons.flag_rounded,
                              size: 13, color: Colors.white)
                          : Text(
                              '${index + 1}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AnrColors.ocean,
                              ),
                            ),
                ),
                Expanded(
                  flex: 3,
                  child: Container(
                    width: 2.5,
                    color: isLast
                        ? Colors.transparent
                        : const Color(0x551565C0),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          // Stand Card
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Material(
                color: isFirst || isLast
                    ? const Color(0xFFF3F8FF)
                    : Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(15),
                  side: BorderSide(
                    color: isFirst || isLast
                        ? const Color(0x381565C0)
                        : AnrColors.line,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                stopName,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: AnrColors.navy,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                subtitle,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AnrColors.muted,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: badge != null
                                ? AnrColors.tileSky
                                : AnrColors.well,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            badge ?? 'Set ETA',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: badge != null
                                  ? AnrColors.navy
                                  : AnrColors.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TimeBoxStepper extends StatelessWidget {
  const _TimeBoxStepper({
    required this.label,
    required this.value,
    required this.max,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final int value;
  final int max;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final unit = label.toLowerCase().startsWith('h') ? 'h' : 'm';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            color: AnrColors.muted,
          ),
        ),
        const SizedBox(height: 3),
        Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: enabled ? const Color(0xFFF3F8FF) : AnrColors.well,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: enabled ? const Color(0x401565C0) : AnrColors.line,
            ),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: value.clamp(0, max),
              isDense: true,
              menuMaxHeight: 260,
              borderRadius: BorderRadius.circular(14),
              icon: Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 17,
                color: enabled ? AnrColors.ocean : AnrColors.faint,
              ),
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: enabled ? AnrColors.navy : AnrColors.faint,
              ),
              onChanged: enabled
                  ? (v) {
                      if (v != null) onChanged(v);
                    }
                  : null,
              items: [
                for (var v = 0; v <= max; v++)
                  DropdownMenuItem<int>(
                    value: v,
                    child: Text('${v.toString().padLeft(2, '0')}$unit'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DraftStop {
  _DraftStop({String initialName = '', int initialOffset = 0})
      : controller = TextEditingController(text: initialName),
        offsetMinutes = initialOffset;

  final TextEditingController controller;
  int offsetMinutes;

  void dispose() => controller.dispose();
}

/// Interactive visual step-by-step route & stop builder matching ANR Royal Blue.
class AddRouteScreen extends StatefulWidget {
  const AddRouteScreen({super.key});

  @override
  State<AddRouteScreen> createState() => _AddRouteScreenState();
}

class _AddRouteScreenState extends State<AddRouteScreen> {
  final formKey = GlobalKey<FormState>();
  final nameController = TextEditingController();
  final List<_DraftStop> draftStops = [
    _DraftStop(initialOffset: 0),
    _DraftStop(initialOffset: 0),
  ];

  // Reused for retries, preventing a duplicate after an uncertain response.
  final routeRef = FirebaseFirestore.instance.collection('routes').doc();

  bool includeEtas = false;
  bool saving = false;
  String? error;
  Map<String, dynamic>? pendingPayload;

  List<String> parseStops() => [
        for (final d in draftStops)
          if (d.controller.text.trim().isNotEmpty) d.controller.text.trim(),
      ];

  String normalizedStop(String stop) =>
      stop.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  @override
  void dispose() {
    nameController.dispose();
    for (final s in draftStops) {
      s.dispose();
    }
    super.dispose();
  }

  void addIntermediateStop() {
    if (draftStops.length >= 12) return;
    setState(() {
      final insertAt = (draftStops.length - 1).clamp(1, draftStops.length);
      draftStops.insert(insertAt, _DraftStop());
    });
  }

  void removeStopAt(int index) {
    if (draftStops.length <= 2) return;
    setState(() {
      final removed = draftStops.removeAt(index);
      removed.dispose();
    });
  }

  void moveStop(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= draftStops.length) return;
    setState(() {
      final item = draftStops.removeAt(index);
      draftStops.insert(target, item);
    });
  }

  Future<void> quickPasteStops() async {
    final pasteCtrl = TextEditingController(
      text: parseStops().join('\n'),
    );
    final result = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Quick paste stands'),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: pasteCtrl,
            minLines: 6,
            maxLines: 12,
            decoration: const InputDecoration(
              labelText: 'One stand per line (2–12 stops)',
              alignLabelWithHint: true,
              hintText: 'Eravur\nValaichenai\nPolonnaruwa\nColombo',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final lines = pasteCtrl.text
                  .split('\n')
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty)
                  .toList();
              Navigator.of(ctx).pop(lines);
            },
            child: const Text('Apply stands'),
          ),
        ],
      ),
    );
    pasteCtrl.dispose();
    if (result == null || result.length < 2 || result.length > 12 || !mounted) {
      return;
    }
    setState(() {
      for (final old in draftStops) {
        old.dispose();
      }
      draftStops
        ..clear()
        ..addAll(result.map((name) => _DraftStop(initialName: name)));
    });
  }

  String? _validateStopsList() {
    if (draftStops.any((d) => d.controller.text.trim().isEmpty)) {
      return 'Fill in every stand name (or remove blank stops).';
    }
    final stops = parseStops();
    if (stops.length < 2 || stops.length > 12) {
      return 'Enter between 2 and 12 stops.';
    }
    if (stops.any((s) => s.length > 100)) {
      return 'Each stop must be 100 characters or fewer.';
    }
    if (stops.map(normalizedStop).toSet().length != stops.length) {
      return 'Use distinct stop names for each stand.';
    }
    return null;
  }

  Future<void> saveRoute() async {
    if (saving) return;

    if (pendingPayload == null) {
      final formOk = formKey.currentState!.validate();
      final stopsErr = _validateStopsList();
      if (stopsErr != null) {
        setState(() => error = stopsErr);
        return;
      }
      if (!formOk) return;
    }

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      setState(() => error = 'Please sign in again.');
      return;
    }

    pendingPayload ??= {
      'name': nameController.text.trim(),
      'stops': parseStops(),
      if (includeEtas)
        'stopOffsets': [
          for (var i = 0; i < draftStops.length; i++)
            i == 0 ? 0 : draftStops[i].offsetMinutes.clamp(0, 2880),
        ],
      'active': true,
      'createdBy': user.uid,
    };

    final payload = pendingPayload!;

    setState(() {
      saving = true;
      error = null;
    });

    try {
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final existing = await transaction.get(routeRef);

        if (existing.exists) {
          final data = existing.data()!;
          final savedStops = List<String>.from(data['stops'] as List);
          final expectedStops = List<String>.from(payload['stops'] as List);

          final sameStops = savedStops.length == expectedStops.length &&
              List.generate(
                savedStops.length,
                (index) => savedStops[index] == expectedStops[index],
              ).every((matches) => matches);

          if (data['createdBy'] != payload['createdBy'] ||
              data['name'] != payload['name'] ||
              !sameStops) {
            throw StateError('The saved route differs. Return to the list.');
          }

          return;
        }

        transaction.set(routeRef, {
          ...payload,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });

      if (!mounted) return;
      setState(() => saving = false);

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Route saved.')),
      );

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop(true);
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = exception is StateError
            ? exception.message
            : 'Saving could not be confirmed'
                '${exception is FirebaseException ? " (${exception.code})" : ""}. '
                'Press Retry save, or return to the list and refresh. '
                'The form is locked to prevent changing an uncertain save.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final locked = saving || pendingPayload != null;
    final liveStops = [
      for (var i = 0; i < draftStops.length; i++)
        draftStops[i].controller.text.trim().isEmpty
            ? (i == 0
                ? 'Origin stand'
                : i == draftStops.length - 1
                    ? 'Destination stand'
                    : 'Intermediate stand #${i + 1}')
            : draftStops[i].controller.text.trim(),
    ];

    return PopScope(
      canPop: !saving,
      child: CorbelBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const BarTitle('Create bus corridor'),
            actions: [
              if (!locked)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: TextButton.icon(
                    onPressed: quickPasteStops,
                    icon: const Icon(Icons.content_paste_rounded, size: 18),
                    label: const Text('Quick paste'),
                  ),
                ),
            ],
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180),
              child: LayoutBuilder(
                builder: (context, box) {
                  final wide = box.maxWidth >= 900;
                  final pad = wide ? 24.0 : 14.0;

                  final builderForm = Form(
                    key: formKey,
                    child: CorbelGlassPane(
                      padding: const EdgeInsets.all(22),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Create one direction at a time. Make a separate '
                            'corridor for the return trip.',
                            style: TextStyle(
                              fontSize: 13,
                              color: AnrColors.muted,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 18),
                          TextFormField(
                            controller: nameController,
                            enabled: !locked,
                            maxLength: 100,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Corridor name',
                              hintText: 'e.g. A1 · Eravur → Colombo (Night)',
                              prefixIcon: Icon(Icons.route_rounded),
                            ),
                            validator: (value) {
                              final name = (value ?? '').trim();
                              if (name.isEmpty || name.length > 100) {
                                return 'Enter a name of 1–100 characters';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  'Stops in travel order',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: AnrColors.navy,
                                  ),
                                ),
                              ),
                              Switch.adaptive(
                                value: includeEtas,
                                activeThumbColor: AnrColors.blue,
                                onChanged: locked
                                    ? null
                                    : (v) => setState(() => includeEtas = v),
                              ),
                              const SizedBox(width: 4),
                              const Text(
                                'Set ETAs now',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: AnrColors.ocean,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          for (var i = 0; i < draftStops.length; i++)
                            _DraftStopRow(
                              index: i,
                              total: draftStops.length,
                              stop: draftStops[i],
                              enabled: !locked,
                              showEta: includeEtas,
                              onChanged: () => setState(() => error = null),
                              onMoveUp: i > 0 && !locked
                                  ? () => moveStop(i, -1)
                                  : null,
                              onMoveDown:
                                  i < draftStops.length - 1 && !locked
                                      ? () => moveStop(i, 1)
                                      : null,
                              onRemove: draftStops.length > 2 && !locked
                                  ? () => removeStopAt(i)
                                  : null,
                              onOffsetChanged: (mins) => setState(() =>
                                  draftStops[i].offsetMinutes =
                                      mins.clamp(0, 2880)),
                            ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              onPressed:
                                  locked || draftStops.length >= 12
                                      ? null
                                      : addIntermediateStop,
                              icon: const Icon(Icons.add_location_alt_outlined,
                                  size: 18),
                              label: Text(
                                draftStops.length >= 12
                                    ? 'Maximum 12 stands reached'
                                    : 'Add intermediate stand (${draftStops.length}/12)',
                              ),
                            ),
                          ),
                          if (error != null) ...[
                            const SizedBox(height: 16),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AnrColors.downSoft,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                error!,
                                style: const TextStyle(
                                  color: AnrColors.down,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 22),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: AnrColors.blue,
                              foregroundColor: Colors.white,
                              minimumSize: const Size.fromHeight(50),
                            ),
                            onPressed: saving ? null : saveRoute,
                            icon: const Icon(Icons.save_rounded),
                            label: Text(
                              saving
                                  ? 'Saving…'
                                  : pendingPayload != null
                                      ? 'Retry save'
                                      : 'Save corridor',
                            ),
                          ),
                        ],
                      ),
                    ),
                  );

                  final previewCard = Container(
                    padding: const EdgeInsets.all(22),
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
                      border: Border.all(
                          color: const Color(0x5538BDF8), width: 1.2),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'LIVE CORRIDOR PREVIEW',
                          style: TextStyle(
                            color: AnrColors.tileSky,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.2,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          nameController.text.trim().isEmpty
                              ? 'Untitled corridor'
                              : nameController.text.trim(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${liveStops.first} → ${liveStops.last} · ${liveStops.length} stands',
                          style: const TextStyle(
                            color: Color(0xCCFFFFFF),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 18),
                        for (var i = 0; i < liveStops.length; i++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              children: [
                                Container(
                                  width: 24,
                                  height: 24,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: i == 0 || i == liveStops.length - 1
                                        ? const Color(0xFF38BDF8)
                                        : const Color(0x28FFFFFF),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Text(
                                    '${i + 1}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color:
                                          i == 0 || i == liveStops.length - 1
                                              ? AnrColors.navy
                                              : Colors.white,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    liveStops[i],
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (includeEtas)
                                  Text(
                                    _RoutesScreenState.formatDurationBadge(
                                        i == 0
                                            ? 0
                                            : draftStops[i].offsetMinutes),
                                    style: const TextStyle(
                                      color: AnrColors.tileSky,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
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
                            Expanded(flex: 7, child: builderForm),
                            const SizedBox(width: 20),
                            Expanded(flex: 5, child: previewCard),
                          ],
                        )
                      else ...[
                        previewCard,
                        const SizedBox(height: 16),
                        builderForm,
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DraftStopRow extends StatelessWidget {
  const _DraftStopRow({
    required this.index,
    required this.total,
    required this.stop,
    required this.enabled,
    required this.showEta,
    required this.onChanged,
    required this.onOffsetChanged,
    this.onMoveUp,
    this.onMoveDown,
    this.onRemove,
  });

  final int index;
  final int total;
  final _DraftStop stop;
  final bool enabled;
  final bool showEta;
  final VoidCallback onChanged;
  final ValueChanged<int> onOffsetChanged;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final isFirst = index == 0;
    final isLast = index == total - 1;
    final role = isFirst
        ? 'Origin stand'
        : isLast
            ? 'Destination stand'
            : 'Intermediate stand #${index + 1}';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isFirst || isLast ? const Color(0xFFF3F8FF) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isFirst || isLast
              ? const Color(0x381565C0)
              : AnrColors.line,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isFirst
                      ? AnrColors.blue
                      : isLast
                          ? AnrColors.navy
                          : AnrColors.tileSky,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '${index + 1}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color:
                        isFirst || isLast ? Colors.white : AnrColors.navy,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  role,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AnrColors.ocean,
                  ),
                ),
              ),
              if (onMoveUp != null)
                IconButton(
                  tooltip: 'Move up',
                  visualDensity: VisualDensity.compact,
                  onPressed: onMoveUp,
                  icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 19),
                ),
              if (onMoveDown != null)
                IconButton(
                  tooltip: 'Move down',
                  visualDensity: VisualDensity.compact,
                  onPressed: onMoveDown,
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 19),
                ),
              if (onRemove != null)
                IconButton(
                  tooltip: 'Remove stand',
                  visualDensity: VisualDensity.compact,
                  onPressed: onRemove,
                  icon: const Icon(Icons.delete_outline_rounded,
                      size: 18, color: AnrColors.down),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: stop.controller,
            enabled: enabled,
            maxLength: 100,
            inputFormatters: [LengthLimitingTextInputFormatter(100)],
            onChanged: (_) => onChanged(),
            decoration: InputDecoration(
              counterText: '',
              hintText: isFirst
                  ? 'e.g. Eravur Main Stand'
                  : isLast
                      ? 'e.g. Colombo Pettah'
                      : 'e.g. Polonnaruwa Clock Tower',
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 11,
              ),
            ),
          ),
          if (showEta) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  isFirst
                      ? 'Departure baseline'
                      : 'Est. time after departure',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AnrColors.muted,
                  ),
                ),
                if (isFirst)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AnrColors.tileSky,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      '+0 min',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AnrColors.navy,
                      ),
                    ),
                  )
                else
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _TimeBoxStepper(
                        label: 'Hr',
                        value: stop.offsetMinutes ~/ 60,
                        max: 48,
                        enabled: enabled,
                        onChanged: (h) {
                          final m = h == 48 ? 0 : (stop.offsetMinutes % 60);
                          onOffsetChanged(h * 60 + m);
                        },
                      ),
                      const SizedBox(width: 8),
                      _TimeBoxStepper(
                        label: 'Min',
                        value: stop.offsetMinutes % 60,
                        max: 59,
                        enabled: enabled && (stop.offsetMinutes ~/ 60) < 48,
                        onChanged: (m) => onOffsetChanged(
                          (stop.offsetMinutes ~/ 60) * 60 + m,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
