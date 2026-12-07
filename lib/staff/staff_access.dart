import 'package:flutter/widgets.dart';

/// The signed-in staff member's live access, from `staff/{uid}`.
///
/// Mirrors functions/src/permissions.ts. The app uses it only to show or
/// explain actions; Cloud Functions and Firestore rules enforce it.
class StaffAccess {
  const StaffAccess({
    required this.uid,
    required this.name,
    required this.role,
    required this.active,
    required this.permissions,
  });

  final String uid;
  final String name;
  final String role;
  final bool active;
  final Map<String, bool> permissions;

  static const viewBookings = 'viewBookings';
  static const createBookings = 'createBookings';
  static const cancelBookings = 'cancelBookings';
  static const recordPayments = 'recordPayments';
  static const recordRefunds = 'recordRefunds';
  static const manageFleet = 'manageFleet';
  static const viewReports = 'viewReports';
  static const resendMessages = 'resendMessages';

  /// Every permission, in display order, with its label and dependencies.
  static const all = <({String key, String label, List<String> requires})>[
    (key: viewBookings, label: 'View trips and bookings', requires: []),
    (key: createBookings, label: 'Create bookings',
        requires: [viewBookings]),
    (key: cancelBookings, label: 'Cancel bookings',
        requires: [viewBookings]),
    (key: recordPayments, label: 'Record customer payments',
        requires: [viewBookings]),
    (key: recordRefunds, label: 'Record refunds (part or full)',
        requires: [viewBookings]),
    (key: manageFleet, label: 'Manage buses, routes and trips', requires: []),
    (key: viewReports, label: 'View reports', requires: [viewBookings]),
    (key: resendMessages, label: 'Resend customer text messages (SMS)',
        requires: [viewBookings]),
  ];

  static List<String> requiresOf(String key) =>
      all.firstWhere((p) => p.key == key).requires;

  static String labelOf(String key) =>
      all.firstWhere((p) => p.key == key).label;

  /// The signed-in person's live access (rebuilds [context] on change).
  static StaffAccess of(BuildContext context) => StaffAccessScope.of(context);

  /// The current access without subscribing (for use outside build).
  static StaffAccess read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<StaffAccessScope>()?.access ??
      const StaffAccess(uid: '', name: '', role: '', active: false,
          permissions: {});

  bool get isOwner => active && role == 'owner';

  /// Whether this person may use [permission] (and its dependencies).
  bool can(String permission) {
    if (!active) return false;
    if (role == 'owner') return true;
    if (role != 'coworker') return false;
    return permissions[permission] == true &&
        requiresOf(permission).every((p) => permissions[p] == true);
  }

  bool get canSeeTrips => can(viewBookings) || can(manageFleet);

  /// "You do not have permission to …" explanation, or null when allowed.
  String? deny(String permission) => can(permission)
      ? null
      : 'You do not have permission to '
          '${labelOf(permission).toLowerCase()}. Ask the owner.';

  static StaffAccess fromProfile(String uid, Map<String, dynamic> profile) {
    final raw = profile['permissions'];
    return StaffAccess(
      uid: uid,
      name: profile['name'] is String ? profile['name'] as String : '',
      role: profile['role'] is String ? profile['role'] as String : '',
      active: profile['active'] == true,
      permissions: {
        if (raw is Map)
          for (final e in raw.entries)
            if (e.key is String && e.value is bool)
              e.key as String: e.value as bool,
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StaffAccess && other.uid == uid && other.name == name &&
      other.role == role && other.active == active &&
      _sameMap(other.permissions, permissions);

  @override
  int get hashCode => Object.hash(uid, name, role, active,
      Object.hashAllUnordered(permissions.entries
          .map((e) => '${e.key}=${e.value}')));

  static bool _sameMap(Map<String, bool> a, Map<String, bool> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
}

/// Set by the staff gate from the live profile; null when signed out or not
/// yet verified.
final currentStaff = ValueNotifier<StaffAccess?>(null);

/// Makes [StaffAccess] available to every screen, including pushed routes
/// and dialogs (it sits above the app's Navigator), and rebuilds them when
/// the owner changes permissions.
class StaffAccessScope extends InheritedWidget {
  const StaffAccessScope({super.key, required this.access,
    required super.child});

  final StaffAccess? access;

  /// The current access; a no-permission placeholder before verification.
  static StaffAccess of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StaffAccessScope>()
          ?.access ??
      const StaffAccess(uid: '', name: '', role: '', active: false,
          permissions: {});

  @override
  bool updateShouldNotify(StaffAccessScope oldWidget) =>
      oldWidget.access != access;
}
