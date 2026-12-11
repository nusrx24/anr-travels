/// Typed views of the `collectionsReport` server action.
library;

int _i(Object? v) => v is num ? v.toInt() : 0;

class CollectorSummary {
  const CollectorSummary(this.m);
  final Map<String, dynamic> m;

  String get uid => '${m['collectorUid'] ?? ''}';
  String get name {
    final raw = m['collectorName'];
    return raw is String && raw.trim().isNotEmpty ? raw.trim() : 'Name not recorded';
  }

  int get receivedCash => _i(m['receivedCashMinor']);
  int get receivedBank => _i(m['receivedBankMinor']);
  int get receivedOther => _i(m['receivedOtherMinor']);
  int get received => _i(m['receivedMinor']);
  int get payments => _i(m['paymentsCount']);
  int get returnedCash => _i(m['returnedCashMinor']);
  int get returnedBank => _i(m['returnedBankMinor']);
  int get returnedOther => _i(m['returnedOtherMinor']);
  int get returned => _i(m['returnedMinor']);
  int get refunds => _i(m['refundsCount']);
  int get netCash => _i(m['netCashMinor']);
  int get net => _i(m['netMinor']);
}

class CollectionEntry {
  const CollectionEntry(this.m);
  final Map<String, dynamic> m;

  bool get isRefund => m['kind'] == 'refund';
  String get receiptId => '${m['receiptId'] ?? ''}';
  String get tripId => '${m['tripId'] ?? ''}';
  String get bookingId => '${m['bookingId'] ?? ''}';
  String get shortRef => '${m['shortRef'] ?? ''}';
  int get amountMinor => _i(m['amountMinor']);
  String get method => '${m['method'] ?? 'other'}';
  String? get reference {
    final r = m['reference'];
    return r is String && r.trim().isNotEmpty ? r.trim() : null;
  }

  DateTime? get recordedAt => m['recordedAtMs'] is num
      ? DateTime.fromMillisecondsSinceEpoch(_i(m['recordedAtMs']), isUtc: true)
      : null;

  String get collectorName {
    final raw = m['collectorName'];
    return raw is String && raw.trim().isNotEmpty ? raw.trim() : 'Name not recorded';
  }
}

class CollectionStaffOption {
  const CollectionStaffOption(this.m);
  final Map<String, dynamic> m;

  String get uid => '${m['uid'] ?? ''}';
  String get name => '${m['name'] ?? uid}';
  bool get active => m['active'] == true;
}

class CollectionsReport {
  CollectionsReport(Map<String, dynamic> d)
      : totals = CollectorSummary(Map<String, dynamic>.from(d['totals'] as Map)),
        collectors = [
          for (final x in (d['collectors'] as List? ?? const []))
            CollectorSummary(Map<String, dynamic>.from(x as Map)),
        ],
        staff = [
          for (final x in (d['staff'] as List? ?? const []))
            CollectionStaffOption(Map<String, dynamic>.from(x as Map)),
        ],
        entries = [
          for (final x in (d['entries'] as List? ?? const []))
            CollectionEntry(Map<String, dynamic>.from(x as Map)),
        ],
        totalEntries = _i(d['totalEntries']),
        truncated = d['truncated'] == true;

  final CollectorSummary totals;
  final List<CollectorSummary> collectors;
  final List<CollectionStaffOption> staff;
  final List<CollectionEntry> entries;
  final int totalEntries;
  final bool truncated;
}

