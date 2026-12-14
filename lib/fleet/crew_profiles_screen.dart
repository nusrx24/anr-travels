import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import '../common/anr_theme.dart';
import '../common/app_environment.dart';
import '../common/format.dart';
import '../common/server.dart';
import '../staff/staff_access.dart';


/// Reusable Driver or Conductor profile stored in `crew_members/{id}`.
class CrewProfile {
  const CrewProfile({
    required this.id,
    required this.name,
    required this.role,
    required this.phone,
    required this.defaultTripWageMinor,
    required this.licenseNo,
    required this.notes,
    required this.active,
  });

  final String id;
  final String name;
  final String role; // "driver" | "conductor"
  final String phone;
  final int defaultTripWageMinor;
  final String licenseNo;
  final String notes;
  final bool active;

  bool get isDriver => role == 'driver';
  String get roleLabel => isDriver ? 'Driver' : 'Conductor';
  String get displayPhone =>
      phone.trim().isEmpty ? '' : formatLocalSriLankanPhone(phone);

  factory CrewProfile.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return CrewProfile(
      id: doc.id,
      name: '${d['name'] ?? ''}'.trim(),
      role: d['role'] == 'conductor' ? 'conductor' : 'driver',
      phone: '${d['phone'] ?? ''}'.trim(),
      defaultTripWageMinor: (d['defaultTripWageMinor'] as num?)?.toInt() ?? 0,
      licenseNo: '${d['licenseNo'] ?? ''}'.trim(),
      notes: '${d['notes'] ?? ''}'.trim(),
      active: d['active'] != false,
    );
  }
}

/// Directory of ANR Drivers & Conductors with per-person attendance & pay log.
class CrewProfilesScreen extends StatefulWidget {
  const CrewProfilesScreen({super.key});

  @override
  State<CrewProfilesScreen> createState() => _CrewProfilesScreenState();
}

class _CrewProfilesScreenState extends State<CrewProfilesScreen> {
  final db = FirebaseFirestore.instance;
  final searchCtrl = TextEditingController();
  List<CrewProfile> profiles = [];
  bool loading = true;
  String? error;
  String roleFilter = 'all'; // all | driver | conductor
  bool showInactive = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    searchCtrl.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final snap = await db
          .collection('crew_members')
          .get(const GetOptions(source: Source.server));
      final list = snap.docs
          .where((d) => belongsHere(d.data()['testOnly']))
          .map(CrewProfile.fromDoc)
          .toList()
        ..sort((a, b) {
          if (a.active != b.active) return a.active ? -1 : 1;
          if (a.role != b.role) return a.role.compareTo(b.role);
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
      if (!mounted) return;
      setState(() {
        profiles = list;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = 'Could not load drivers and conductors. ($e)';
      });
    }
  }

  Future<void> _openEditor({CrewProfile? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CrewProfileDialog(existing: existing),
    );
    if (saved == true && mounted) {
      await load();
    }
  }

  Future<void> _openHistory(CrewProfile member) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AnrColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _CrewAttendanceHistorySheet(member: member),
    );
  }

  @override
  Widget build(BuildContext context) {
    final access = StaffAccess.of(context);
    final canManage = access.can(StaffAccess.manageFleet);
    final query = searchCtrl.text.trim().toLowerCase();
    final filtered = profiles.where((p) {
      if (!showInactive && !p.active) return false;
      if (roleFilter != 'all' && p.role != roleFilter) return false;
      if (query.isEmpty) return true;
      return p.name.toLowerCase().contains(query) ||
          p.phone.toLowerCase().contains(query) ||
          p.displayPhone.toLowerCase().contains(query) ||
          p.licenseNo.toLowerCase().contains(query);
    }).toList();

    final driversCount = profiles.where((p) => p.active && p.isDriver).length;
    final conductorsCount =
        profiles.where((p) => p.active && !p.isDriver).length;

    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const BarTitle('Drivers & Conductors'),
          actions: [
            IconButton(
              onPressed: loading ? null : load,
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'Refresh',
            ),
          ],
        ),
        floatingActionButton: canManage
            ? FloatingActionButton.extended(
                onPressed: () => _openEditor(),
                icon: const Icon(Icons.person_add_alt_1_rounded),
                label: const Text('Add crew'),
              )
            : null,
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 96),
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _summaryChip(
                      Icons.drive_eta_rounded,
                      '$driversCount Active Drivers',
                      AnrColors.ocean,
                      AnrColors.tileSky,
                    ),
                    _summaryChip(
                      Icons.badge_outlined,
                      '$conductorsCount Active Conductors',
                      AnrColors.blue,
                      AnrColors.tileMist,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Search name, phone, or license…',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: searchCtrl.text.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              searchCtrl.clear();
                              setState(() {});
                            },
                            icon: const Icon(Icons.close_rounded),
                          )
                        : null,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final (id, label) in const [
                      ('all', 'All'),
                      ('driver', 'Drivers'),
                      ('conductor', 'Conductors'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: roleFilter == id,
                        onSelected: (_) => setState(() => roleFilter = id),
                      ),
                    FilterChip(
                      label: const Text('Show inactive'),
                      selected: showInactive,
                      onSelected: (v) => setState(() => showInactive = v),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (loading)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (error != null)
                  CorbelGlassPane(
                    color: AnrColors.downSoft,
                    padding: const EdgeInsets.all(14),
                    child: Text(error!,
                        style: const TextStyle(color: AnrColors.down)),
                  )
                else if (filtered.isEmpty)
                  CorbelGlassPane(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        const Icon(Icons.groups_outlined,
                            size: 42, color: AnrColors.muted),
                        const SizedBox(height: 8),
                        const Text(
                          'No drivers or conductors found',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Add your bus drivers and conductors here to track '
                          'per-trip attendance and trip wages.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AnrColors.muted),
                        ),
                        if (canManage) ...[
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: () => _openEditor(),
                            icon: const Icon(Icons.person_add_alt_1_rounded),
                            label: const Text('Add Driver / Conductor'),
                          ),
                        ],
                      ],
                    ),
                  )
                else
                  for (final m in filtered)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: CorbelGlassPane(
                        padding: EdgeInsets.zero,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () => _openHistory(m),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: m.isDriver
                                        ? AnrColors.ocean
                                        : AnrColors.blue,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Icon(
                                    m.isDriver
                                        ? Icons.drive_eta_rounded
                                        : Icons.badge_outlined,
                                    color: Colors.white,
                                    size: 22,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            m.name,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 15.5,
                                              color: AnrColors.ink,
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: m.isDriver
                                                  ? AnrColors.tileSky
                                                  : AnrColors.tileMist,
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              m.roleLabel,
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: AnrColors.navy,
                                              ),
                                            ),
                                          ),
                                          if (!m.active)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: AnrColors.downSoft,
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                              ),
                                              child: const Text(
                                                'Inactive',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: AnrColors.down,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        [
                                          if (m.displayPhone.isNotEmpty)
                                            m.displayPhone,
                                          if (m.licenseNo.isNotEmpty)
                                            'License: ${m.licenseNo}',
                                        ].join(' · ').isEmpty
                                            ? 'No phone recorded'
                                            : [
                                                if (m.displayPhone.isNotEmpty)
                                                  m.displayPhone,
                                                if (m.licenseNo.isNotEmpty)
                                                  'License: ${m.licenseNo}',
                                              ].join(' · '),
                                        style: const TextStyle(
                                          color: AnrColors.muted,
                                          fontSize: 13,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        m.defaultTripWageMinor > 0
                                            ? 'Default pay: ${formatMoney(m.defaultTripWageMinor)} / trip · Tap for attendance & pay log'
                                            : 'Tap for attendance & pay log',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: AnrColors.ocean,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (canManage)
                                  IconButton(
                                    onPressed: () => _openEditor(existing: m),
                                    icon: const Icon(Icons.edit_outlined),
                                    tooltip: 'Edit profile',
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _summaryChip(IconData icon, String text, Color fg, Color bg) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: fg),
            const SizedBox(width: 6),
            Text(
              text,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13,
                color: fg,
              ),
            ),
          ],
        ),
      );
}

class _CrewProfileDialog extends StatefulWidget {
  const _CrewProfileDialog({this.existing});
  final CrewProfile? existing;

  @override
  State<_CrewProfileDialog> createState() => _CrewProfileDialogState();
}

class _CrewProfileDialogState extends State<_CrewProfileDialog> {
  late final TextEditingController nameCtrl;
  late final TextEditingController phoneCtrl;
  late final TextEditingController wageCtrl;
  late final TextEditingController licenseCtrl;
  late final TextEditingController notesCtrl;
  late String role;
  late bool active;
  bool saving = false;
  // Same request ID until the server answers clearly (safe to retry).
  final request = RetrySafeRequest();
  String? error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    nameCtrl = TextEditingController(text: e?.name ?? '');
    phoneCtrl = TextEditingController(text: e?.displayPhone ?? '');
    wageCtrl = TextEditingController(
      text: e != null && e.defaultTripWageMinor > 0
          ? (e.defaultTripWageMinor / 100).toStringAsFixed(2)
          : '',
    );
    licenseCtrl = TextEditingController(text: e?.licenseNo ?? '');
    notesCtrl = TextEditingController(text: e?.notes ?? '');
    role = e?.role ?? 'driver';
    active = e?.active ?? true;
  }

  @override
  void dispose() {
    nameCtrl.dispose();
    phoneCtrl.dispose();
    wageCtrl.dispose();
    licenseCtrl.dispose();
    notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (saving) return;
    final name = nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => error = 'Enter a name.');
      return;
    }
    int wageMinor = 0;
    if (wageCtrl.text.trim().isNotEmpty) {
      final parsed = parseRupees(wageCtrl.text);
      if (parsed == null || parsed < 0) {
        setState(() => error = 'Enter a valid rupee amount (e.g. 3000).');
        return;
      }
      wageMinor = parsed;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await serverAction('saveCrewMember').call({
        if (widget.existing != null) 'crewId': widget.existing!.id,
        'requestId': request.id,
        'name': name,
        'role': role,
        'phone': phoneCtrl.text.trim(),
        'defaultTripWageMinor': wageMinor,
        'licenseNo': licenseCtrl.text.trim(),
        'notes': notesCtrl.text.trim(),
        'active': active,
      });
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = request.failed(e);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = RetrySafeRequest.unknownOutcome;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null
          ? 'Add Driver / Conductor'
          : 'Edit ${widget.existing!.name}'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: 'driver',
                    icon: Icon(Icons.drive_eta_rounded, size: 16),
                    label: Text('Driver'),
                  ),
                  ButtonSegment(
                    value: 'conductor',
                    icon: Icon(Icons.badge_outlined, size: 16),
                    label: Text('Conductor'),
                  ),
                ],
                selected: {role},
                onSelectionChanged: saving
                    ? null
                    : (s) => setState(() => role = s.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameCtrl,
                enabled: !saving,
                maxLength: 100,
                decoration: const InputDecoration(
                  labelText: 'Full name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: phoneCtrl,
                enabled: !saving,
                keyboardType: TextInputType.phone,
                maxLength: 20,
                decoration: const InputDecoration(
                  labelText: 'Phone number',
                  hintText: '0771234567',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: wageCtrl,
                enabled: !saving,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Default pay per trip (Rs., optional)',
                  hintText: 'e.g. 3000',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              if (role == 'driver') ...[
                TextField(
                  controller: licenseCtrl,
                  enabled: !saving,
                  maxLength: 40,
                  decoration: const InputDecoration(
                    labelText: 'Driving license no. (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 6),
              ],
              TextField(
                controller: notesCtrl,
                enabled: !saving,
                maxLength: 300,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Staff notes (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              if (widget.existing != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: active,
                  onChanged: saving ? null : (v) => setState(() => active = v),
                  title: const Text('Active profile'),
                  subtitle: const Text('Inactive profiles stay in past history'),
                ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: saving ? null : _save,
          child: Text(saving ? 'Saving…' : 'Save profile'),
        ),
      ],
    );
  }
}

class _CrewAttendanceHistorySheet extends StatefulWidget {
  const _CrewAttendanceHistorySheet({required this.member});
  final CrewProfile member;

  @override
  State<_CrewAttendanceHistorySheet> createState() =>
      _CrewAttendanceHistorySheetState();
}

class _CrewAttendanceHistorySheetState
    extends State<_CrewAttendanceHistorySheet> {
  List<Map<String, dynamic>> entries = [];
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final snap = await FirebaseFirestore.instance
          .collectionGroup('crew_attendance')
          .where('crewMemberId', isEqualTo: widget.member.id)
          .orderBy('recordedAt', descending: true)
          .limit(50)
          .get(const GetOptions(source: Source.server));
      if (!mounted) return;
      setState(() {
        entries = snap.docs
            .map((d) => d.data())
            .where((d) => belongsHere(d['testOnly']))
            .toList();
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = 'Could not load attendance history. ($e)';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final present = entries.where((e) => e['status'] == 'present').length;
    final sub = entries.where((e) => e['status'] == 'substitute').length;
    final absent = entries.where((e) => e['status'] == 'absent').length;
    final totalSpend = entries.fold<int>(
        0, (s, e) => s + ((e['totalMinor'] as num?)?.toInt() ?? 0));
    final paidTotal = entries
        .where((e) => e['paid'] == true)
        .fold<int>(0, (s, e) => s + ((e['totalMinor'] as num?)?.toInt() ?? 0));

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      builder: (context, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
        children: [
          Text(
            widget.member.name,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: AnrColors.navy,
            ),
          ),
          Text(
            '${widget.member.roleLabel}'
            '${widget.member.displayPhone.isNotEmpty ? ' · ${widget.member.displayPhone}' : ''}',
            style: const TextStyle(color: AnrColors.muted),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _stat('Present', '$present', AnrColors.upSoft, AnrColors.up),
              _stat('Substitute', '$sub', AnrColors.tileMist, AnrColors.ocean),
              _stat('Absent', '$absent', AnrColors.downSoft, AnrColors.down),
              _stat('Total Pay', formatMoney(totalSpend), AnrColors.tileSky,
                  AnrColors.navy),
              _stat('Paid', formatMoney(paidTotal), AnrColors.upSoft,
                  AnrColors.up),
            ],
          ),
          const SizedBox(height: 16),
          const Text(
            'Recent trip attendance & payments',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          ),
          const SizedBox(height: 8),
          if (loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (error != null)
            Text(error!, style: const TextStyle(color: AnrColors.down))
          else if (entries.isEmpty)
            const Text(
              'No trip attendance recorded yet. Open any trip → Crew & Profit '
              'to record attendance and wages.',
              style: TextStyle(color: AnrColors.muted),
            )
          else
            for (final e in entries)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text(
                    '${e['routeName'] ?? 'Trip'}'
                    '${(e['busRegistration'] as String?)?.isNotEmpty == true ? ' · ${e['busRegistration']}' : ''}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    '${formatTimestamp(e['departureAt'])} · '
                    '${_statusLabel(e['status'])}'
                    '${e['paid'] == true ? ' · Paid (${e['method'] ?? 'cash'})' : ' · Unpaid'}',
                  ),
                  trailing: Text(
                    formatMoney((e['totalMinor'] as num?)?.toInt() ?? 0),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AnrColors.navy,
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }

  String _statusLabel(Object? s) => switch (s) {
        'present' => 'Present',
        'substitute' => 'Substitute',
        'absent' => 'Absent',
        _ => 'Recorded',
      };

  Widget _stat(String label, String value, Color bg, Color fg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 11, color: fg)),
            Text(
              value,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 14,
                color: fg,
              ),
            ),
          ],
        ),
      );
}

