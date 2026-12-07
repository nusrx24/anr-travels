import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'staff/staff_access.dart';

/// Shows [child] only while the signed-in user has an active staff profile
/// (`staff/{authUid}`), and publishes that profile's live permissions to the
/// whole app through [currentStaff].
///
/// If access is disabled or the profile is removed while screens are open,
/// those screens are closed and the reason is shown. Cloud Functions and
/// Firestore rules block protected actions independently.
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
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? subscription;
  DocumentSnapshot<Map<String, dynamic>>? document;
  Object? streamError;

  @override
  void initState() {
    super.initState();
    listen();
  }

  @override
  void dispose() {
    subscription?.cancel();
    // Not during teardown (the widget tree is locked); only if it is still
    // this user's access.
    final uid = widget.userId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (currentStaff.value?.uid == uid) currentStaff.value = null;
    });
    super.dispose();
  }

  void listen() {
    subscription?.cancel();
    subscription = FirebaseFirestore.instance
        .collection('staff')
        .doc(widget.userId)
        .snapshots(includeMetadataChanges: true)
        .listen(onProfile, onError: (Object error) {
      if (!mounted) return;
      lostAccess();
      setState(() => streamError = error);
    });
  }

  void retry() {
    setState(() {
      streamError = null;
      document = null;
    });
    listen();
  }

  /// The verified access, or null with the reason shown by [build].
  StaffAccess? accessFrom(DocumentSnapshot<Map<String, dynamic>> doc) {
    final profile = doc.data();
    if (doc.metadata.isFromCache || profile == null) return null;
    final access = StaffAccess.fromProfile(widget.userId, profile);
    if (!access.active ||
        (access.role != 'owner' && access.role != 'coworker')) {
      return null;
    }
    return access;
  }

  void onProfile(DocumentSnapshot<Map<String, dynamic>> doc) {
    if (!mounted) return;
    final access = accessFrom(doc);
    if (access == null && currentStaff.value != null) lostAccess();
    currentStaff.value = access;
    setState(() {
      document = doc;
      streamError = null;
    });
  }

  /// Close every screen opened on top of the main screen.
  void lostAccess() {
    currentStaff.value = null;
    final navigator = Navigator.maybeOf(context);
    navigator?.popUntil((route) => route.isFirst);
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
    if (streamError != null) {
      return statusPage(
        title: 'Cannot verify staff access',
        message:
            'Check your internet connection. If this continues, '
            'check that your staff document ID matches your login UID '
            'and that the Firestore rules are published.',
        showRetry: true,
      );
    }

    final doc = document;
    if (doc == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    // Do not grant access from a potentially outdated cached profile.
    if (doc.metadata.isFromCache) {
      return statusPage(
        title: 'Waiting for online verification',
        message:
            'Connect to the internet so we can verify your current '
            'staff access.',
        showRetry: true,
      );
    }

    final profile = doc.data();

    if (!doc.exists || profile == null) {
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
        message: 'Your staff access has been disabled. Ask the owner to '
            'reactivate it.',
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
  }
}
