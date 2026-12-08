import 'package:firebase_core/firebase_core.dart';

/// Web settings of the STAGING project (public identifiers, not secrets).
/// Filled in once the staging project exists (docs/STAGING_RUNBOOK.md):
///   `firebase.cmd apps:sdkconfig WEB --project STAGING_ID`
/// While this is null, a staging build refuses to start; it never falls
/// back to the production project.
const FirebaseOptions? stagingWebOptions = null;
