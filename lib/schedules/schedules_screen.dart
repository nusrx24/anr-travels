import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import '../common/anr_theme.dart';
import '../common/app_environment.dart';
import '../common/format.dart';
import '../common/server.dart';
import '../reports/report_models.dart';
import '../staff/staff_access.dart';
import 'schedule_models.dart';

/// Recurring service schedules (`service_templates`) and duplicate-free trip
/// draft generation (`generateTripsFromSchedule`).
class SchedulesScreen extends StatefulWidget {
  const SchedulesScreen({super.key});

  @override
  State<SchedulesScreen> createState() => _SchedulesScreenState();
}

class _SchedulesScreenState extends State<SchedulesScreen> {
  bool loading = true;
  bool busy = false;
  String? error;
  List<ScheduleTemplate> templates = [];
  Map<String, Map<String, dynamic>> buses = {};
  Map<String, Map<String, dynamic>> routes = {};

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final db = FirebaseFirestore.instance;
      const server = GetOptions(source: Source.server);
      final results = await Future.wait([
        db.collection('service_templates').orderBy('name').get(server),
        db.collection('buses').orderBy('registration').get(server),
        db.collection('routes').orderBy('name').get(server),
      ]);
      final loaded =
          results[0].docs
              .where((d) => belongsHere(d.data()['testOnly']))
              .map((d) => ScheduleTemplate.fromMap(d.id, d.data()))
              .toList()
            ..sort((a, b) {
              if (a.active != b.active) return a.active ? -1 : 1;
              return a.name.toLowerCase().compareTo(b.name.toLowerCase());
            });
      final loadedBuses = {for (final d in results[1].docs) d.id: d.data()};
      final loadedRoutes = {
        for (final d in results[2].docs)
          if (d.data()['active'] == true) d.id: d.data(),
      };
      if (!mounted) return;
      setState(() {
        templates = loaded;
        buses = loadedBuses;
        routes = loadedRoutes;
      });
    } on FirebaseException catch (e) {
      if (!mounted) return;
      setState(() => error = 'Could not load schedules (${e.code}).');
    } catch (_) {
      if (!mounted) return;
      setState(() => error = 'Could not load schedules. Please retry.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> openEditor([ScheduleTemplate? existing]) async {
    if (buses.isEmpty || routes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add at least one bus and one active route first.'),
        ),
      );
      return;
    }
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _ScheduleEditorScreen(
          existing: existing,
          buses: buses,
          routes: routes,
        ),
      ),
    );
    if (saved == true && mounted) await load();
  }

  Future<void> toggleActive(ScheduleTemplate tpl) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await serverAction(
        'toggleScheduleTemplate',
      ).call({'templateId': tpl.id, 'active': !tpl.active});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tpl.active
                ? '${tpl.name} deactivated. Existing trips are unchanged.'
                : '${tpl.name} activated.',
          ),
        ),
      );
      await load();
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message ?? 'Could not update schedule (${e.code}).'),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update schedule. Try again.')),
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> generateTrips(ScheduleTemplate tpl) async {
    final slNow = toSriLanka(DateTime.now());
    final todayUtc = DateTime.utc(slNow.year, slNow.month, slNow.day);
    final range = await showDialog<({DateTime from, DateTime to})>(
      context: context,
      builder: (_) => _GenerateTripsDialog(template: tpl, todayUtc: todayUtc),
    );
    if (range == null || !mounted) return;
    setState(() => busy = true);
    try {
      final res = await serverAction('generateTripsFromSchedule').call({
        'templateId': tpl.id,
        'fromDay': dayKey(range.from),
        'toDay': dayKey(range.to),
      });
      final data = Map<String, dynamic>.from(res.data as Map);
      final created = (data['created'] as num?)?.toInt() ?? 0;
      final skipped = (data['skippedExisting'] as num?)?.toInt() ?? 0;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          content: Text(
            created == 0 && skipped == 0
                ? 'No future matching dates found in that range.'
                : 'Created $created trip ${created == 1 ? 'draft' : 'drafts'}'
                      '${skipped > 0 ? ' ($skipped already existed)' : ''}. '
                      'Review and open them in the Trips tab.',
          ),
        ),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message ?? 'Could not generate trips (${e.code}).'),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not generate trips. Try again.')),
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canManage = StaffAccess.of(context).can(StaffAccess.manageFleet);
    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const BarTitle('Schedules'),
          actions: [
            IconButton(
              onPressed: loading || busy ? null : load,
              tooltip: 'Refresh schedules',
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        floatingActionButton: canManage
            ? FloatingActionButton.extended(
                backgroundColor: AnrColors.ocean,
                foregroundColor: Colors.white,
                onPressed: loading || busy || error != null
                    ? null
                    : () => openEditor(),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add schedule'),
              )
            : null,
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: CorbelGlassPane(
                    color: AnrColors.downSoft,
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AnrColors.down,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 14),
                        FilledButton(
                          onPressed: load,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            : templates.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: CorbelGlassPane(
                      padding: const EdgeInsets.all(26),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 64,
                            height: 64,
                            decoration: const BoxDecoration(
                              color: AnrColors.tileSky,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.calendar_month_outlined,
                              size: 32,
                              color: AnrColors.ocean,
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'No recurring schedules yet',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: AnrColors.navy,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Create a schedule template for daily or weekly '
                            'services, then generate trip drafts without '
                            'duplicates. Editing a schedule never alters '
                            'existing trips or bookings.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AnrColors.muted),
                          ),
                          if (canManage) ...[
                            const SizedBox(height: 20),
                            FilledButton.icon(
                              onPressed: () => openEditor(),
                              style: FilledButton.styleFrom(
                                backgroundColor: AnrColors.blue,
                                foregroundColor: Colors.white,
                              ),
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('Add first schedule'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              )
            : RefreshIndicator(
                onRefresh: load,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 840),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 96),
                      children: [
                        const CorbelGlassPane(
                          padding: EdgeInsets.all(14),
                          child: Text(
                            'Schedules create dated trip drafts for matching '
                            'Sri Lankan days without duplicates. Existing '
                            'trips and bookings are never modified when a '
                            'schedule is edited or deactivated.',
                            style: TextStyle(
                              color: AnrColors.muted,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        for (final tpl in templates)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _ScheduleCard(
                              template: tpl,
                              canManage: canManage && !busy,
                              onEdit: () => openEditor(tpl),
                              onToggle: () => toggleActive(tpl),
                              onGenerate: () => generateTrips(tpl),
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

class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({
    required this.template,
    required this.canManage,
    required this.onEdit,
    required this.onToggle,
    required this.onGenerate,
  });

  final ScheduleTemplate template;
  final bool canManage;
  final VoidCallback onEdit;
  final VoidCallback onToggle;
  final VoidCallback onGenerate;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    template.name,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: AnrColors.navy,
                    ),
                  ),
                ),
                StatusPill(
                  template.active ? 'Active' : 'Inactive',
                  good: template.active,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${template.routeName} · ${template.busRegistration} '
              '(${template.busIsAc ? 'AC' : 'Non-AC'})',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              '${template.daysSummary} · '
              '${template.departureClock} → ${template.arrivalClock} '
              '(${template.durationLabel}, Sri Lankan time)',
              style: const TextStyle(color: AnrColors.muted),
            ),
            const SizedBox(height: 4),
            Text(
              'Default fare: ${formatMoney(template.fareMinor)} per seat',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AnrColors.blue,
              ),
            ),
            if (canManage) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: template.active ? onGenerate : null,
                    icon: const Icon(Icons.auto_awesome_motion_outlined),
                    label: const Text('Generate trips'),
                  ),
                  OutlinedButton.icon(
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit'),
                  ),
                  TextButton(
                    onPressed: onToggle,
                    child: Text(template.active ? 'Deactivate' : 'Activate'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ScheduleEditorScreen extends StatefulWidget {
  const _ScheduleEditorScreen({
    this.existing,
    required this.buses,
    required this.routes,
  });

  final ScheduleTemplate? existing;
  final Map<String, Map<String, dynamic>> buses;
  final Map<String, Map<String, dynamic>> routes;

  @override
  State<_ScheduleEditorScreen> createState() => _ScheduleEditorScreenState();
}

class _ScheduleEditorScreenState extends State<_ScheduleEditorScreen> {
  final formKey = GlobalKey<FormState>();
  late final TextEditingController nameCtrl;
  late final TextEditingController fareCtrl;
  String? routeId;
  String? busId;
  late Set<int> days;
  late TimeOfDay departure;
  late int durationHours;
  late int durationMins;
  bool saving = false;
  String? error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    nameCtrl = TextEditingController(text: e?.name ?? '');
    fareCtrl = TextEditingController(
      text: e == null
          ? ''
          : (e.fareMinor % 100 == 0
                ? '${e.fareMinor ~/ 100}'
                : (e.fareMinor / 100).toStringAsFixed(2)),
    );
    routeId = e != null && widget.routes.containsKey(e.routeId)
        ? e.routeId
        : widget.routes.keys.first;
    busId = e != null && widget.buses.containsKey(e.busId)
        ? e.busId
        : widget.buses.keys.first;
    days = e == null ? {1, 2, 3, 4, 5, 6, 7} : e.daysOfWeek.toSet();
    final depMin = e?.departureMinutes ?? (19 * 60 + 30);
    departure = TimeOfDay(hour: depMin ~/ 60, minute: depMin % 60);
    final dur = e?.durationMinutes ?? (8 * 60);
    durationHours = dur ~/ 60;
    durationMins = (dur % 60 ~/ 15) * 15;
  }

  @override
  void dispose() {
    nameCtrl.dispose();
    fareCtrl.dispose();
    super.dispose();
  }

  int get departureMinutes => departure.hour * 60 + departure.minute;
  int get durationMinutes => durationHours * 60 + durationMins;

  Future<void> pickDeparture() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: departure,
      helpText: 'Departure time (Sri Lankan time)',
    );
    if (picked != null && mounted) setState(() => departure = picked);
  }

  Future<void> save() async {
    if (saving || !formKey.currentState!.validate()) return;
    if (days.isEmpty) {
      setState(() => error = 'Choose at least one operating day.');
      return;
    }
    if (durationMinutes < 15) {
      setState(() => error = 'Duration must be at least 15 minutes.');
      return;
    }
    final fareMinor = parseRupees(fareCtrl.text);
    if (fareMinor == null || fareMinor <= 0 || fareMinor > 100000000) {
      setState(() => error = 'Enter a valid fare in rupees (e.g. 1500).');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await serverAction('saveScheduleTemplate').call({
        if (widget.existing != null) 'templateId': widget.existing!.id,
        'name': nameCtrl.text.trim(),
        'routeId': routeId,
        'busId': busId,
        'daysOfWeek': days.toList()..sort(),
        'departureMinutes': departureMinutes,
        'durationMinutes': durationMinutes,
        'fareMinor': fareMinor,
        'active': widget.existing?.active ?? true,
      });
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() => error = e.message ?? 'Could not save (${e.code}).');
    } catch (_) {
      if (!mounted) return;
      setState(() => error = 'Could not save schedule. Please try again.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final arrivalOffset = (departureMinutes + durationMinutes) ~/ 1440;
    final arrivalClock = formatClockMinutes(departureMinutes + durationMinutes);
    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: BarTitle(
              widget.existing == null ? 'Add schedule' : 'Edit schedule'),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Form(
              key: formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
                children: [
                  CorbelGlassPane(
                    radius: 22,
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                TextFormField(
                  controller: nameCtrl,
                  enabled: !saving,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: 'Schedule name',
                    hintText: 'e.g. Eravur → Colombo Night Express',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) =>
                      (v ?? '').trim().isEmpty ? 'Enter a schedule name' : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: routeId,
                  decoration: const InputDecoration(
                    labelText: 'Route',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final e in widget.routes.entries)
                      DropdownMenuItem(
                        value: e.key,
                        child: Text('${e.value['name']}'),
                      ),
                  ],
                  onChanged: saving ? null : (v) => setState(() => routeId = v),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: busId,
                  decoration: const InputDecoration(
                    labelText: 'Default bus',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final e in widget.buses.entries)
                      DropdownMenuItem(
                        value: e.key,
                        child: Text(
                          '${e.value['registration']} · ${e.value['name']} '
                          '(${e.value['isAc'] == true ? 'AC' : 'Non-AC'})',
                        ),
                      ),
                  ],
                  onChanged: saving ? null : (v) => setState(() => busId = v),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Operating days (Sri Lankan date)',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      label: const Text('Every day'),
                      onPressed: saving
                          ? null
                          : () => setState(() => days = {1, 2, 3, 4, 5, 6, 7}),
                    ),
                    ActionChip(
                      label: const Text('Weekdays'),
                      onPressed: saving
                          ? null
                          : () => setState(() => days = {1, 2, 3, 4, 5}),
                    ),
                    ActionChip(
                      label: const Text('Weekends'),
                      onPressed: saving
                          ? null
                          : () => setState(() => days = {6, 7}),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final d in [1, 2, 3, 4, 5, 6, 7])
                      FilterChip(
                        label: Text(weekdayShortNames[d]!),
                        selected: days.contains(d),
                        onSelected: saving
                            ? null
                            : (on) => setState(() {
                                if (on) {
                                  days.add(d);
                                } else {
                                  days.remove(d);
                                }
                              }),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Departure time (Sri Lankan time)'),
                  subtitle: Text(
                    '${formatClockMinutes(departureMinutes)} · '
                    'Arrives $arrivalClock'
                    '${arrivalOffset > 0 ? ' (+${arrivalOffset}d overnight)' : ''}',
                  ),
                  trailing: OutlinedButton.icon(
                    onPressed: saving ? null : pickDeparture,
                    icon: const Icon(Icons.schedule),
                    label: const Text('Change'),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        initialValue: durationHours,
                        decoration: const InputDecoration(
                          labelText: 'Duration (hours)',
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (var h = 0; h <= 24; h++)
                            DropdownMenuItem(value: h, child: Text('$h h')),
                        ],
                        onChanged: saving
                            ? null
                            : (v) => setState(() => durationHours = v ?? 0),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        initialValue: durationMins,
                        decoration: const InputDecoration(
                          labelText: 'Minutes',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(value: 0, child: Text('00 m')),
                          DropdownMenuItem(value: 15, child: Text('15 m')),
                          DropdownMenuItem(value: 30, child: Text('30 m')),
                          DropdownMenuItem(value: 45, child: Text('45 m')),
                        ],
                        onChanged: saving
                            ? null
                            : (v) => setState(() => durationMins = v ?? 0),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: fareCtrl,
                  enabled: !saving,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Default fare per seat (Rs.)',
                    hintText: 'e.g. 1500',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) {
                    final m = parseRupees(v ?? '');
                    return m == null || m <= 0 || m > 100000000
                        ? 'Enter a valid fare in rupees'
                        : null;
                  },
                ),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AnrColors.ocean,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: saving ? null : save,
                  icon: const Icon(Icons.save_outlined),
                  label: Text(saving ? 'Saving…' : 'Save schedule'),
                ),
                      ],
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

class _GenerateTripsDialog extends StatefulWidget {
  const _GenerateTripsDialog({required this.template, required this.todayUtc});

  final ScheduleTemplate template;
  final DateTime todayUtc;

  @override
  State<_GenerateTripsDialog> createState() => _GenerateTripsDialogState();
}

class _GenerateTripsDialogState extends State<_GenerateTripsDialog> {
  late DateTime from;
  late DateTime to;

  @override
  void initState() {
    super.initState();
    from = widget.todayUtc;
    to = widget.todayUtc.add(const Duration(days: 6));
  }

  Future<void> pickDate(bool isFrom) async {
    final initial = isFrom ? from : to;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: widget.todayUtc,
      lastDate: widget.todayUtc.add(const Duration(days: 180)),
    );
    if (picked == null || !mounted) return;
    final utc = DateTime.utc(picked.year, picked.month, picked.day);
    setState(() {
      if (isFrom) {
        from = utc;
        if (to.isBefore(from)) to = from;
      } else {
        to = utc;
        if (from.isAfter(to)) from = to;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final span = to.difference(from).inDays + 1;
    final validSpan = span >= 1 && span <= 31;
    return AlertDialog(
      title: Text('Generate trips · ${widget.template.name}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Creates trip drafts for matching days (${widget.template.daysSummary}) '
              'at ${widget.template.departureClock} Sri Lankan time. '
              'Dates that already have a draft or opened trip are skipped.',
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ActionChip(
                  label: const Text('Next 7 days'),
                  onPressed: () => setState(() {
                    from = widget.todayUtc;
                    to = widget.todayUtc.add(const Duration(days: 6));
                  }),
                ),
                ActionChip(
                  label: const Text('Next 14 days'),
                  onPressed: () => setState(() {
                    from = widget.todayUtc;
                    to = widget.todayUtc.add(const Duration(days: 13));
                  }),
                ),
                ActionChip(
                  label: const Text('Next 30 days'),
                  onPressed: () => setState(() {
                    from = widget.todayUtc;
                    to = widget.todayUtc.add(const Duration(days: 29));
                  }),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => pickDate(true),
                    child: Text('From ${dayLabel(dayKey(from))}'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => pickDate(false),
                    child: Text('To ${dayLabel(dayKey(to))}'),
                  ),
                ),
              ],
            ),
            if (!validSpan) ...[
              const SizedBox(height: 8),
              Text(
                'Choose a range of at most 31 days.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: validSpan
              ? () => Navigator.of(context).pop((from: from, to: to))
              : null,
          child: const Text('Generate drafts'),
        ),
      ],
    );
  }
}
