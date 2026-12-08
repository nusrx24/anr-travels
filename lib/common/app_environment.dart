/// Which environment this app build serves. Mirrors
/// functions/src/environment.ts: set with `--dart-define=APP_ENV=...`.
/// Only "demo" (the local emulator) is enabled in this version; the server
/// refuses staging and production until the Phase G sign-off.
const appEnvironment = String.fromEnvironment('APP_ENV', defaultValue: 'demo');

/// Demo records carry `testOnly: true`; staging/production `false`.
bool get isDemoEnvironment => appEnvironment == 'demo';

/// Whether a saved record (by its `testOnly` value) belongs to this
/// environment. A record without the mark never does.
bool belongsHere(Object? testOnly) => testOnly == isDemoEnvironment;
