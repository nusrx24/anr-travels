import 'package:flutter/material.dart';
import 'ticket.dart';

/// "077 93 93 967 / 076 01 62 610" with non-breaking spaces inside each
/// number, so a line can wrap only between numbers.
String bookingNumbers(String phone) => phone.split(RegExp(r'[/\r\n]+'))
    .map((n) => n.trim().replaceAll(' ', '\u00a0'))
    .where((n) => n.isNotEmpty).join(' / ');

/// The printable booking confirmation. Black on white, fixed width, so the
/// on-screen preview and the PDF look the same. Drawn by Flutter so Tamil and
/// Sinhala names are shaped correctly.
class TicketView extends StatelessWidget {
  const TicketView({super.key, required this.data});
  final TicketData data;

  static const width = 420.0;

  @override
  Widget build(BuildContext context) {
    final d = data;
    const ink = Colors.black;
    const muted = Color(0xFF555555);
    TextStyle s(double size, {FontWeight w = FontWeight.w400,
        Color c = ink}) => TextStyle(fontSize: size, fontWeight: w, color: c,
        height: 1.3);
    Widget row(String label, String value, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 130, child: Text(label, style: s(12, c: muted))),
            Expanded(child: Text(value, style: s(13,
                w: strong ? FontWeight.w700 : FontWeight.w500))),
          ]),
        );
    const divider = Padding(
      padding: EdgeInsets.symmetric(vertical: 10),
      child: Divider(height: 1, color: Color(0xFFBBBBBB)),
    );
    return Container(
      width: width,
      color: Colors.white,
      padding: const EdgeInsets.all(20),
      child: DefaultTextStyle(
        style: s(13),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (d.company.logoBytes != null)
              Image.memory(d.company.logoBytes!, height: 40,
                  semanticLabel: d.company.businessName)
            else
              const Icon(Icons.directions_bus_rounded, size: 34, color: ink),
            const SizedBox(width: 10),
            Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(d.company.businessName.toUpperCase(),
                  style: s(20, w: FontWeight.w800)),
              if (d.company.phone.isNotEmpty)
                Text('Bookings: ${bookingNumbers(d.company.phone)}',
                    style: s(11, c: muted)),
              if (d.company.address.isNotEmpty)
                Text(d.company.address, style: s(11, c: muted)),
            ])),
          ]),
          divider,
          Row(children: [
            Expanded(child: Text('Booking confirmation',
                style: s(16, w: FontWeight.w700))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(border: Border.all(color: ink,
                  width: d.cancelled ? 2 : 1)),
              child: Text(d.statusLabel, style: s(12, w: FontWeight.w800)),
            ),
          ]),
          const SizedBox(height: 4),
          Text('Reference: ${d.reference}', style: s(18, w: FontWeight.w800)),
          divider,
          row('Passenger', d.passengerName, strong: true),
          row('Phone', d.phoneMasked),
          row('Route', d.route),
          if (d.stops.isNotEmpty) row('Stops', d.stops),
          row('Departure', d.departure, strong: true),
          if (d.busLabel.isNotEmpty) row('Bus', d.busLabel),
          if (d.conductorPhone.isNotEmpty) row('Conductor No', d.conductorPhone),
          row(d.seatCount == 1 ? 'Seat' : 'Seats (${d.seatCount})', d.seats,
              strong: true),
          divider,
          row('Fare per seat', d.fare),
          row('Total', d.total, strong: true),
          row('Received', d.received),
          if (!d.cancelled) row('Balance due', d.balance, strong: true),
          if (d.refundLine != null) row('Refund', d.refundLine!),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(border: Border.all(
                color: ink, width: d.fullyPaid || d.cancelled ? 2 : 1)),
            child: Text(d.paymentNote, style: s(12, w: FontWeight.w700)),
          ),
          if (d.company.footer.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(d.company.footer, style: s(11, c: muted)),
          ],
          const SizedBox(height: 6),
          Text(d.cancelled ? 'Times are Sri Lankan time.'
              : 'Seats are held for the whole trip. Times are Sri Lankan '
                  'time.', style: s(10, c: muted)),
        ]),
      ),
    );
  }
}
