import 'dart:math';

import 'package:cloud_functions/cloud_functions.dart';

/// Address of the free-hosting server (functions/src/server.ts,
/// docs/FREE_HOSTING.md), set for production builds with
/// `--dart-define=SERVER_URL=https://…`. Empty: Firebase's own server
/// functions (local emulator, staging).
const serverUrl = String.fromEnvironment('SERVER_URL');

/// The server action [name]. Both servers speak the same callable
/// protocol, so the actions behave identically.
HttpsCallable serverAction(String name,
    {Duration timeout = const Duration(seconds: 70)}) {
  final options = HttpsCallableOptions(timeout: timeout);
  final functions = FirebaseFunctions.instanceFor(region: 'us-central1');
  return serverUrl.isEmpty
      ? functions.httpsCallable(name, options: options)
      : functions.httpsCallableFromUrl('$serverUrl/$name', options: options);
}

/// A save that is safe to press again: its request ID stays the same until
/// the server gives a definite answer, so a retry after a lost answer is
/// recognised by the server and never records twice.
class RetrySafeRequest {
  static const _definite = {
    'invalid-argument', 'failed-precondition', 'already-exists',
    'permission-denied', 'unauthenticated', 'not-found', 'out-of-range',
    'resource-exhausted',
  };
  static const unknownOutcome = 'No clear answer from the server. Press '
      'Save again: it will not be saved twice.';

  String? _id;

  /// The request ID to send now.
  String get id => _id ??= _newRequestId();

  /// The server said no (or the entry exists): the next save is new.
  /// Returns the message to show.
  String failed(FirebaseFunctionsException e) {
    if (!_definite.contains(e.code)) return unknownOutcome;
    _id = null;
    return e.message ?? e.code;
  }

  static String _newRequestId() {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final random = Random.secure();
    return List.generate(20, (_) => chars[random.nextInt(chars.length)])
        .join();
  }
}
