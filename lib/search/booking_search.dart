import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import '../common/format.dart';

/// Builds the bounded, indexed queries used by the Bookings tab.
///
/// Query tokens must match the tokens Cloud Functions store on each booking
/// (functions/src/booking_search.ts). test/search_vectors.json is checked by
/// both implementations, and test/booking_search_test.dart checks that every
/// query shape below has a composite index in firestore.indexes.json.

enum SearchMode { name, phone, reference }

enum BookingView { active, refundPending, cancelled, all }

const _wordPrefixMax = 20;
const _fullNamePrefixMax = 40;

String normaliseName(String name) =>
    name.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

/// Token for a name query, or null when it is shorter than 2 characters.
/// A single word uses at most its first 20 characters; a query with spaces
/// is matched against the start of the full name (first 40 characters).
String? nameQueryToken(String input) {
  final q = normaliseName(input);
  if (q.length < 2) return null;
  final max = q.contains(' ') ? _fullNamePrefixMax : _wordPrefixMax;
  return 'n:${q.substring(0, math.min(q.length, max))}';
}

/// Sri Lankan numbers in any common format → `+94XXXXXXXXX`, else null.
String? normalisePhone(String input) {
  final p = input.replaceAll(RegExp(r'[\s()-]'), '');
  if (RegExp(r'^0\d{9}$').hasMatch(p)) return '+94${p.substring(1)}';
  if (RegExp(r'^\+94\d{9}$').hasMatch(p)) return p;
  if (RegExp(r'^94\d{9}$').hasMatch(p)) return '+$p';
  if (RegExp(r'^\d{9}$').hasMatch(p)) return '+94$p';
  return null;
}

String? phoneQueryToken(String input) {
  final phone = normalisePhone(input);
  return phone == null ? null : 'p:$phone';
}

/// A 6-character short reference, or a full booking ID.
String? referenceQueryToken(String input) {
  final t = input.trim();
  if (RegExp(r'^[A-Za-z0-9]{6}$').hasMatch(t)) return 'r:${t.toUpperCase()}';
  if (RegExp(r'^[A-Za-z0-9_-]{7,128}$').hasMatch(t)) return 'id:$t';
  return null;
}

String? queryToken(SearchMode mode, String input) => switch (mode) {
      SearchMode.name => nameQueryToken(input),
      SearchMode.phone => phoneQueryToken(input),
      SearchMode.reference => referenceQueryToken(input),
    };

/// `YYYY-MM-DD` of the Sri Lankan calendar day containing [instant].
String sriLankaDay(DateTime instant) {
  final d = toSriLanka(instant);
  return '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

/// One indexed query shape: a status filter, an optional search token and
/// either a trip or a departure day, newest departure first.
class BookingQuery {
  const BookingQuery({
    required this.baseField,
    required this.baseValues,
    this.token,
    this.tripId,
    this.day,
  }) : assert(tripId == null || day == null);

  final String baseField;

  /// One value (equality) or several (an `in` filter, which uses the same
  /// composite index).
  final List<String> baseValues;
  final String? token;
  final String? tripId;
  final String? day;

  /// Index fields in order, e.g. `status ASC, searchTokens CONTAINS,
  /// tripId ASC, departureAt DESC`.
  List<String> get indexShape => [
        '$baseField ASCENDING',
        if (token != null) 'searchTokens CONTAINS',
        if (tripId != null) 'tripId ASCENDING',
        if (day != null) 'departureDay ASCENDING',
        'departureAt DESCENDING',
      ];

  Query<Map<String, dynamic>> build(FirebaseFirestore db,
      {DocumentSnapshot? after, required int limit}) {
    Query<Map<String, dynamic>> q = db
        .collectionGroup('bookings')
        .where(baseField, whereIn: baseValues);
    if (token != null) q = q.where('searchTokens', arrayContains: token);
    if (tripId != null) q = q.where('tripId', isEqualTo: tripId);
    if (day != null) q = q.where('departureDay', isEqualTo: day);
    q = q.orderBy('departureAt', descending: true).limit(limit);
    return after == null ? q : q.startAfterDocument(after);
  }
}

/// The queries for a view, in display order. "All" lists active bookings
/// before cancelled history. A trip filter takes precedence over a day.
List<BookingQuery> queriesFor(BookingView view,
    {String? token, String? tripId, String? day}) {
  final scopedDay = tripId == null ? day : null;
  BookingQuery q(String field, List<String> values) => BookingQuery(
      baseField: field, baseValues: values, token: token, tripId: tripId,
      day: scopedDay);
  return switch (view) {
    BookingView.active => [q('status', ['confirmed'])],
    // Money still owed: nothing returned yet, or only part of it.
    BookingView.refundPending =>
      [q('refundStatus', ['pending', 'partially_refunded'])],
    BookingView.cancelled => [q('status', ['cancelled'])],
    BookingView.all => [
        q('status', ['confirmed']),
        q('status', ['cancelled']),
      ],
  };
}

/// Pages through one or more queries in order, [pageSize] documents per
/// call. Nothing beyond the requested page is downloaded.
class BookingPager {
  BookingPager(this.queries, {this.pageSize = 25});

  final List<BookingQuery> queries;
  final int pageSize;
  int _phase = 0;
  DocumentSnapshot? _cursor;

  bool get done => _phase >= queries.length;

  /// Index into [queries] for each document returned by the last [next].
  final List<int> lastPhases = [];

  Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> next(
      FirebaseFirestore db) async {
    final results = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
    lastPhases.clear();
    while (results.length < pageSize && !done) {
      final want = pageSize - results.length;
      final snap = await queries[_phase]
          .build(db, after: _cursor, limit: want)
          .get(const GetOptions(source: Source.server));
      results.addAll(snap.docs);
      lastPhases.addAll(List.filled(snap.docs.length, _phase));
      if (snap.docs.length < want) {
        _phase++;
        _cursor = null;
      } else {
        _cursor = snap.docs.last;
      }
    }
    return results;
  }
}
