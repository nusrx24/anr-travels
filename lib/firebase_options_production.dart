import 'package:firebase_core/firebase_core.dart';

/// ANR's REAL Firebase project (public identifiers, not secrets). Used
/// ONLY by production builds (`--dart-define=APP_ENV=production`, see
/// main.dart); demo, test and staging builds can never reach it.
const productionProjectId = 'anrbus-bd70a';

/// Web app "ANR Web": the owner's iPhone (home screen) and computers.
const productionWebOptions = FirebaseOptions(
  apiKey: 'AIzaSyAL9bK_hbs60mW5Ir77a0TrIdI4WsYOlHA',
  appId: '1:147245563753:web:8c31ea42a48c521b83c7f8',
  messagingSenderId: '147245563753',
  projectId: productionProjectId,
  authDomain: 'anrbus-bd70a.firebaseapp.com',
  storageBucket: 'anrbus-bd70a.firebasestorage.app',
);

/// Firebase app ID of the staff Android app `lk.anrtravels.staff`. Empty
/// until that app is registered in the project at go-live
/// (docs/PRODUCTION_RUNBOOK.md); a production Android build refuses to
/// start without it.
const productionAndroidAppId = '';

/// Android settings, or null while the staff app is not registered.
FirebaseOptions? get productionAndroidOptions =>
    productionAndroidAppId.isEmpty ? null : const FirebaseOptions(
      apiKey: 'AIzaSyBYqIbp44lEfVJaYVMi9mLc0ExCR-k5twE',
      appId: productionAndroidAppId,
      messagingSenderId: '147245563753',
      projectId: productionProjectId,
      storageBucket: 'anrbus-bd70a.firebasestorage.app',
    );
