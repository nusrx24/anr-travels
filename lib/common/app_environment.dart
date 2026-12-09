/// Which environment this app build serves. Mirrors
/// functions/src/environment.ts: set with `--dart-define=APP_ENV=...`.
/// Enabled: "demo" on the local emulator, and "staging" in the one approved
/// staging project (controlled online test). Production builds stay
/// switched off until the Phase G sign-off; the server refuses them too.
const appEnvironment = String.fromEnvironment('APP_ENV', defaultValue: 'demo');

/// Local emulator build (`--dart-define=USE_FIREBASE_EMULATORS=true`).
const usesEmulators = bool.fromEnvironment('USE_FIREBASE_EMULATORS');

/// Staging build: the online test project, never the emulator.
const isStagingBuild = appEnvironment == 'staging' && !usesEmulators;

/// Whether bookings, payments, refunds and opening trips are switched on
/// in this build: the local emulator or staging. Never production.
const operationsEnabled = usesEmulators || isStagingBuild;

/// Customer demonstration build (`--dart-define=DEMO_MODE=true`, local
/// emulator only): a visible "Demonstration" banner on every screen.
const demoPresentation =
    bool.fromEnvironment('DEMO_MODE') && usesEmulators;

/// Demo records carry `testOnly: true`; staging/production `false`.
bool get isDemoEnvironment => appEnvironment == 'demo';

/// Whether a saved record (by its `testOnly` value) belongs to this
/// environment. A record without the mark never does.
bool belongsHere(Object? testOnly) => testOnly == isDemoEnvironment;
