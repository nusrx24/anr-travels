/// Which environment this app build serves. Mirrors
/// functions/src/environment.ts: set with `--dart-define=APP_ENV=...`.
/// "demo" on the local emulator, "staging" in the one approved staging
/// project, "production" in ANR's real project (only with that explicit
/// setting; a build without an environment connects nowhere, main.dart).
const appEnvironment = String.fromEnvironment('APP_ENV', defaultValue: 'demo');

/// Local emulator build (`--dart-define=USE_FIREBASE_EMULATORS=true`).
const usesEmulators = bool.fromEnvironment('USE_FIREBASE_EMULATORS');

/// Staging build: the online test project, never the emulator.
const isStagingBuild = appEnvironment == 'staging' && !usesEmulators;

/// Production build: ANR's real project, never the emulator.
const isProductionBuild = appEnvironment == 'production' && !usesEmulators;

/// Whether bookings, payments, refunds and opening trips are switched on
/// in this build: the local emulator, staging or production.
const operationsEnabled = usesEmulators || isStagingBuild || isProductionBuild;

/// Customer demonstration build (`--dart-define=DEMO_MODE=true`, local
/// emulator only): a visible "Demonstration" banner on every screen.
const demoPresentation =
    bool.fromEnvironment('DEMO_MODE') && usesEmulators;

/// Demo records carry `testOnly: true`; staging/production `false`.
bool get isDemoEnvironment => appEnvironment == 'demo';

/// Whether a saved record (by its `testOnly` value) belongs to this
/// environment. A record without the mark never does.
bool belongsHere(Object? testOnly) => testOnly == isDemoEnvironment;
