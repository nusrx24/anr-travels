import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../common/anr_theme.dart';
import '../common/app_environment.dart';
import '../common/format.dart';
import '../common/server.dart';

/// Saved Driver or Conductor profile option from `crew_members` for dropdowns.
class CrewProfileOption {
  const CrewProfileOption({
    required this.id,
    required this.name,
    required this.role,
    required this.phone,
    this.defaultTripWageMinor = 0,
  });

  final String id;
  final String name;
  final String role; // 'driver' | 'conductor'
  final String phone;
  final int defaultTripWageMinor;

  String get displayPhone =>
      phone.trim().isEmpty ? '' : formatLocalSriLankanPhone(phone);

  String get label => displayPhone.isEmpty ? name : '$name · $displayPhone';
}

/// Loads active saved Driver & Conductor profiles from `crew_members`.
/// Returns an empty list safely when offline or in unit/widget tests.
Future<List<CrewProfileOption>> loadActiveCrewProfiles() async {
  try {
    final snap = await FirebaseFirestore.instance
        .collection('crew_members')
        .get(const GetOptions(source: Source.serverAndCache));
    final list = <CrewProfileOption>[];
    for (final doc in snap.docs) {
      final d = doc.data();
      if (!belongsHere(d['testOnly']) || d['active'] == false) continue;
      final name = '${d['name'] ?? ''}'.trim();
      if (name.isEmpty) continue;
      list.add(CrewProfileOption(
        id: doc.id,
        name: name,
        role: d['role'] == 'conductor' ? 'conductor' : 'driver',
        phone: '${d['phone'] ?? ''}'.trim(),
        defaultTripWageMinor: (d['defaultTripWageMinor'] as num?)?.toInt() ?? 0,
      ));
    }
    list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  } catch (_) {
    return const [];
  }
}

/// Driver or conductor contact profile attached to a bus or trip snapshot.
class BusCrewMember {
  const BusCrewMember({this.name = '', this.phone = ''});

  final String name;
  final String phone;

  bool get isEmpty => name.trim().isEmpty && phone.trim().isEmpty;

  String get displayPhone =>
      phone.trim().isEmpty ? '' : formatLocalSriLankanPhone(phone);

  bool matchesQuery(String q) =>
      name.toLowerCase().contains(q) ||
      phone.toLowerCase().contains(q) ||
      displayPhone.toLowerCase().contains(q);

  String summaryOr(String fallback) {
    final p = displayPhone;
    if (name.trim().isEmpty && p.isEmpty) return fallback;
    return [
      if (name.trim().isNotEmpty) name.trim(),
      if (p.isNotEmpty) p,
    ].join(' · ');
  }
}

/// Separate driver and conductor profiles assigned to a bus or opened trip.
class BusCrewAssignment {
  const BusCrewAssignment({
    this.driver = const BusCrewMember(),
    this.conductor = const BusCrewMember(),
  });

  final BusCrewMember driver;
  final BusCrewMember conductor;

  bool get isEmpty => driver.isEmpty && conductor.isEmpty;

  factory BusCrewAssignment.fromMap(Map<dynamic, dynamic>? bus) {
    String readStr(String key) {
      final raw = bus?[key];
      return raw is String ? raw.trim() : '';
    }

    return BusCrewAssignment(
      driver: BusCrewMember(
        name: readStr('driverName'),
        phone: readStr('driverPhone'),
      ),
      conductor: BusCrewMember(
        name: readStr('conductorName'),
        phone: readStr('conductorPhone'),
      ),
    );
  }

  Map<String, String> toPayload() => {
        'driverName': driver.name.trim(),
        'driverPhone': crewPhoneToSave(driver.phone),
        'conductorName': conductor.name.trim(),
        'conductorPhone': crewPhoneToSave(conductor.phone),
      };
}

/// A crew phone as saved: "077 123-4567" becomes "0771234567" (the form
/// accepts spaces and dashes; the database rules and the server do not).
/// Anything else is kept as typed, so it is refused with a clear message.
String crewPhoneToSave(String raw) =>
    normalizeSriLankanPhone(raw.trim()) ?? raw.trim();

/// Compact driver/conductor pill usable on light cards or dark trip banners.
class CrewBadgePill extends StatelessWidget {
  const CrewBadgePill({
    super.key,
    required this.icon,
    required this.role,
    required this.member,
    required this.missingLabel,
    this.warnIfMissingPhone = false,
    this.dark = false,
    this.onTap,
  });

  final IconData icon;
  final String role;
  final BusCrewMember member;
  final String missingLabel;
  final bool warnIfMissingPhone;
  final bool dark;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final phone = member.displayPhone;
    final hasAny = !member.isEmpty;
    final warn = warnIfMissingPhone && phone.isEmpty;
    final summary = !hasAny ? missingLabel : '$role: ${member.summaryOr('')}';

    final Color bg;
    final Color border;
    final Color iconColor;
    final Color textColor;
    if (dark) {
      bg = warn ? const Color(0x33F59E0B) : const Color(0x22FFFFFF);
      border = warn ? const Color(0x66FBBF24) : const Color(0x33FFFFFF);
      iconColor = warn ? const Color(0xFFFDE68A) : AnrColors.tileSky;
      textColor = warn ? const Color(0xFFFEF3C7) : Colors.white;
    } else {
      bg = warn ? AnrColors.warnSoft : AnrColors.tileIce;
      border = warn ? const Color(0x338A5A00) : const Color(0x281565C0);
      iconColor = warn ? AnrColors.warn : AnrColors.ocean;
      textColor = warn ? AnrColors.warn : AnrColors.navy;
    }

    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13.5, color: iconColor),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              summary,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: textColor,
              ),
            ),
          ),
          if (onTap != null && phone.isNotEmpty) ...[
            const SizedBox(width: 4),
            Icon(Icons.copy_rounded, size: 11.5, color: iconColor),
          ],
        ],
      ),
    );

    if (onTap == null || phone.isEmpty) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: content,
      ),
    );
  }
}

/// Copies [phone] and shows a crisp feedback snackbar if non-empty.
Future<void> copyCrewPhoneWithFeedback(
  BuildContext context,
  String role,
  String phone,
) async {
  final display = formatLocalSriLankanPhone(phone);
  if (display.isEmpty) return;
  await Clipboard.setData(ClipboardData(text: display));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('$role phone copied: $display')),
  );
}

/// Shared wrapped driver + conductor status strip for trips, booking & manifest.
class CrewAssignmentRow extends StatelessWidget {
  const CrewAssignmentRow({
    super.key,
    required this.crew,
    this.dark = false,
    this.onEdit,
  });

  final BusCrewAssignment crew;
  final bool dark;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        CrewBadgePill(
          icon: Icons.drive_eta_outlined,
          role: 'Driver',
          member: crew.driver,
          missingLabel: 'No driver assigned',
          dark: dark,
          onTap: crew.driver.phone.isEmpty
              ? null
              : () => copyCrewPhoneWithFeedback(
                    context,
                    'Driver',
                    crew.driver.phone,
                  ),
        ),
        CrewBadgePill(
          icon: Icons.support_agent_rounded,
          role: 'Conductor',
          member: crew.conductor,
          missingLabel: 'No conductor assigned',
          warnIfMissingPhone: true,
          dark: dark,
          onTap: crew.conductor.phone.isEmpty
              ? null
              : () => copyCrewPhoneWithFeedback(
                    context,
                    'Conductor',
                    crew.conductor.phone,
                  ),
        ),
        if (onEdit != null)
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: dark ? AnrColors.tileSky : AnrColors.ocean,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              minimumSize: const Size(0, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined, size: 15),
            label: const Text(
              'Edit crew',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
      ],
    );
  }
}

/// Shared form fields card for separate Driver or Conductor profile entry.
class CrewFormSection extends StatelessWidget {
  const CrewFormSection({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.tint,
    required this.nameLabel,
    required this.nameHint,
    required this.phoneLabel,
    required this.phoneHint,
    required this.nameController,
    required this.phoneController,
    this.savedProfiles = const [],
    this.onChanged,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color tint;
  final String nameLabel;
  final String nameHint;
  final String phoneLabel;
  final String phoneHint;
  final TextEditingController nameController;
  final TextEditingController phoneController;
  final List<CrewProfileOption> savedProfiles;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0x2E1565C0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: AnrColors.ocean),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AnrColors.navy,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AnrColors.muted,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (savedProfiles.isNotEmpty) ...[
            DropdownButtonFormField<String>(
              // Rebuilt when the typed name/phone match another profile, so
              // the selection keeps following the fields.
              key: ValueKey(_matchingProfileId()),
              isExpanded: true,
              initialValue: _matchingProfileId(),
              decoration: InputDecoration(
                labelText: 'Select saved ${title.toLowerCase()}',
                filled: true,
                fillColor: Colors.white,
                prefixIcon: const Icon(Icons.badge_outlined),
              ),
              items: [
                const DropdownMenuItem<String>(
                  value: '',
                  child: Text('Custom / enter manually'),
                ),
                for (final p in savedProfiles)
                  DropdownMenuItem<String>(
                    value: p.id,
                    child: Text(p.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (id) {
                if (id == null || id.isEmpty) return;
                final picked =
                    savedProfiles.where((p) => p.id == id).firstOrNull;
                if (picked == null) return;
                nameController.text = picked.name;
                phoneController.text = picked.displayPhone;
                onChanged?.call();
              },
            ),
            const SizedBox(height: 10),
          ],
          TextFormField(
            controller: nameController,
            maxLength: 100,
            textCapitalization: TextCapitalization.words,
            onChanged: onChanged == null ? null : (_) => onChanged!(),
            decoration: InputDecoration(
              labelText: nameLabel,
              hintText: nameHint,
              filled: true,
              fillColor: Colors.white,
              prefixIcon: const Icon(Icons.person_outline_rounded),
            ),
            validator: (value) {
              if ((value ?? '').trim().length > 100) {
                return 'Use at most 100 characters';
              }
              return null;
            },
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: phoneController,
            maxLength: 20,
            keyboardType: TextInputType.phone,
            onChanged: onChanged == null ? null : (_) => onChanged!(),
            decoration: InputDecoration(
              labelText: phoneLabel,
              hintText: phoneHint,
              filled: true,
              fillColor: Colors.white,
              prefixIcon: const Icon(Icons.phone_outlined),
            ),
            validator: (value) {
              final trimmed = (value ?? '').trim();
              if (trimmed.isEmpty) return null;
              if (normalizeSriLankanPhone(trimmed) == null) {
                return 'Use a valid number: 0771234567 or +94771234567';
              }
              return null;
            },
          ),
        ],
      ),
    );
  }
  String _matchingProfileId() {
    final curName = nameController.text.trim().toLowerCase();
    final curPhone = formatLocalSriLankanPhone(phoneController.text.trim());
    if (curName.isEmpty) return '';
    for (final p in savedProfiles) {
      if (p.name.toLowerCase() == curName &&
          (p.displayPhone.isEmpty ||
              curPhone.isEmpty ||
              p.displayPhone == curPhone)) {
        return p.id;
      }
    }
    return '';
  }
}
///
/// When [saveRemote] is true, calls `updateTripCrew` on the server with
/// an idempotent request ID for [tripId]. Otherwise returns the updated
/// [BusCrewAssignment] directly (used before opening a draft trip).
Future<BusCrewAssignment?> showEditTripCrewDialog(
  BuildContext context, {
  required String tripId,
  required BusCrewAssignment initial,
  required bool saveRemote,
}) {
  return showDialog<BusCrewAssignment>(
    context: context,
    barrierDismissible: !saveRemote,
    builder: (dialogCtx) => _EditTripCrewDialog(
      tripId: tripId,
      initial: initial,
      saveRemote: saveRemote,
    ),
  );
}

class _EditTripCrewDialog extends StatefulWidget {
  const _EditTripCrewDialog({
    required this.tripId,
    required this.initial,
    required this.saveRemote,
  });

  final String tripId;
  final BusCrewAssignment initial;
  final bool saveRemote;

  @override
  State<_EditTripCrewDialog> createState() => _EditTripCrewDialogState();
}

class _EditTripCrewDialogState extends State<_EditTripCrewDialog> {
  final formKey = GlobalKey<FormState>();
  late final driverName = TextEditingController(text: widget.initial.driver.name);
  late final driverPhone =
      TextEditingController(text: widget.initial.driver.displayPhone);
  late final conductorName =
      TextEditingController(text: widget.initial.conductor.name);
  late final conductorPhone =
      TextEditingController(text: widget.initial.conductor.displayPhone);

  String? requestId;
  String? error;
  bool saving = false;
  List<CrewProfileOption> savedProfiles = const [];

  @override
  void initState() {
    super.initState();
    loadActiveCrewProfiles().then((list) {
      if (mounted) setState(() => savedProfiles = list);
    });
  }

  @override
  void dispose() {
    driverName.dispose();
    driverPhone.dispose();
    conductorName.dispose();
    conductorPhone.dispose();
    super.dispose();
  }

  String _normalizedOrEmpty(TextEditingController c) {
    final t = c.text.trim();
    if (t.isEmpty) return '';
    return normalizeSriLankanPhone(t) ?? t;
  }

  Future<void> _save() async {
    if (saving || !formKey.currentState!.validate()) return;
    final next = BusCrewAssignment(
      driver: BusCrewMember(
        name: driverName.text.trim(),
        phone: _normalizedOrEmpty(driverPhone),
      ),
      conductor: BusCrewMember(
        name: conductorName.text.trim(),
        phone: _normalizedOrEmpty(conductorPhone),
      ),
    );
    if (!widget.saveRemote) {
      Navigator.of(context).pop(next);
      return;
    }

    setState(() {
      saving = true;
      error = null;
      requestId ??=
          FirebaseFirestore.instance.collection('activity_logs').doc().id;
    });
    try {
      await serverAction('updateTripCrew').call(<String, dynamic>{
        'tripId': widget.tripId,
        'requestId': requestId,
        ...next.toPayload(),
      });
      if (!mounted) return;
      Navigator.of(context).pop(next);
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() => error = e.message ?? 'Could not save trip crew.');
    } catch (_) {
      if (!mounted) return;
      setState(() => error = 'Could not save trip crew. Try again.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: const Text('Trip driver & conductor'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.saveRemote
                      ? 'Changes here apply to this departure only and do '
                          'not alter the permanent bus profile.'
                      : 'Pre-filled from the bus profile. Adjust only if '
                          'a different driver or conductor covers this departure.',
                  style: const TextStyle(fontSize: 12.5, color: AnrColors.muted),
                ),
                const SizedBox(height: 14),
                CrewFormSection(
                  title: 'Driver profile',
                  subtitle: 'Trip cabin driver for staff & dispatch.',
                  icon: Icons.drive_eta_rounded,
                  tint: AnrColors.tileIce,
                  nameLabel: 'Driver name',
                  nameHint: 'e.g. M. Kamal',
                  phoneLabel: 'Driver phone number',
                  phoneHint: 'e.g. 0771234567',
                  nameController: driverName,
                  phoneController: driverPhone,
                  savedProfiles:
                      savedProfiles.where((p) => p.role == 'driver').toList(),
                  onChanged: () => setState(() {}),
                ),
                const SizedBox(height: 12),
                CrewFormSection(
                  title: 'Conductor profile',
                  subtitle:
                      'Shown on the ticket page and upcoming confirmation SMS.',
                  icon: Icons.support_agent_rounded,
                  tint: AnrColors.tileSky,
                  nameLabel: 'Conductor name',
                  nameHint: 'e.g. A. Jiffry',
                  phoneLabel: 'Conductor number',
                  phoneHint: 'e.g. 0778775252',
                  nameController: conductorName,
                  phoneController: conductorPhone,
                  savedProfiles: savedProfiles
                      .where((p) => p.role == 'conductor')
                      .toList(),
                  onChanged: () => setState(() {}),
                ),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(error!, style: const TextStyle(color: AnrColors.down)),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: saving ? null : _save,
          child: Text(saving ? 'Saving…' : 'Save crew'),
        ),
      ],
    );
  }
}

