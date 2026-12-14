import 'dart:convert';
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../common/format.dart';
import '../history/booking_history.dart';
import '../models/booking.dart';

/// Company details printed on confirmations (`settings/company`), edited by
/// the owner. Nothing is invented: empty values are simply left off.
class CompanyDetails {
  const CompanyDetails({this.businessName = defaultName, this.phone = '',
    this.address = '', this.footer = '', this.logoDataUrl = ''});

  static const defaultName = 'ANR Travels';

  final String businessName;
  final String phone;
  final String address;
  final String footer;

  /// Optional logo: an embedded PNG/JPEG/WebP image ("data:image/...").
  /// Empty when none is configured; the text heading is used instead.
  final String logoDataUrl;

  static final _logo =
      RegExp(r'^data:image/(png|jpeg|webp);base64,([A-Za-z0-9+/=]+)$');

  /// The logo's image bytes, or null when none (or not a valid image URL).
  Uint8List? get logoBytes {
    final m = _logo.firstMatch(logoDataUrl);
    if (m == null) return null;
    try {
      return base64Decode(m.group(2)!);
    } catch (_) {
      return null;
    }
  }

  /// What is still missing, for a reminder to staff (never printed).
  List<String> get missing => [
        if (phone.trim().isEmpty) 'phone number',
        if (address.trim().isEmpty) 'address',
      ];

  factory CompanyDetails.fromMap(Map<String, dynamic>? d) {
    String s(String key) => d?[key] is String ? (d![key] as String).trim() : '';
    final name = s('businessName');
    return CompanyDetails(
      businessName: name.isEmpty ? defaultName : name,
      phone: s('phone'), address: s('address'), footer: s('footer'),
      logoDataUrl: s('logoDataUrl'));
  }
}

/// "+94771234567" → "+94 77 *** 4567": enough to recognise, not to misuse.
String maskPhone(String phone) {
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  if (digits.length < 7) return '***';
  final local = digits.startsWith('94') ? digits.substring(2) : digits;
  final last4 = local.substring(local.length - 4);
  final prefix = local.length >= 6 ? local.substring(0, 2) : '';
  return '${digits.startsWith('94') ? '+94 ' : ''}$prefix *** $last4';
}

/// Everything printed on a booking confirmation. Deliberately excludes
/// internal notes, cancellation reasons, staff names and payment references.
class TicketData {
  const TicketData({
    required this.company,
    required this.reference,
    required this.bookingId,
    required this.passengerName,
    required this.phoneMasked,
    required this.route,
    required this.stops,
    required this.departure,
    required this.busLabel,
    this.conductorPhone = '',
    required this.seats,
    required this.seatCount,
    required this.fare,
    required this.total,
    required this.received,
    required this.balance,
    required this.statusLabel,
    required this.cancelled,
    required this.fullyPaid,
    required this.paymentNote,
    required this.refundLine,
  });

  final CompanyDetails company;
  final String reference;
  final String bookingId;
  final String passengerName;
  final String phoneMasked;
  final String route;
  final String stops;
  final String departure;
  final String busLabel;
  final String conductorPhone;
  final String seats;
  final int seatCount;
  final String fare;
  final String total;
  final String received;
  final String balance;
  final String statusLabel;
  final bool cancelled;
  final bool fullyPaid;

  /// States whether this is (or is not) proof of payment.
  final String paymentNote;

  /// Refund state of a cancelled booking, or null.
  final String? refundLine;
}

TicketData buildTicket({required Booking booking,
    required Map<String, dynamic> trip, required CompanyDetails company}) {
  final route = trip['route'] is Map ? trip['route'] as Map : const {};
  final bus = trip['bus'] is Map ? trip['bus'] as Map : const {};
  final stops = route['stops'] is List
      ? (route['stops'] as List).whereType<String>().join(' → ') : '';
  final departure = trip['departureAt'] is Timestamp
      ? '${formatFriendlyTime((trip['departureAt'] as Timestamp).toDate())} '
          '(Sri Lankan time)'
      : 'Not recorded';
  final cancelled = booking.isCancelled;
  final fullyPaid = !cancelled && booking.balanceMinor == 0 &&
      booking.totalMinor > 0;
  // The fare saved with the booking (a later trip fare change never
  // applies to it).
  final fareMinor = booking.fareMinor ?? (trip['fareMinor'] is int
      ? trip['fareMinor'] as int
      : (booking.seats.isEmpty ? 0
          : booking.totalMinor ~/ booking.seats.length));
  final rawConductorPhone = bus['conductorPhone'] is String
      ? (bus['conductorPhone'] as String).trim()
      : '';
  final conductorPhone = rawConductorPhone.isEmpty
      ? ''
      : formatLocalSriLankanPhone(rawConductorPhone);
  return TicketData(
    company: company,
    reference: booking.shortRef,
    bookingId: booking.id,
    passengerName: booking.passengerName,
    phoneMasked: maskPhone(booking.phone),
    route: '${route['name'] ?? 'Route not recorded'}',
    stops: stops,
    departure: departure,
    busLabel: [
      if (bus['registration'] is String) bus['registration'],
      if (bus['isAc'] is bool) bus['isAc'] == true ? 'AC' : 'Non-AC',
    ].join(' · '),
    conductorPhone: conductorPhone,
    seats: booking.hasCancelledSeats
        ? '${formatSeats(booking.seats)} (cancelled: '
            '${formatSeats(booking.cancelledSeats)})'
        : formatSeats(booking.seats),
    seatCount: booking.seats.length,
    fare: formatMoney(fareMinor),
    total: formatMoney(booking.totalMinor),
    received: formatMoney(booking.paidMinor),
    balance: formatMoney(booking.balanceMinor),
    statusLabel: cancelled ? 'CANCELLED' : 'CONFIRMED',
    cancelled: cancelled,
    fullyPaid: fullyPaid,
    paymentNote: cancelled
        ? 'This booking was cancelled and is not valid for travel.'
        : fullyPaid
            // Still a confirmation, never a receipt, even when fully paid.
            ? 'FULLY PAID. This is a booking confirmation, not a payment '
                'receipt.'
            : 'This is a booking confirmation, not a payment receipt. '
                'Balance due: ${formatMoney(booking.balanceMinor)}.',
    // Cancelled booking, or money due back on cancelled seats.
    refundLine: !cancelled && booking.refundDueMinor <= 0 ? null
        : switch (booking.refundStatus) {
      'pending' => 'Refund due to passenger: '
          '${formatMoney(booking.refundOutstandingMinor)}',
      // One amount per line, so an amount never wraps after "Rs.".
      'partially_refunded' => 'Refunded so far: '
          '${formatMoney(booking.refundedMinor)}\nStill due: '
          '${formatMoney(booking.refundOutstandingMinor)}',
      'refunded' => 'Refunded in full: ${formatMoney(booking.refundedMinor)}',
      _ => 'No refund due (nothing was paid).',
    },
  );
}
