import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../common/anr_theme.dart';
import '../common/browser_url.dart';
import '../staff/staff_access.dart';
import 'ticket.dart';

/// Owner-only: company details printed on booking confirmations.
class CompanyScreen extends StatefulWidget {
  const CompanyScreen({super.key});

  @override
  State<CompanyScreen> createState() => _CompanyScreenState();
}

class _CompanyScreenState extends State<CompanyScreen> {
  final ref = FirebaseFirestore.instance.collection('settings').doc('company');
  final name = TextEditingController();
  final phone = TextEditingController();
  final address = TextEditingController();
  final footer = TextEditingController();
  bool loading = true;

  /// Optional logo as an embedded image; empty = text heading only.
  String logo = '';
  bool busy = false;
  String? error;
  String? message;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final c in [name, phone, address, footer]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> load() async {
    try {
      final c = CompanyDetails.fromMap(
          (await ref.get(const GetOptions(source: Source.server))).data());
      name.text = c.businessName;
      phone.text = c.phone;
      address.text = c.address;
      footer.text = c.footer;
      logo = c.logoDataUrl;
    } catch (_) {
      error = 'Could not load the company details.';
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> save() async {
    if (busy) return;
    if (name.text.trim().isEmpty) {
      setState(() => error = 'Enter the business name.');
      return;
    }
    setState(() { busy = true; error = null; message = null; });
    try {
      await ref.set({
        'businessName': name.text.trim(), 'phone': phone.text.trim(),
        'address': address.text.trim(), 'footer': footer.text.trim(),
        if (logo.isNotEmpty) 'logoDataUrl': logo,
        'updatedBy': FirebaseAuth.instance.currentUser!.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      if (mounted) {
        setState(() => message = 'Saved. New confirmations use these '
            'details.');
      }
    } on FirebaseException catch (e) {
      if (mounted) {
        setState(() => error = e.code == 'permission-denied'
            ? 'Only the owner can change these, and each field has a '
                'length limit.'
            : 'Could not save (${e.code}).');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  static const maxLogoBytes = 150000;

  Future<void> chooseLogo() async {
    final picked = await pickImageFile();
    if (picked == null || !mounted) return;
    final ok = const {'image/png', 'image/jpeg', 'image/webp'}
            .contains(picked.type) &&
        picked.size <= maxLogoBytes &&
        CompanyDetails(logoDataUrl: picked.dataUrl).logoBytes != null;
    setState(() {
      message = null;
      if (ok) {
        logo = picked.dataUrl;
        error = null;
      } else {
        error = 'Use a PNG, JPEG or WebP image of at most 150 KB.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final owner = StaffAccess.of(context).isOwner;
    final logoBytes = CompanyDetails(logoDataUrl: logo).logoBytes;
    Widget field(TextEditingController c, String label, int max,
        {String? hint, int lines = 1, IconData? icon}) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: c,
            enabled: owner && !busy,
            maxLength: max,
            maxLines: lines,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: label,
              hintText: hint,
              prefixIcon: icon == null ? null : Icon(icon),
              filled: true,
              fillColor: Colors.white,
            ),
          ),
        );
    final previewName =
        name.text.trim().isEmpty ? 'ANR Travels' : name.text.trim();
    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const BarTitle('Settings · Company details'),
        ),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
                    children: [
                      // Live customer ticket header preview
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
                          border: Border.all(color: const Color(0x4438BDF8)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'CUSTOMER TICKET HEADER PREVIEW',
                              style: TextStyle(
                                color: AnrColors.tileSky,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.1,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                if (logoBytes != null) ...[
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Image.memory(logoBytes,
                                        height: 48,
                                        semanticLabel: 'Current logo'),
                                  ),
                                  const SizedBox(width: 12),
                                ],
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        previewName,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 20,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      if (phone.text.trim().isNotEmpty)
                                        Text(
                                          'Hotlines: ${phone.text.trim()}',
                                          style: const TextStyle(
                                            color: AnrColors.tileSky,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      if (address.text.trim().isNotEmpty)
                                        Text(
                                          address.text.trim(),
                                          style: const TextStyle(
                                            color: Color(0xD4FFFFFF),
                                            fontSize: 12,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      CorbelGlassPane(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              'Shown on customer ticket pages and SMS hotlines. Leave a field empty to omit it.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AnrColors.muted,
                              ),
                            ),
                            const SizedBox(height: 14),
                            field(name, 'Business name', 100,
                                icon: Icons.storefront_outlined),
                            field(phone, 'Hotlines / phone numbers', 120,
                                lines: 2,
                                icon: Icons.call_outlined,
                                hint:
                                    'Shown on tickets & SMS (if conductor is unreachable) — e.g. 0772 373979 / 0777776697'),
                            field(address, 'Address', 200,
                                lines: 2, icon: Icons.location_on_outlined),
                            field(footer, 'Footer text (optional)', 300,
                                lines: 3,
                                icon: Icons.notes_outlined,
                                hint:
                                    'e.g. Please arrive 15 minutes before departure.'),
                            const SizedBox(height: 4),
                            const Text(
                              'Logo (optional)',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: AnrColors.navy,
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'PNG, JPEG or WebP (at most 150 KB). Saved with the details below.',
                              style: TextStyle(
                                fontSize: 12,
                                color: AnrColors.muted,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(spacing: 8, runSpacing: 6, children: [
                              OutlinedButton.icon(
                                onPressed: owner && !busy ? chooseLogo : null,
                                icon: const Icon(Icons.image_outlined),
                                label: Text(logo.isEmpty
                                    ? 'Choose logo image…'
                                    : 'Replace logo…'),
                              ),
                              if (logo.isNotEmpty)
                                TextButton.icon(
                                  onPressed: owner && !busy
                                      ? () => setState(() => logo = '')
                                      : null,
                                  icon: const Icon(Icons.hide_image_outlined),
                                  label: const Text('Remove logo'),
                                ),
                            ]),
                            const SizedBox(height: 16),
                            if (!owner)
                              const Padding(
                                padding: EdgeInsets.only(bottom: 8),
                                child: Text('Only the owner can change these.'),
                              ),
                            FilledButton.icon(
                              onPressed: owner && !busy ? save : null,
                              style: FilledButton.styleFrom(
                                backgroundColor: AnrColors.blue,
                                foregroundColor: Colors.white,
                                minimumSize: const Size.fromHeight(48),
                              ),
                              icon: const Icon(Icons.save_outlined),
                              label: Text(
                                  busy ? 'Saving…' : 'Save company details'),
                            ),
                            if (message != null) ...[
                              const SizedBox(height: 10),
                              Semantics(
                                liveRegion: true,
                                child: Text(
                                  message!,
                                  style: const TextStyle(
                                    color: AnrColors.up,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                            if (error != null) ...[
                              const SizedBox(height: 10),
                              Text(
                                error!,
                                style: const TextStyle(
                                  color: AnrColors.down,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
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
}
