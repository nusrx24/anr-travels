import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import '../common/anr_theme.dart';
import '../common/app_environment.dart';
import '../common/format.dart';
import '../common/server.dart';
import '../staff/staff_access.dart';
import 'crew_profiles_screen.dart';

String _newId() => FirebaseFirestore.instance.collection('_').doc().id;

const expenseCategoryLabels = <String, String>{
  'driver_wage': 'Driver wage',
  'conductor_wage': 'Conductor wage',
  'crew_allowance': 'Crew food / batta',
  'fuel': 'Diesel / Fuel',
  'toll': 'Highway toll',
  'stand_fee': 'Stand / terminal fee',
  'repair': 'Maintenance / repair',
  'other': 'Other expense',
};

/// Recorded only through Crew & Attendance (the server refuses them as
/// separate expenses).
const attendanceOnlyCategories = {'driver_wage', 'conductor_wage'};

/// Per-trip Driver/Conductor attendance, trip expenses, and real-time profit.
class TripFinanceScreen extends StatefulWidget {
  const TripFinanceScreen({super.key, required this.tripId});
  final String tripId;

  @override
  State<TripFinanceScreen> createState() => _TripFinanceScreenState();
}

class _TripFinanceScreenState extends State<TripFinanceScreen>
    with SingleTickerProviderStateMixin {
  final db = FirebaseFirestore.instance;
  late final TabController tabs;

  Map<String, dynamic>? trip;
  Map<String, Map<String, dynamic>> attendance = {};
  List<QueryDocumentSnapshot<Map<String, dynamic>>> expenses = [];
  List<CrewProfile> crewProfiles = [];

  int activeValueMinor = 0;
  int receivedMinor = 0;
  int refundedMinor = 0;
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    tabs = TabController(length: 2, vsync: this);
    load();
  }

  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      const src = GetOptions(source: Source.server);
      final tripRef = db.collection('trips').doc(widget.tripId);
      final access = StaffAccess.read(context);
      final results = await Future.wait([
        tripRef.get(src),
        tripRef.collection('crew_attendance').get(src),
        tripRef.collection('expenses').get(src),
        db.collection('crew_members').get(src),
        if (access.can(StaffAccess.viewBookings))
          tripRef.collection('bookings').get(src),
      ]);
      final tripSnap = results[0] as DocumentSnapshot<Map<String, dynamic>>;
      final attSnap = results[1] as QuerySnapshot<Map<String, dynamic>>;
      final expSnap = results[2] as QuerySnapshot<Map<String, dynamic>>;
      final crewSnap = results[3] as QuerySnapshot<Map<String, dynamic>>;
      final bookSnap = results.length > 4
          ? results[4] as QuerySnapshot<Map<String, dynamic>>
          : null;

      int bookedVal = 0;
      int rec = 0;
      int ref = 0;
      if (bookSnap != null) {
        for (final doc in bookSnap.docs) {
          final b = doc.data();
          if (!belongsHere(b['testOnly'])) continue;
          if (b['status'] == 'confirmed') {
            bookedVal += (b['totalMinor'] as num?)?.toInt() ?? 0;
          }
          rec += (b['paidMinor'] as num?)?.toInt() ?? 0;
          ref += (b['refundedMinor'] as num?)?.toInt() ?? 0;
        }
      }

      final expList = expSnap.docs.toList()
        ..sort((a, b) {
          final at = a.data()['recordedAt'] as Timestamp?;
          final bt = b.data()['recordedAt'] as Timestamp?;
          return (bt?.millisecondsSinceEpoch ?? 0)
              .compareTo(at?.millisecondsSinceEpoch ?? 0);
        });

      if (!mounted) return;
      setState(() {
        trip = tripSnap.data();
        attendance = {for (final d in attSnap.docs) d.id: d.data()};
        expenses = expList;
        crewProfiles = crewSnap.docs
            .where((d) => belongsHere(d.data()['testOnly']))
            .map(CrewProfile.fromDoc)
            .where((p) => p.active)
            .toList()
          ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        activeValueMinor = bookedVal;
        receivedMinor = rec;
        refundedMinor = ref;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = 'Could not load trip crew and expenses. ($e)';
      });
    }
  }

  int get netCollectedMinor => receivedMinor - refundedMinor;

  ({
    int driver,
    int conductor,
    int crew,
    int other,
    int total,
  }) get expenseTotals {
    int driver = 0;
    int conductor = 0;
    int crew = 0;
    int other = 0;
    for (final d in expenses) {
      final data = d.data();
      if (data['voided'] == true) continue;
      final amt = (data['amountMinor'] as num?)?.toInt() ?? 0;
      if (amt <= 0) continue;
      final cat = '${data['category'] ?? 'other'}';
      if (cat == 'driver_wage') {
        driver += amt;
        crew += amt;
      } else if (cat == 'conductor_wage') {
        conductor += amt;
        crew += amt;
      } else if (cat == 'crew_allowance') {
        if (data['crewRole'] == 'driver') driver += amt;
        if (data['crewRole'] == 'conductor') conductor += amt;
        crew += amt;
      } else {
        other += amt;
      }
    }
    return (
      driver: driver,
      conductor: conductor,
      crew: crew,
      other: other,
      total: crew + other,
    );
  }

  Future<void> _recordAttendance(String role) async {
    final bus = trip?['bus'] is Map ? trip!['bus'] as Map : const {};
    final existing = attendance[role];
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AttendanceDialog(
        tripId: widget.tripId,
        role: role,
        existing: existing,
        fallbackName: '${bus['${role}Name'] ?? ''}'.trim(),
        fallbackPhone: '${bus['${role}Phone'] ?? ''}'.trim(),
        profiles: crewProfiles.where((p) => p.role == role).toList(),
      ),
    );
    if (saved == true && mounted) await load();
  }

  Future<void> _addExpense() async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AddExpenseDialog(
        tripId: widget.tripId,
        profiles: crewProfiles,
      ),
    );
    if (saved == true && mounted) await load();
  }

  Future<void> _voidExpense(String expenseId, String label) async {
    final ctrl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Void this expense?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$label will stay in history marked as voided and will no '
                'longer count toward trip expenses.'),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              maxLength: 200,
              decoration: const InputDecoration(
                labelText: 'Reason',
                hintText: 'e.g. Entered wrong amount',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (ctrl.text.trim().isNotEmpty) {
                Navigator.pop(ctx, ctrl.text.trim());
              }
            },
            child: const Text('Void expense'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (reason == null || !mounted) return;
    try {
      await serverAction('voidTripExpense').call({
        'tripId': widget.tripId,
        'expenseId': expenseId,
        'requestId': _newId(),
        'reason': reason,
      });
      if (mounted) await load();
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not void expense: ${e.message ?? e.code}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = StaffAccess.of(context);
    final canManage = access.can(StaffAccess.manageFleet);
    final canSeeProfit = access.can(StaffAccess.viewReports);

    final routeName = trip?['route'] is Map
        ? '${(trip!['route'] as Map)['name'] ?? 'Trip'}'
        : 'Trip';
    final busReg = trip?['bus'] is Map
        ? '${(trip!['bus'] as Map)['registration'] ?? ''}'
        : '';
    final totals = expenseTotals;
    final netProfit = netCollectedMinor - totals.total;
    final projectedProfit = activeValueMinor - totals.total;

    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: BarTitle('Crew & Profit · $routeName'),
          actions: [
            IconButton(
              onPressed: loading ? null : load,
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'Refresh',
            ),
          ],
          bottom: TabBar(
            controller: tabs,
            tabs: const [
              Tab(icon: Icon(Icons.fact_check_outlined), text: 'Crew & Attendance'),
              Tab(icon: Icon(Icons.account_balance_wallet_outlined), text: 'Expenses & Profit'),
            ],
          ),
        ),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(error!,
                          style: const TextStyle(color: AnrColors.down)),
                    ),
                  )
                : Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 880),
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                            child: _profitBanner(
                              routeName: routeName,
                              busReg: busReg,
                              canSeeProfit: canSeeProfit,
                              totals: totals,
                              netProfit: netProfit,
                              projectedProfit: projectedProfit,
                            ),
                          ),
                          Expanded(
                            child: TabBarView(
                              controller: tabs,
                              children: [
                                _attendanceTab(canManage),
                                _expensesTab(canManage),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
      ),
    );
  }

  Widget _profitBanner({
    required String routeName,
    required String busReg,
    required bool canSeeProfit,
    required ({int driver, int conductor, int crew, int other, int total}) totals,
    required int netProfit,
    required int projectedProfit,
  }) {
    final positive = netProfit >= 0;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AnrColors.ocean, AnrColors.navy],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                '$routeName${busReg.isNotEmpty ? ' · $busReg' : ''}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
              Text(
                formatTimestamp(trip?['departureAt']),
                style: const TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 14,
            runSpacing: 10,
            children: [
              if (canSeeProfit)
                _metric(
                  'Net Profit (Cash)',
                  formatMoney(netProfit),
                  valueColor: positive
                      ? const Color(0xFF86EFAC)
                      : const Color(0xFFFCA5A5),
                ),
              if (canSeeProfit)
                _metric('Collected', formatMoney(netCollectedMinor)),
              _metric('Crew Spend', formatMoney(totals.crew)),
              _metric('Other Expenses', formatMoney(totals.other)),
              _metric('Total Expenses', formatMoney(totals.total)),
              if (canSeeProfit)
                _metric('Booked Profit (Est.)', formatMoney(projectedProfit)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metric(String label, String value, {Color valueColor = Colors.white}) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              color: valueColor,
              fontWeight: FontWeight.w800,
              fontSize: 15,
            ),
          ),
        ],
      );

  Widget _attendanceTab(bool canManage) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
      children: [
        _crewRoleCard('driver', 'Driver', Icons.drive_eta_rounded, canManage),
        const SizedBox(height: 12),
        _crewRoleCard(
            'conductor', 'Conductor', Icons.badge_outlined, canManage),
      ],
    );
  }

  Widget _crewRoleCard(
      String role, String title, IconData icon, bool canManage) {
    final bus = trip?['bus'] is Map ? trip!['bus'] as Map : const {};
    final att = attendance[role];
    final name = att != null
        ? '${att['name'] ?? ''}'
        : '${bus['${role}Name'] ?? ''}'.trim();
    final phone = att != null
        ? '${att['phone'] ?? ''}'
        : '${bus['${role}Phone'] ?? ''}'.trim();
    final status = att?['status'] as String?;
    final wage = (att?['wageMinor'] as num?)?.toInt() ?? 0;
    final allowance = (att?['allowanceMinor'] as num?)?.toInt() ?? 0;
    final total = (att?['totalMinor'] as num?)?.toInt() ?? 0;
    final paid = att?['paid'] == true;

    final (statusText, statusBg, statusFg) = switch (status) {
      'present' => ('Present', AnrColors.upSoft, AnrColors.up),
      'substitute' => ('Substitute', AnrColors.tileMist, AnrColors.ocean),
      'absent' => ('Absent', AnrColors.downSoft, AnrColors.down),
      _ => ('Not marked', AnrColors.warnSoft, AnrColors.warn),
    };

    return CorbelGlassPane(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: role == 'driver' ? AnrColors.ocean : AnrColors.blue,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AnrColors.muted,
                      ),
                    ),
                    Text(
                      name.isEmpty ? 'Not assigned' : name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AnrColors.ink,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  statusText,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: statusFg,
                  ),
                ),
              ),
            ],
          ),
          if (phone.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Phone: ${formatLocalSriLankanPhone(phone)}',
              style: const TextStyle(color: AnrColors.muted, fontSize: 13),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              Text('Wage: ${formatMoney(wage)}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              Text('Allowance: ${formatMoney(allowance)}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(
                'Total: ${formatMoney(total)} (${paid ? 'Paid' : 'Unpaid'})',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: paid ? AnrColors.up : AnrColors.navy,
                ),
              ),
            ],
          ),
          if (canManage) ...[
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () => _recordAttendance(role),
              icon: const Icon(Icons.fact_check_outlined, size: 18),
              label: Text(att == null
                  ? 'Mark $title attendance & pay'
                  : 'Update $title attendance & pay'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _expensesTab(bool canManage) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
      children: [
        if (canManage)
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: _addExpense,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add trip expense (Fuel, Toll, etc.)'),
            ),
          ),
        const SizedBox(height: 12),
        if (expenses.isEmpty)
          const CorbelGlassPane(
            padding: EdgeInsets.all(20),
            child: Text(
              'No expenses recorded for this trip yet. Mark crew wages on the '
              'Crew & Attendance tab or add diesel, toll, and stand fees here.',
              style: TextStyle(color: AnrColors.muted),
            ),
          )
        else
          for (final doc in expenses) _expenseRow(doc, canManage),
      ],
    );
  }

  Widget _expenseRow(
      QueryDocumentSnapshot<Map<String, dynamic>> doc, bool canManage) {
    final d = doc.data();
    final voided = d['voided'] == true;
    final cat = '${d['category'] ?? 'other'}';
    final label = expenseCategoryLabels[cat] ?? cat;
    final amt = (d['amountMinor'] as num?)?.toInt() ?? 0;
    final note = '${d['note'] ?? ''}'.trim();
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            decoration: voided ? TextDecoration.lineThrough : null,
            color: voided ? AnrColors.muted : AnrColors.ink,
          ),
        ),
        subtitle: Text(
          [
            if (note.isNotEmpty) note,
            '${formatTimestamp(d['recordedAt'])} · ${d['method'] == 'bank' ? 'Bank' : 'Cash'}',
            if (voided) 'Voided: ${d['voidReason'] ?? '—'}',
          ].join('\n'),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              formatMoney(amt),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                decoration: voided ? TextDecoration.lineThrough : null,
                color: voided ? AnrColors.muted : AnrColors.down,
              ),
            ),
            if (canManage && !voided && !doc.id.startsWith('crew_'))
              IconButton(
                onPressed: () => _voidExpense(doc.id, label),
                icon: const Icon(Icons.undo_rounded, size: 19),
                tooltip: 'Void expense',
              ),
          ],
        ),
      ),
    );
  }
}

class _AttendanceDialog extends StatefulWidget {
  const _AttendanceDialog({
    required this.tripId,
    required this.role,
    required this.existing,
    required this.fallbackName,
    required this.fallbackPhone,
    required this.profiles,
  });

  final String tripId;
  final String role;
  final Map<String, dynamic>? existing;
  final String fallbackName;
  final String fallbackPhone;
  final List<CrewProfile> profiles;

  @override
  State<_AttendanceDialog> createState() => _AttendanceDialogState();
}

class _AttendanceDialogState extends State<_AttendanceDialog> {
  late final TextEditingController nameCtrl;
  late final TextEditingController phoneCtrl;
  late final TextEditingController wageCtrl;
  late final TextEditingController allowanceCtrl;
  late final TextEditingController noteCtrl;
  String? selectedCrewId;
  String status = 'present';
  String method = 'cash';
  bool paid = true;
  bool saving = false;
  // Same request ID until the server answers clearly (safe to retry).
  final request = RetrySafeRequest();
  String? error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    selectedCrewId = e?['crewMemberId'] as String?;
    nameCtrl = TextEditingController(
        text: e != null ? '${e['name'] ?? ''}' : widget.fallbackName);
    phoneCtrl = TextEditingController(
        text: e != null ? '${e['phone'] ?? ''}' : widget.fallbackPhone);
    final w = (e?['wageMinor'] as num?)?.toInt() ?? 0;
    final a = (e?['allowanceMinor'] as num?)?.toInt() ?? 0;
    wageCtrl =
        TextEditingController(text: w > 0 ? (w / 100).toStringAsFixed(2) : '');
    allowanceCtrl =
        TextEditingController(text: a > 0 ? (a / 100).toStringAsFixed(2) : '');
    noteCtrl = TextEditingController(text: '${e?['note'] ?? ''}');
    status = '${e?['status'] ?? 'present'}';
    method = e?['method'] == 'bank' ? 'bank' : 'cash';
    paid = e == null ? true : e['paid'] == true;
  }

  @override
  void dispose() {
    nameCtrl.dispose();
    phoneCtrl.dispose();
    wageCtrl.dispose();
    allowanceCtrl.dispose();
    noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (saving) return;
    final name = nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => error = 'Enter the ${widget.role} name.');
      return;
    }
    int wageMinor = 0;
    if (wageCtrl.text.trim().isNotEmpty) {
      final p = parseRupees(wageCtrl.text);
      if (p == null || p < 0) {
        setState(() => error = 'Enter a valid trip wage amount.');
        return;
      }
      wageMinor = p;
    }
    int allowanceMinor = 0;
    if (allowanceCtrl.text.trim().isNotEmpty) {
      final p = parseRupees(allowanceCtrl.text);
      if (p == null || p < 0) {
        setState(() => error = 'Enter a valid food/batta amount.');
        return;
      }
      allowanceMinor = p;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await serverAction('recordTripCrewAttendance').call({
        'tripId': widget.tripId,
        'requestId': request.id,
        'role': widget.role,
        if (selectedCrewId != null) 'crewMemberId': selectedCrewId,
        'name': name,
        'phone': phoneCtrl.text.trim(),
        'status': status,
        'wageMinor': status == 'absent' ? 0 : wageMinor,
        'allowanceMinor': status == 'absent' ? 0 : allowanceMinor,
        'paid': paid,
        'method': method,
        'note': noteCtrl.text.trim(),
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
    final title = widget.role == 'driver' ? 'Driver' : 'Conductor';
    return AlertDialog(
      title: Text('$title attendance & pay'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.profiles.isNotEmpty) ...[
                DropdownButtonFormField<String?>(
                  isExpanded: true,
                  initialValue: widget.profiles
                          .any((p) => p.id == selectedCrewId)
                      ? selectedCrewId
                      : null,
                  decoration: InputDecoration(
                    labelText: 'Pick saved $title profile (optional)',
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('Custom / enter manually'),
                    ),
                    for (final p in widget.profiles)
                      DropdownMenuItem<String?>(
                        value: p.id,
                        child: Text(
                          '${p.name}${p.displayPhone.isNotEmpty ? ' · ${p.displayPhone}' : ''}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: saving
                      ? null
                      : (id) {
                          setState(() {
                            selectedCrewId = id;
                            if (id != null) {
                              final p = widget.profiles
                                  .firstWhere((x) => x.id == id);
                              nameCtrl.text = p.name;
                              phoneCtrl.text = p.displayPhone;
                              if (p.defaultTripWageMinor > 0) {
                                wageCtrl.text = (p.defaultTripWageMinor / 100)
                                    .toStringAsFixed(2);
                              }
                            }
                          });
                        },
                ),
                const SizedBox(height: 10),
              ],
              TextField(
                controller: nameCtrl,
                enabled: !saving,
                maxLength: 100,
                decoration: InputDecoration(
                  labelText: '$title name',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: phoneCtrl,
                enabled: !saving,
                keyboardType: TextInputType.phone,
                maxLength: 20,
                decoration: const InputDecoration(
                  labelText: 'Phone (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'present', label: Text('Present')),
                  ButtonSegment(value: 'substitute', label: Text('Sub')),
                  ButtonSegment(value: 'absent', label: Text('Absent')),
                ],
                selected: {status},
                onSelectionChanged: saving
                    ? null
                    : (s) => setState(() => status = s.first),
              ),
              if (status != 'absent') ...[
                const SizedBox(height: 12),
                TextField(
                  controller: wageCtrl,
                  enabled: !saving,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Trip wage (Rs.)',
                    hintText: 'e.g. 3000',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: allowanceCtrl,
                  enabled: !saving,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Food / batta allowance (Rs., optional)',
                    hintText: 'e.g. 500',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: method,
                  decoration: const InputDecoration(
                    labelText: 'Payment method',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'cash', child: Text('Cash')),
                    DropdownMenuItem(
                        value: 'bank', child: Text('Bank transfer')),
                  ],
                  onChanged:
                      saving ? null : (v) => setState(() => method = v ?? 'cash'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: paid,
                  onChanged: saving ? null : (v) => setState(() => paid = v),
                  title: const Text('Paid already'),
                ),
              ],
              TextField(
                controller: noteCtrl,
                enabled: !saving,
                maxLength: 200,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                  border: OutlineInputBorder(),
                ),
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
          child: Text(saving ? 'Saving…' : 'Save attendance'),
        ),
      ],
    );
  }
}

class _AddExpenseDialog extends StatefulWidget {
  const _AddExpenseDialog({required this.tripId, required this.profiles});
  final String tripId;
  final List<CrewProfile> profiles;

  @override
  State<_AddExpenseDialog> createState() => _AddExpenseDialogState();
}

class _AddExpenseDialogState extends State<_AddExpenseDialog> {
  final amountCtrl = TextEditingController();
  final noteCtrl = TextEditingController();
  String category = 'fuel';
  String method = 'cash';
  bool saving = false;
  // Same request ID until the server answers clearly (safe to retry).
  final request = RetrySafeRequest();
  String? error;

  @override
  void dispose() {
    amountCtrl.dispose();
    noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (saving) return;
    final minor = parseRupees(amountCtrl.text);
    if (minor == null || minor <= 0) {
      setState(() => error = 'Enter a valid rupee amount above zero.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await serverAction('recordTripExpense').call({
        'tripId': widget.tripId,
        'requestId': request.id,
        'category': category,
        'amountMinor': minor,
        'method': method,
        'note': noteCtrl.text.trim(),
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
      title: const Text('Add trip expense'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: category,
                decoration: const InputDecoration(
                  labelText: 'Category',
                  border: OutlineInputBorder(),
                ),
                items: [
                  // Driver and conductor pay is recorded with attendance
                  // only, so it is never counted twice.
                  for (final e in expenseCategoryLabels.entries)
                    if (!attendanceOnlyCategories.contains(e.key))
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: saving
                    ? null
                    : (v) => setState(() => category = v ?? 'fuel'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: amountCtrl,
                enabled: !saving,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Amount (Rs.)',
                  hintText: 'e.g. 12500',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: method,
                decoration: const InputDecoration(
                  labelText: 'Paid by',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'cash', child: Text('Cash')),
                  DropdownMenuItem(value: 'bank', child: Text('Bank transfer')),
                ],
                onChanged:
                    saving ? null : (v) => setState(() => method = v ?? 'cash'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: noteCtrl,
                enabled: !saving,
                maxLength: 200,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                  hintText: 'e.g. 40L diesel at Eravur shed',
                  border: OutlineInputBorder(),
                ),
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
          child: Text(saving ? 'Saving…' : 'Save expense'),
        ),
      ],
    );
  }
}

