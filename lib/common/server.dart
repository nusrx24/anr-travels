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
