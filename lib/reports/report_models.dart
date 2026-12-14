/// Typed views of the `cashReport` / `tripReport` Cloud Function results.
/// All money is integer minor units, computed on the server.
library;

int _i(Object? v) => v is num ? v.toInt() : 0;

/// Money received and returned (one day, or a whole period).
class CashLine {
  const CashLine(this.m);
  final Map<String, dynamic> m;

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

  /// Net collected = received − returned. Cash flow, not profit.
  int get net => _i(m['netMinor']);

  /// Total non-voided trip expenses recorded on this day (crew + operating).
  int get expenses => _i(m['expensesMinor']);
  int get crewExpenses => _i(m['crewExpensesMinor']);
  int get otherExpenses => _i(m['otherExpensesMinor']);
  int get expensesCount => _i(m['expensesCount']);

  /// Net profit = net collected − recorded expenses.
  int get netProfit => m.containsKey('netProfitMinor')
      ? _i(m['netProfitMinor'])
      : net - expenses;

  bool get isEmpty => payments == 0 && refunds == 0 && expensesCount == 0;
  String get day => '${m['day'] ?? ''}';
}

class CashReport {
  CashReport(Map<String, dynamic> d)
      : totals = CashLine(Map<String, dynamic>.from(d['totals'] as Map)),
        days = [
          for (final x in d['days'] as List)
            CashLine(Map<String, dynamic>.from(x as Map)),
        ];
  final CashLine totals;
  final List<CashLine> days;
}

/// One trip, by departure date.
class TripRow {
  const TripRow(this.m);
  final Map<String, dynamic> m;

  String get tripId => '${m['tripId']}';
  DateTime? get departure => m['departureMs'] is num
      ? DateTime.fromMillisecondsSinceEpoch(_i(m['departureMs']), isUtc: true)
      : null;
  String get route => '${m['routeName'] ?? 'Route not recorded'}';
  String get bus => '${m['busRegistration'] ?? ''}';
  String get status => '${m['status'] ?? ''}';
  bool get maintenanceHold => m['maintenanceHold'] == true;
  int get confirmed => _i(m['confirmedBookings']);
  int get cancelled => _i(m['cancelledBookings']);
  int get occupiedSeats => _i(m['occupiedSeats']);
  int get seatCount => _i(m['seatCount']);
  int get activeValue => _i(m['activeValueMinor']);
  int get outstanding => _i(m['outstandingMinor']);
  int get received => _i(m['receivedMinor']);
  int get refundsReturned => _i(m['refundsReturnedMinor']);
  int get refundLiability => _i(m['refundLiabilityMinor']);
  int get driverSpend => _i(m['driverSpendMinor']);
  int get conductorSpend => _i(m['conductorSpendMinor']);
  int get crewSpend => _i(m['crewSpendMinor']);
  int get otherExpense => _i(m['otherExpenseMinor']);
  int get totalExpense => _i(m['totalExpenseMinor']);
  int get netCollected => m.containsKey('netCollectedMinor')
      ? _i(m['netCollectedMinor'])
      : received - refundsReturned;
  int get netProfit => m.containsKey('netProfitMinor')
      ? _i(m['netProfitMinor'])
      : netCollected - totalExpense;
  int get projectedProfit => m.containsKey('projectedProfitMinor')
      ? _i(m['projectedProfitMinor'])
      : activeValue - totalExpense;
}

class TripReport {
  TripReport(Map<String, dynamic> d)
      : totals = TripRow(Map<String, dynamic>.from(d['totals'] as Map)),
        rows = [
          for (final x in d['rows'] as List)
            TripRow(Map<String, dynamic>.from(x as Map)),
        ];
  final TripRow totals;
  final List<TripRow> rows;
}

/// "YYYY-MM-DD" for a Sri Lankan calendar day held as a UTC date.
String dayKey(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// "08/12/2026" from "2026-12-08".
String dayLabel(String key) => key.split('-').reversed.join('/');
