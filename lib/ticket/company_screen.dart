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
        {String? hint, int lines = 1}) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(controller: c, enabled: owner && !busy,
              maxLength: max, maxLines: lines,
              decoration: InputDecoration(labelText: label, hintText: hint,
                  border: const OutlineInputBorder())),
        );
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Settings · Company details')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : Center(child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(padding: const EdgeInsets.all(16), children: [
                const Text('Printed on booking confirmations. Leave a field '
                    'empty to keep it off the ticket. Use ANR\'s real '
                    'details only.'),
                const SizedBox(height: 16),
                field(name, 'Business name', 100),
                field(phone, 'Phone number', 40, hint: 'e.g. 065 222 2222'),
                field(address, 'Address', 200, lines: 2),
                field(footer, 'Footer text (optional)', 300, lines: 3,
                    hint: 'e.g. Please arrive 15 minutes before departure.'),
                Text('Logo (optional)',
                    style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 4),
                if (logoBytes != null)
                  Container(
                    height: 64,
                    alignment: Alignment.centerLeft,
                    child: Image.memory(logoBytes, height: 56,
                        semanticLabel: 'Current logo'),
                  )
                else
                  const Text('No logo: the business name is shown as a text '
                      'heading on confirmations and the customer page.'),
                const Text('Use ANR\'s official logo only (PNG, JPEG or WebP, '
                    'at most 150 KB). Saved with the details below.'),
                Wrap(spacing: 8, children: [
                  TextButton.icon(
                    onPressed: owner && !busy ? chooseLogo : null,
                    icon: const Icon(Icons.image_outlined),
                    label: Text(logo.isEmpty ? 'Choose logo image…'
                        : 'Replace logo…'),
                  ),
                  if (logo.isNotEmpty)
                    TextButton.icon(
                      onPressed: owner && !busy
                          ? () => setState(() => logo = '') : null,
                      icon: const Icon(Icons.hide_image_outlined),
                      label: const Text('Remove logo'),
                    ),
                ]),
                const SizedBox(height: 12),
                if (!owner) const Text('Only the owner can change these.'),
                FilledButton.icon(
                  onPressed: owner && !busy ? save : null,
                  icon: const Icon(Icons.save_outlined),
                  label: Text(busy ? 'Saving…' : 'Save company details'),
                ),
                if (message != null)
                  Semantics(liveRegion: true, child: Text(message!,
                      style: const TextStyle(fontWeight: FontWeight.w600))),
                if (error != null)
                  Text(error!, style: TextStyle(
                      color: Theme.of(context).colorScheme.error)),
              ]),
            )),
    );
  }
}
