import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../common/anr_theme.dart';

/// App password rules. Firebase's own policy must be at least as strict in
/// production (Authentication → Settings → Password policy; check on staging).
const minPasswordLength = 8;

List<({String label, bool met})> passwordChecks(String password) => [
      (label: 'At least $minPasswordLength characters',
          met: password.length >= minPasswordLength),
      (label: 'At least one letter',
          met: RegExp(r'[A-Za-z]').hasMatch(password)),
      (label: 'At least one number', met: RegExp(r'\d').hasMatch(password)),
    ];

/// Plain-language message for a Firebase password-link error.
String setupLinkProblem(String code) => switch (code) {
      'expired-action-code' =>
        'This setup link has expired. Ask the owner for a new one.',
      'invalid-action-code' =>
        'This setup link is not valid or has already been used. If you '
            'already set your password, go to sign in. Otherwise ask the '
            'owner for a new link.',
      'user-disabled' =>
        'This account is turned off. Ask the owner to turn your access on.',
      'user-not-found' => 'This account no longer exists. Ask the owner.',
      'weak-password' => 'Choose a stronger password.',
      'network-request-failed' =>
        'No connection. Check your internet and try again.',
      _ => 'Could not use this link ($code). Try again or ask the owner for '
          'a new one.',
    };

/// "Set your password" page opened from a coworker's setup link
/// (`<app>/?mode=resetPassword&oobCode=…`). Uses Firebase's supported
/// password action flow. The code is kept only in memory.
class SetPasswordScreen extends StatefulWidget {
  const SetPasswordScreen({super.key, required this.code,
    required this.onDone});

  final String code;

  /// Leaves this page for the normal sign-in screen.
  final VoidCallback onDone;

  @override
  State<SetPasswordScreen> createState() => _SetPasswordScreenState();
}

class _SetPasswordScreenState extends State<SetPasswordScreen> {
  final password = TextEditingController();
  final confirm = TextEditingController();
  bool checking = true;
  bool busy = false;
  bool hide = true;
  bool hideConfirm = true;
  bool done = false;
  String? email;

  /// A problem with the link itself (no form is shown).
  String? linkProblem;
  String? error;

  @override
  void initState() {
    super.initState();
    verify();
  }

  @override
  void dispose() {
    password.dispose();
    confirm.dispose();
    super.dispose();
  }

  Future<void> verify() async {
    setState(() { checking = true; linkProblem = null; });
    try {
      final address =
          await FirebaseAuth.instance.verifyPasswordResetCode(widget.code);
      if (mounted) setState(() => email = address);
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => linkProblem = setupLinkProblem(e.code));
    } catch (_) {
      if (mounted) {
        setState(() => linkProblem = setupLinkProblem('unknown'));
      }
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  Future<void> submit() async {
    if (busy) return;
    final value = password.text;
    if (passwordChecks(value).any((c) => !c.met)) {
      setState(() => error = 'The password does not meet the requirements.');
      return;
    }
    if (value != confirm.text) {
      setState(() => error = 'The two passwords do not match.');
      return;
    }
    setState(() { busy = true; error = null; });
    try {
      await FirebaseAuth.instance.confirmPasswordReset(
          code: widget.code, newPassword: value);
      if (!mounted) return;
      password.clear();
      confirm.clear();
      setState(() => done = true);
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      final linkError = {'expired-action-code', 'invalid-action-code',
        'user-disabled', 'user-not-found'}.contains(e.code);
      setState(() {
        if (linkError) {
          linkProblem = setupLinkProblem(e.code);
        } else {
          error = e.code == 'weak-password' && e.message != null
              ? e.message
              : setupLinkProblem(e.code);
        }
      });
    } catch (_) {
      if (mounted) setState(() => error = setupLinkProblem('unknown'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> goToSignIn() async {
    // Someone else may still be signed in on this browser.
    final current = FirebaseAuth.instance.currentUser;
    if (current != null && current.email != email) {
      await FirebaseAuth.instance.signOut();
    }
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget body;
    if (checking) {
      body = const Center(child: CircularProgressIndicator());
    } else if (done) {
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(liveRegion: true, child: Text('Password set',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall)),
        const SizedBox(height: 12),
        Text('You can now sign in with $email and your new password.',
            textAlign: TextAlign.center),
        const SizedBox(height: 24),
        FilledButton(onPressed: goToSignIn,
            child: const Text('Go to sign in')),
      ]);
    } else if (linkProblem != null) {
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(liveRegion: true, child: Text(linkProblem!,
            textAlign: TextAlign.center)),
        const SizedBox(height: 24),
        FilledButton(onPressed: goToSignIn,
            child: const Text('Go to sign in')),
      ]);
    } else {
      final checks = passwordChecks(password.text);
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Choose the password for $email.', textAlign: TextAlign.center),
        const SizedBox(height: 24),
        TextField(
          controller: password,
          enabled: !busy,
          obscureText: hide,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => setState(() => error = null),
          decoration: InputDecoration(
            labelText: 'New password',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: hide ? 'Show password' : 'Hide password',
              icon: Icon(hide ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined),
              onPressed: () => setState(() => hide = !hide),
            ),
          ),
        ),
        const SizedBox(height: 8),
        for (final c in checks)
          Row(children: [
            Icon(c.met ? Icons.check_circle : Icons.radio_button_unchecked,
                size: 18,
                color: c.met ? Colors.green.shade700 : theme.hintColor),
            const SizedBox(width: 6),
            Text(c.label),
          ]),
        const SizedBox(height: 16),
        TextField(
          controller: confirm,
          enabled: !busy,
          obscureText: hideConfirm,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => setState(() => error = null),
          onSubmitted: (_) => submit(),
          decoration: InputDecoration(
            labelText: 'Confirm password',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: hideConfirm ? 'Show confirm password'
                  : 'Hide confirm password',
              icon: Icon(hideConfirm ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined),
              onPressed: () => setState(() => hideConfirm = !hideConfirm),
            ),
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: 12),
          Semantics(liveRegion: true, child: Text(error!,
              style: TextStyle(color: theme.colorScheme.error))),
        ],
        const SizedBox(height: 24),
        FilledButton(
          onPressed: busy ? null : submit,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(busy ? 'Saving…' : 'Set password'),
          ),
        ),
      ]);
    }
    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: CorbelGlassPane(
                  radius: 26,
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [AnrColors.ocean, AnrColors.blue],
                            ),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Icon(
                            Icons.directions_bus_rounded,
                            size: 34,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'ANR TRAVELS',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color: AnrColors.ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Set your password',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13.5,
                          color: AnrColors.muted,
                        ),
                      ),
                      const SizedBox(height: 24),
                      body,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The setup link for [code], pointing at this app (`APP_WEB_URL` when set,
/// otherwise the address the owner is using).
String passwordSetupLink(String code) {
  const configured = String.fromEnvironment('APP_WEB_URL');
  final base = configured.isNotEmpty ? Uri.parse(configured) : Uri.base;
  return Uri(scheme: base.scheme, host: base.host,
      port: base.hasPort ? base.port : null,
      path: base.path.isEmpty ? '/' : base.path,
      queryParameters: {'mode': 'resetPassword', 'oobCode': code}).toString();
}

/// The setup code if the app was opened from a setup link.
String? setupCodeFromUrl(Uri url) {
  final q = url.queryParameters;
  final code = q['oobCode'];
  return q['mode'] == 'resetPassword' && code != null && code.isNotEmpty
      ? code : null;
}
