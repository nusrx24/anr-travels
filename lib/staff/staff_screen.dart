import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../common/anr_theme.dart';
import '../common/format.dart';
import 'set_password_screen.dart';
import 'staff_access.dart';
import '../common/server.dart';

HttpsCallable _callable(String name) =>
    serverAction(name);

String _newRequestId() => FirebaseFirestore.instance.collection('_').doc().id;

/// Owner-only: staff list, adding coworkers, and the change history.
class StaffScreen extends StatelessWidget {
  const StaffScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final access = StaffAccess.of(context);
    if (!access.isOwner) {
      return CorbelBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const BarTitle('Staff & Permissions'),
          ),
          body: const Center(child: Text('Only the owner can manage staff.')),
        ),
      );
    }
    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const BarTitle('Staff & Permissions'),
        ),
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: AnrColors.ocean,
          foregroundColor: Colors.white,
          onPressed: () => addCoworker(context),
          icon: const Icon(Icons.person_add_alt_1_rounded),
          label: const Text('Add coworker'),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 100),
              children: [
                const CorbelGlassPane(
                  padding: EdgeInsets.all(14),
                  child: Text(
                    'New coworkers start with no permissions. Choose what each '
                    'person may do. Turning access off blocks them immediately, '
                    'including screens they already have open.',
                    style: TextStyle(
                      color: AnrColors.muted,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: FirebaseFirestore.instance
                      .collection('staff')
                      .snapshots(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      return const CorbelGlassPane(
                        color: AnrColors.downSoft,
                        padding: EdgeInsets.all(14),
                        child: Text('Could not load staff. Refresh.'),
                      );
                    }
                    if (!snap.hasData) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    final docs = snap.data!.docs.toList()
                      ..sort((a, b) => '${a['name'] ?? ''}'
                          .toLowerCase()
                          .compareTo('${b['name'] ?? ''}'.toLowerCase()));
                    return Column(children: [
                      for (final d in docs)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: staffTile(context, d, access),
                        ),
                    ]);
                  },
                ),
                const SizedBox(height: 18),
                const Text(
                  'Staff change history',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AnrColors.navy,
                  ),
                ),
                const SizedBox(height: 8),
                const StaffHistory(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget staffTile(BuildContext context,
      QueryDocumentSnapshot<Map<String, dynamic>> doc, StaffAccess me) {
    final s = StaffAccess.fromProfile(doc.id, doc.data());
    final displayName = s.name.isEmpty ? doc.id : s.name;
    final email = '${doc.data()['email'] ?? ''}';
    final granted = [
      for (final p in StaffAccess.all)
        if (s.can(p.key)) p.label,
    ];
    final isOwnerRole = s.role == 'owner';
    final parts = displayName.trim().split(RegExp(r'\s+'));
    final initials = parts.length >= 2
        ? '${parts.first[0]}${parts.last[0]}'.toUpperCase()
        : displayName.substring(0, displayName.length.clamp(0, 2)).toUpperCase();

    return CorbelGlassPane(
      color: Colors.white,
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(21),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => StaffEditScreen(uid: doc.id)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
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
                      color: isOwnerRole ? AnrColors.navy : AnrColors.tileSky,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Text(
                      initials,
                      style: TextStyle(
                        color: isOwnerRole ? Colors.white : AnrColors.navy,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$displayName${doc.id == me.uid ? ' (You)' : ''}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15.5,
                            color: AnrColors.navy,
                          ),
                        ),
                        if (email.isNotEmpty)
                          Text(
                            email,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AnrColors.muted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: s.active ? AnrColors.upSoft : AnrColors.downSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      isOwnerRole
                          ? 'Owner'
                          : s.active
                              ? 'Active'
                              : 'Access OFF',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: s.active ? AnrColors.up : AnrColors.down,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_right_rounded,
                      color: AnrColors.muted),
                ],
              ),
              if (!isOwnerRole) ...[
                const SizedBox(height: 10),
                if (granted.isEmpty)
                  const Text(
                    'No permissions granted yet — tap to configure',
                    style: TextStyle(
                      fontSize: 12,
                      color: AnrColors.faint,
                      fontStyle: FontStyle.italic,
                    ),
                  )
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final label in granted)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: AnrColors.tileIce,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            label,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AnrColors.ocean,
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> addCoworker(BuildContext context) async {
    final created = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AddCoworkerDialog(),
    );
    if (created == null || !context.mounted) return;
    await showSetupLink(context, created['name'] as String,
        passwordSetupLink(created['setupCode'] as String));
  }
}

/// Shows the one-time password-setup link to the owner.
Future<void> showSetupLink(BuildContext context, String name, String link) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('Setup link for $name'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Give this link to $name privately (for example in a '
                'WhatsApp message to their own number). It opens the ANR '
                '"Set your password" page; then they sign in with their '
                'email. The link works once. Anyone with it can set the '
                'password, so do not post it in a group. No email has been '
                'sent.'),
            const SizedBox(height: 12),
            // Plain text (not a read-only field) so screen readers can read
            // it; "Copy link" copies it exactly.
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(
                    color: Theme.of(dialogContext).colorScheme.outline),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(link),
            ),
          ]),
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: link));
            if (dialogContext.mounted) {
              ScaffoldMessenger.of(dialogContext).showSnackBar(
                  const SnackBar(content: Text('Link copied.')));
            }
          },
          icon: const Icon(Icons.copy),
          label: const Text('Copy link'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}

/// Name + email → `createStaffAccount`. The request ID is kept for the
/// dialog's lifetime, so "Retry" after an unknown result can never create a
/// second account.
class AddCoworkerDialog extends StatefulWidget {
  const AddCoworkerDialog({super.key});

  @override
  State<AddCoworkerDialog> createState() => _AddCoworkerDialogState();
}

class _AddCoworkerDialogState extends State<AddCoworkerDialog> {
  final name = TextEditingController();
  final email = TextEditingController();
  final requestId = _newRequestId();
  bool busy = false;
  bool sent = false;
  String? error;

  @override
  void dispose() {
    name.dispose();
    email.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    if (name.text.trim().isEmpty ||
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email.text.trim())) {
      setState(() => error = 'Enter a name and a valid email address.');
      return;
    }
    setState(() { busy = true; error = null; sent = true; });
    try {
      final result = await _callable('createStaffAccount').call({
        'requestId': requestId, 'name': name.text.trim(),
        'email': email.text.trim(),
      });
      final data = Map<String, dynamic>.from(result.data as Map);
      if (mounted) {
        Navigator.pop(context, {...data, 'name': name.text.trim()});
      }
    } on FirebaseFunctionsException catch (e) {
      final rejected = {'invalid-argument', 'already-exists',
        'permission-denied', 'unauthenticated'}.contains(e.code);
      if (!mounted) return;
      setState(() {
        if (rejected) sent = false;
        error = rejected
            ? '${e.message ?? 'Not created'} (${e.code})'
            : 'Result unknown. Press "Retry" — it cannot create a second '
                'account. (${e.code})';
      });
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Result unknown. Press "Retry" — it cannot '
            'create a second account.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add coworker'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: name, enabled: !busy && !sent, maxLength: 100,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            TextField(
              controller: email, enabled: !busy && !sent,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email'),
            ),
            const SizedBox(height: 8),
            const Text('They start with no permissions. You will get a '
                'one-time link for them to set their own password.'),
            if (error != null) ...[
              const SizedBox(height: 8),
              Semantics(liveRegion: true, child: Text(error!,
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.error))),
            ],
          ]),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: busy ? null : submit,
          child: Text(busy ? 'Creating…' : sent ? 'Retry' : 'Create account'),
        ),
      ],
    );
  }
}

/// One staff member: access switch, role and permissions (owner only).
class StaffEditScreen extends StatefulWidget {
  const StaffEditScreen({super.key, required this.uid});
  final String uid;

  @override
  State<StaffEditScreen> createState() => _StaffEditScreenState();
}

class _StaffEditScreenState extends State<StaffEditScreen> {
  late final ref =
      FirebaseFirestore.instance.collection('staff').doc(widget.uid);
  Map<String, dynamic>? saved;
  int? editingRevision;
  String role = 'coworker';
  bool active = true;
  Map<String, bool> permissions = {};
  bool busy = false;
  String? error;
  String? message;

  /// Request ID of an unconfirmed save; reused by "Retry save".
  String? pendingRequestId;

  void startEditing(Map<String, dynamic> data) {
    final s = StaffAccess.fromProfile(widget.uid, data);
    saved = data;
    editingRevision = (data['revision'] as int?) ?? 0;
    role = s.role;
    active = s.active;
    permissions = {
      for (final p in StaffAccess.all) p.key: s.permissions[p.key] == true,
    };
  }

  bool get changed {
    final s = saved;
    if (s == null) return false;
    final current = StaffAccess.fromProfile(widget.uid, s);
    return role != current.role || active != current.active ||
        StaffAccess.all.any((p) =>
            (current.permissions[p.key] == true) != permissions[p.key]);
  }

  void toggle(String key, bool on) {
    setState(() {
      permissions[key] = on;
      if (on) {
        for (final needed in StaffAccess.requiresOf(key)) {
          permissions[needed] = true;
        }
      } else {
        for (final p in StaffAccess.all) {
          if (p.requires.contains(key)) permissions[p.key] = false;
        }
      }
    });
  }

  Future<void> save() async {
    if (busy) return;
    pendingRequestId ??= _newRequestId();
    setState(() { busy = true; error = null; message = null; });
    try {
      final result = await _callable('updateStaffAccess').call({
        'requestId': pendingRequestId, 'uid': widget.uid, 'role': role,
        'active': active, 'expectedRevision': editingRevision,
        'permissions': permissions,
      });
      final data = Map<String, dynamic>.from(result.data as Map);
      pendingRequestId = null;
      if (!mounted) return;
      setState(() {
        editingRevision = data['revision'] as int?;
        message = data['loginUpdated'] == false
            ? 'Saved. The login could not be updated, but the access change '
                'already applies.'
            : 'Saved.';
      });
    } on FirebaseFunctionsException catch (e) {
      final rejected = {'invalid-argument', 'already-exists',
        'permission-denied', 'unauthenticated', 'not-found',
        'failed-precondition'}.contains(e.code);
      if (rejected) pendingRequestId = null;
      if (mounted) {
        setState(() => error = rejected
            ? 'Not saved: ${e.message ?? e.code} (${e.code})'
            : 'Result unknown. Press "Retry save" to check it safely. '
                '(${e.code})');
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Result unknown. Press "Retry save" to check '
            'it safely.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> newSetupLink(Map<String, dynamic> data) async {
    setState(() { busy = true; error = null; });
    try {
      // A fresh one-time code for the same login; no new account.
      final result = await _callable('issueStaffSetupLink')
          .call({'uid': widget.uid});
      final code = (result.data as Map)['setupCode'] as String;
      if (mounted) {
        await showSetupLink(context, '${data['name']}',
            passwordSetupLink(code));
      }
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        setState(() => error = 'Could not create a new link: '
            '${e.message ?? e.code}');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = StaffAccess.of(context);
    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const BarTitle('Staff access'),
        ),
        body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: ref.snapshots(),
          builder: (context, snap) {
            final data = snap.data?.data();
            if (snap.hasError) {
              return const Center(child: Text('Could not load this person.'));
            }
            if (data == null) {
              return const Center(child: CircularProgressIndicator());
            }
            if (saved == null) startEditing(data);
            final serverRevision = (data['revision'] as int?) ?? 0;
            final changedElsewhere = !busy &&
                pendingRequestId == null &&
                serverRevision != editingRevision;
            final self = widget.uid == me.uid;
            final locked = !me.isOwner || self || busy;
            final colors = Theme.of(context).colorScheme;
            final personName = '${data['name'] ?? widget.uid}';
            final personEmail = '${data['email'] ?? ''}';
            final initials = personName
                .trim()
                .split(RegExp(r'\s+'))
                .where((w) => w.isNotEmpty)
                .take(2)
                .map((w) => w[0].toUpperCase())
                .join();
            final enabledCount = StaffAccess.all
                .where((p) => permissions[p.key] == true)
                .length;

            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
                  children: [
                    // Royal Blue Profile Hero
                    Container(
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [AnrColors.ocean, AnrColors.blue],
                        ),
                        borderRadius: BorderRadius.circular(22),
                        boxShadow: [
                          BoxShadow(
                            color: AnrColors.ocean.withValues(alpha: 0.22),
                            blurRadius: 18,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      padding: const EdgeInsets.all(18),
                      child: Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.18),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.35),
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              initials.isEmpty ? 'ST' : initials,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  personName,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 19,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                if (personEmail.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    personEmail,
                                    style: TextStyle(
                                      color:
                                          Colors.white.withValues(alpha: 0.85),
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              role == 'owner' ? 'Owner' : 'Coworker',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (self)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: CorbelGlassPane(
                          radius: 16,
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              Icon(Icons.lock_outline,
                                  size: 18, color: AnrColors.blue),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Text(
                                  'This is you. You cannot change your own role or '
                                  'access; another owner must do it.',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                    color: AnrColors.ink,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (changedElsewhere)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: CorbelGlassPane(
                          radius: 16,
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'This person was changed elsewhere. Reload before editing.',
                                  style: TextStyle(
                                    color: colors.error,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: () =>
                                    setState(() => startEditing(data)),
                                child: const Text('Reload'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    // Access & Role Card
                    CorbelGlassPane(
                      radius: 20,
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Access enabled',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(active
                                ? 'Can sign in and work'
                                : 'Blocked from all actions'),
                            value: active,
                            onChanged: locked
                                ? null
                                : (v) => setState(() => active = v),
                          ),
                          const Divider(height: 20),
                          const Text(
                            'Account role',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AnrColors.muted,
                            ),
                          ),
                          const SizedBox(height: 8),
                          SegmentedButton<String>(
                            segments: const [
                              ButtonSegment(
                                  value: 'coworker', label: Text('Coworker')),
                              ButtonSegment(
                                  value: 'owner', label: Text('Owner')),
                            ],
                            selected: {role},
                            onSelectionChanged: locked
                                ? null
                                : (s) => setState(() => role = s.first),
                          ),
                          if (role == 'owner') ...[
                            const SizedBox(height: 10),
                            const Text(
                              'Owners can do everything, including managing staff. '
                              'Give this only to people who run the business.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AnrColors.muted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (role != 'owner') ...[
                      const SizedBox(height: 12),
                      CorbelGlassPane(
                        radius: 20,
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    'Permissions',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: AnrColors.ink,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: AnrColors.cyanSoft,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    '$enabledCount of ${StaffAccess.all.length}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AnrColors.ocean,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            for (var i = 0; i < StaffAccess.all.length; i++) ...[
                              if (i > 0)
                                const Divider(height: 1, thickness: 0.6),
                              CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                value: permissions[StaffAccess.all[i].key] ??
                                    false,
                                onChanged: locked
                                    ? null
                                    : (v) => toggle(
                                        StaffAccess.all[i].key, v ?? false),
                                title: Text(
                                  StaffAccess.all[i].label,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 14,
                                  ),
                                ),
                                subtitle: StaffAccess.all[i].requires.isEmpty
                                    ? null
                                    : const Text(
                                        'Also needs: view trips and bookings',
                                        style: TextStyle(fontSize: 12),
                                      ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            const Text(
                              'Cancelling a booking does not include recording '
                              'refunds: a cancellation creates the refund that '
                              'someone with "Record refunds" later records.',
                              style: TextStyle(
                                fontSize: 12,
                                color: AnrColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: AnrColors.ocean,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: locked ||
                                changedElsewhere ||
                                (!changed && pendingRequestId == null)
                            ? null
                            : save,
                        icon: const Icon(Icons.save_outlined),
                        label: Text(busy
                            ? 'Saving…'
                            : pendingRequestId != null
                                ? 'Retry save'
                                : 'Save changes'),
                      ),
                    ),
                    if (!self) ...[
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                          ),
                          onPressed: busy || data['active'] != true
                              ? null
                              : () => newSetupLink(data),
                          icon: const Icon(Icons.link),
                          label: const Text('New password setup link'),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        data['active'] == true
                            ? 'For a lost link or a forgotten password. It does not '
                                'create another account or change permissions.'
                            : 'Turn access on before sending a setup link.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AnrColors.muted,
                        ),
                      ),
                    ],
                    if (message != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDCFCE7),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            message!,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF166534),
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (error != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AnrColors.downSoft,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            error!,
                            style: TextStyle(
                              color: colors.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The latest 50 staff-management changes (owner only).
class StaffHistory extends StatelessWidget {
  const StaffHistory({super.key});

  static String describe(Map<String, dynamic> d) {
    final actor = d['actorName'] ?? 'Owner';
    final target = d['targetName'] ?? d['targetUid'];
    final before = d['before'] is Map ? d['before'] as Map : const {};
    final after = d['after'] is Map ? d['after'] as Map : const {};
    switch (d['action']) {
      case 'staff_created':
        return '$actor added $target (no permissions)';
      case 'staff_disabled':
        return '$actor turned access OFF for $target';
      case 'staff_enabled':
        return '$actor turned access on for $target';
      case 'staff_setup_link_issued':
        return '$actor issued a new password setup link for $target';
    }
    final changes = <String>[
      if (before['role'] != after['role'])
        'role ${before['role']} → ${after['role']}',
    ];
    final b = before['permissions'] is Map ? before['permissions'] as Map
        : const {};
    final a = after['permissions'] is Map ? after['permissions'] as Map
        : const {};
    for (final p in StaffAccess.all) {
      if ((b[p.key] == true) != (a[p.key] == true)) {
        changes.add('${a[p.key] == true ? '+' : '−'} ${p.label}');
      }
    }
    return '$actor changed $target: '
        '${changes.isEmpty ? 'no differences' : changes.join(', ')}';
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('activity_logs')
          .where('category', isEqualTo: 'staff')
          .orderBy('at', descending: true)
          .limit(50)
          .snapshots(),
      builder: (context, snap) {
        if (snap.hasError) {
          return const Text('Could not load the change history.');
        }
        if (!snap.hasData) return const LinearProgressIndicator();
        if (snap.data!.docs.isEmpty) {
          return const Text('No staff changes yet.');
        }
        return Column(children: [
          for (final doc in snap.data!.docs)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(describe(doc.data())),
              subtitle: Text('${formatTimestamp(doc.data()['at'])} '
                  '(Sri Lankan time)'),
            ),
        ]);
      },
    );
  }
}
