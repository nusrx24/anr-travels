import 'package:firebase_core/firebase_core.dart';

/// Web settings of the STAGING project `anr-travels-staging` (public
/// identifiers, not secrets), from
///   `firebase.cmd apps:sdkconfig WEB --project anr-travels-staging`.
/// A staging build uses only these; it never falls back to production.
const stagingWebOptions = FirebaseOptions(
  apiKey: 'AIzaSyCT5IVXIQDE6Baazf76AtAvZBE7nUoZ4sk',
  appId: '1:1021687952779:web:5a84d5cac301661c26eb8e',
  messagingSenderId: '1021687952779',
  projectId: 'anr-travels-staging',
  authDomain: 'anr-travels-staging.firebaseapp.com',
  storageBucket: 'anr-travels-staging.firebasestorage.app',
);
