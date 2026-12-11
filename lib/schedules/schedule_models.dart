/// Typed model and Sri Lankan time formatting helpers for recurring schedule
/// templates (`service_templates/{id}`).
library;

const weekdayShortNames = <int, String>{
  1: 'Mon',
  2: 'Tue',
  3: 'Wed',
  4: 'Thu',
  5: 'Fri',
  6: 'Sat',
  7: 'Sun',
};

class ScheduleTemplate {
  const ScheduleTemplate({
    required this.id,
    required this.name,
    required this.routeId,
    required this.routeName,
    required this.busId,
    required this.busRegistration,
    required this.busName,
    required this.busIsAc,
    required this.daysOfWeek,
    required this.departureMinutes,
    required this.durationMinutes,
    required this.fareMinor,
    required this.active,
  });

  factory ScheduleTemplate.fromMap(String id, Map<String, dynamic> d) {
    final rawDays = d['daysOfWeek'];
    final days = rawDays is List
        ? (rawDays.whereType<num>().map((n) => n.toInt()).toSet().toList()
          ..sort())
        : <int>[];
    return ScheduleTemplate(
      id: id,
      name: '${d['name'] ?? ''}',
      routeId: '${d['routeId'] ?? ''}',
      routeName: '${d['routeName'] ?? ''}',
      busId: '${d['busId'] ?? ''}',
      busRegistration: '${d['busRegistration'] ?? d['busId'] ?? ''}',
      busName: '${d['busName'] ?? ''}',
      busIsAc: d['busIsAc'] == true,
      daysOfWeek: days,
      departureMinutes: (d['departureMinutes'] as num?)?.toInt() ?? 0,
      durationMinutes: (d['durationMinutes'] as num?)?.toInt() ?? 60,
      fareMinor: (d['fareMinor'] as num?)?.toInt() ?? 0,
      active: d['active'] == true,
    );
  }

  final String id;
  final String name;
  final String routeId;
  final String routeName;
  final String busId;
  final String busRegistration;
  final String busName;
  final bool busIsAc;
  final List<int> daysOfWeek;
  final int departureMinutes;
  final int durationMinutes;
  final int fareMinor;
  final bool active;

  /// Arrival clock minutes + day offset (e.g. +1 day for overnight trips).
  int get arrivalDayOffset => (departureMinutes + durationMinutes) ~/ 1440;
  int get arrivalMinutes => (departureMinutes + durationMinutes) % 1440;

  String get departureClock => formatClockMinutes(departureMinutes);

  String get arrivalClock {
    final clock = formatClockMinutes(arrivalMinutes);
    return arrivalDayOffset == 0 ? clock : '$clock (+${arrivalDayOffset}d)';
  }

  String get durationLabel {
    final h = durationMinutes ~/ 60;
    final m = durationMinutes % 60;
    return m == 0 ? '${h}h' : '${h}h ${m.toString().padLeft(2, '0')}m';
  }

  String get daysSummary => formatOperatingDays(daysOfWeek);
}

String formatClockMinutes(int minutes) {
  final normalized = minutes % 1440;
  final h = (normalized ~/ 60).toString().padLeft(2, '0');
  final m = (normalized % 60).toString().padLeft(2, '0');
  return '$h:$m';
}

String formatOperatingDays(List<int> days) {
  final sorted = (days.toSet().where((d) => d >= 1 && d <= 7).toList()..sort());
  if (sorted.length == 7) return 'Every day';
  if (sorted.length == 5 && sorted.first == 1 && sorted.last == 5) {
    return 'Weekdays (Mon–Fri)';
  }
  if (sorted.length == 2 && sorted[0] == 6 && sorted[1] == 7) {
    return 'Weekends (Sat–Sun)';
  }
  return sorted.map((d) => weekdayShortNames[d] ?? '$d').join(', ');
}

