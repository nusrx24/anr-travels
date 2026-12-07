import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

class StaffGate extends StatefulWidget {
  const StaffGate({
    super.key,
    required this.userId,
    required this.child,
  });

  final String userId;
  final Widget child;

  @override
  State<StaffGate> createState() => _StaffGateState();
}

class _StaffGateState extends State<StaffGate> {
  late Stream<DocumentSnapshot<Map<String, dynamic>>> staffStream;

  @override
  void initState() {
    super.initState();
    loadProfile();
  }

  void loadProfile() {
    staffStream = FirebaseFirestore.instance
        .collection('staff')
        .doc(widget.userId)
        .snapshots(includeMetadataChanges: true);
  }

  void retry() {
    setState(loadProfile);
  }

  Future<void> signOut() async {
    try {
      await FirebaseAuth.instance.signOut();
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not sign out. Please try again.'),
        ),
      );
    }
  }

  Widget statusPage({
    required String title,
    required String message,
    bool showRetry = false,
  }) {
    return Scaffold(
      appBar: AppBar(title: const Text('ANR Travels')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.admin_panel_settings_outlined, size: 56),
                const SizedBox(height: 20),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 24),
                if (showRetry)
                  FilledButton(
                    onPressed: retry,
                    child: const Text('Retry'),
                  ),
                TextButton(
                  onPressed: signOut,
                  child: const Text('Sign out'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: staffStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return statusPage(
            title: 'Cannot verify staff access',
            message:
                'Check your internet connection. If this continues, '
                'check that your staff document ID matches your login UID '
                'and that the Firestore rules are published.',
            showRetry: true,
          );
        }

        if (!snapshot.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        final document = snapshot.data!;

        // Do not grant access from a potentially outdated cached profile.
        if (document.metadata.isFromCache) {
          return statusPage(
            title: 'Waiting for online verification',
            message:
                'Connect to the internet so we can verify your current '
                'staff access.',
            showRetry: true,
          );
        }

        final profile = document.data();

        if (!document.exists || profile == null) {
          return statusPage(
            title: 'Staff access not assigned',
            message:
                'Your login exists, but it has no staff profile. '
                'Ask the owner to assign access.',
          );
        }

        if (profile['active'] != true) {
          return statusPage(
            title: 'Account inactive',
            message: 'Ask the owner to reactivate your staff account.',
          );
        }

        final role = profile['role'];

        if (role != 'owner' && role != 'coworker') {
          return statusPage(
            title: 'Invalid staff role',
            message: 'Ask the owner to check your staff profile.',
          );
        }

        return widget.child;
      },
    );
  }
}