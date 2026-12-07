import 'dart:convert';
import 'dart:io';
import 'package:anr_travels/search/booking_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final vectors = jsonDecode(File('test/search_vectors.json')
      .readAsStringSync()) as Map<String, dynamic>;

  test('name queries produce the tokens the server stores', () {
    for (final v in vectors['names'] as List) {
      final cases = {
        ...(v['matches'] as Map),
        ...(v['misses'] as Map),
      };
      for (final MapEntry(:key, :value) in cases.entries) {
        expect(nameQueryToken(key as String), value, reason: key);
      }
    }
    for (final q in vectors['invalidNameQueries'] as List) {
      expect(nameQueryToken(q as String), isNull, reason: '"$q"');
    }
  });

  test('phone numbers are normalised like the server', () {
    for (final MapEntry(:key, :value)
        in (vectors['phones'] as Map).entries) {
      expect(normalisePhone(key as String), value, reason: key);
    }
  });

  test('references accept a short code or the full booking ID', () {
    for (final MapEntry(:key, :value)
        in (vectors['references'] as Map).entries) {
      expect(referenceQueryToken(key as String), value, reason: key);
    }
  });

  test('departure day is the Sri Lankan calendar date', () {
    for (final v in vectors['days'] as List) {
      expect(sriLankaDay(DateTime.parse(v['utc'] as String)), v['day']);
    }
  });

  test('"All" lists active bookings before cancelled history', () {
    final qs = queriesFor(BookingView.all);
    expect(qs.map((q) => q.baseValues.single), ['confirmed', 'cancelled']);
  });

  test('"Refund pending" includes partially refunded bookings', () {
    final q = queriesFor(BookingView.refundPending).single;
    expect(q.baseField, 'refundStatus');
    expect(q.baseValues, ['pending', 'partially_refunded']);
  });

  test('a trip filter replaces the date filter', () {
    final q = queriesFor(BookingView.active, tripId: 't1', day: '2026-12-08')
        .single;
    expect(q.tripId, 't1');
    expect(q.day, isNull);
  });

  test('every query the Bookings tab can send has a composite index', () {
    final config = jsonDecode(File('firestore.indexes.json')
        .readAsStringSync()) as Map<String, dynamic>;
    final available = {
      for (final index in config['indexes'] as List)
        if (index['collectionGroup'] == 'bookings' &&
            index['queryScope'] == 'COLLECTION_GROUP')
          [
            for (final f in index['fields'] as List)
              '${f['fieldPath']} ${f['order'] ?? f['arrayConfig']}',
          ].join(', '),
    };
    var checked = 0;
    for (final view in BookingView.values) {
      for (final token in [null, 'n:ab']) {
        for (final scope in [
          (tripId: null, day: null),
          (tripId: 't1', day: null),
          (tripId: null, day: '2026-12-08'),
        ]) {
          for (final q in queriesFor(view,
              token: token, tripId: scope.tripId, day: scope.day)) {
            expect(available, contains(q.indexShape.join(', ')),
                reason: 'Missing index for ${q.indexShape}');
            checked++;
          }
        }
      }
    }
    expect(checked, 30);
  });
}
