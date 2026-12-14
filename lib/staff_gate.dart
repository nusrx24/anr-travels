import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'common/anr_theme.dart';
import 'staff/staff_access.dart';

/// Shows [child] only while the signed-in user has an active staff profile
/// (`staff/{authUid}`), and publishes that profile's live permissions to the
/// whole app through [currentStaff].
///
/// Survives Android background/resume cycles cleanly: once verified from the
/// server in this session, a transient cached snapshot while the radio wakes
/// up will NOT kick the user off their screen. If the server explicitly reports
/// the account is disabled or deleted, all pushed screens close immediately.
/// Cloud Functions and Firestore rules enforce permissions independently.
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

class _StaffGateState extends State<StaffGate> with WidgetsBindingObserver {
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? subscription;
  DocumentSnapshot<Map<String, dynamic>>? document;
  StaffAccess? lastVerifiedAccess;
  Timer? coldCacheTimer;
  bool coldCacheTimedOut = false;
  Object? streamError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    listen();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Gently refresh from server when returning from WhatsApp / phone / lock
    // screen without tearing down open screens or asking to re-login.
    if (state == AppLifecycleState.resumed && mounted) {
      _softRefreshFromServer();
    }
  }

  Future<void> _softRefreshFromServer() async {
    try {
      final doc = await FirebaseFirestore.instance
          .collection('staff')
          .doc(widget.userId)
          .get(const GetOptions(source: Source.server));
      if (!mounted) return;
      onProfile(doc);
    } catch (_) {
      // Transient offline wakeup: keep verified session intact; Firestore
      // listener will reconnect automatically once network returns.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    coldCacheTimer?.cancel();
    subscription?.cancel();
    final uid = widget.userId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (currentStaff.value?.uid == uid) currentStaff.value = null;
    });
    super.dispose();
  }

  void listen() {
    subscription?.cancel();
    coldCacheTimer?.cancel();
    coldCacheTimedOut = false;
    subscription = FirebaseFirestore.instance
        .collection('staff')
        .doc(widget.userId)
        .snapshots(includeMetadataChanges: true)
        .listen(onProfile, onError: (Object error) {
      if (!mounted) return;
      // Only revoke immediately on explicit permission denial; transient
      // network blips while waking from background should not kick out an
      // already-verified user.
      final isPermDenied =
          error is FirebaseException && error.code == 'permission-denied';
      if (isPermDenied || lastVerifiedAccess == null) {
        lostAccess();
        setState(() => streamError = error);
      }
    });
  }

  void retry() {
    setState(() {
      streamError = null;
      document = null;
      coldCacheTimedOut = false;
    });
    listen();
  }

  /// Verified access from a server-confirmed snapshot, or null.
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
    if (doc.metadata.isFromCache) {
      // If we already verified this user on the server, ignore transient cache
      // snapshots while the app wakes up from background.
      if (lastVerifiedAccess != null) return;
      // On cold launch, Firestore normally delivers cache 100-400ms before the
      // server response arrives. Show a smooth spinner for 5s before asking
      // the user to check internet.
      coldCacheTimer ??= Timer(const Duration(seconds: 5), () {
        if (mounted && lastVerifiedAccess == null) {
          setState(() => coldCacheTimedOut = true);
        }
      });
      setState(() {
        document = doc;
        streamError = null;
      });
      return;
    }

    coldCacheTimer?.cancel();
    coldCacheTimer = null;
    coldCacheTimedOut = false;

    final access = accessFrom(doc);
    if (access == null) {
      lastVerifiedAccess = null;
      if (currentStaff.value != null) lostAccess();
    } else {
      lastVerifiedAccess = access;
      currentStaff.value = access;
    }
    setState(() {
      document = doc;
      streamError = null;
    });
  }

  /// Close every screen opened on top of the main screen.
  void lostAccess() {
    lastVerifiedAccess = null;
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
    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const BarTitle('ANR Travels'),
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: CorbelGlassPane(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      decoration: const BoxDecoration(
                        color: AnrColors.tileSky,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.admin_panel_settings_outlined,
                        size: 32,
                        color: AnrColors.ocean,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: AnrColors.navy,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AnrColors.muted,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 22),
                    if (showRetry)
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AnrColors.blue,
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(46),
                          ),
                          onPressed: retry,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Retry'),
                        ),
                      ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: signOut,
                      child: const Text('Sign out'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (lastVerifiedAccess != null) {
      return widget.child;
    }

    if (streamError != null) {
      return statusPage(
        title: 'Cannot verify staff access',
        message: 'Check your internet connection. If this continues, '
            'check that your staff document ID matches your login UID '
            'and that the Firestore rules are published.',
        showRetry: true,
      );
    }

    final doc = document;
    if (doc == null || (doc.metadata.isFromCache && !coldCacheTimedOut)) {
      return const CorbelBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnrLogo(size: 72),
                SizedBox(height: 18),
                CircularProgressIndicator(color: AnrColors.blue),
                SizedBox(height: 12),
                Text(
                  'Opening ANR Travels…',
                  style: TextStyle(
                    color: AnrColors.navy,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (doc.metadata.isFromCache) {
      return statusPage(
        title: 'Waiting for internet connection',
        message: 'Connect to the internet so we can verify your current '
            'staff access.',
        showRetry: true,
      );
    }

    final profile = doc.data();

    if (!doc.exists || profile == null) {
      return statusPage(
        title: 'Staff access not assigned',
        message: 'Your login exists, but it has no staff profile. '
            'Ask the owner to assign access.',
      );
    }

    if (profile['active'] != true) {
      return statusPage(
        title: 'Staff access disabled',
        message: 'Your account is currently disabled. '
            'Ask the owner to enable your access.',
      );
    }

    final role = profile['role'];
    if (role != 'owner' && role != 'coworker') {
      return statusPage(
        title: 'Staff role not set',
        message: 'Ask the owner to check your staff profile.',
      );
    }

    return widget.child;
  }
}
