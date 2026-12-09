import 'package:flutter/material.dart';
import 'common/format.dart';
import 'common/seat_cancellation.dart';
import 'common/seat_gender.dart';
import 'models/booking.dart';

/// What staff chose in [SeatCancellationDialog].
class SeatCancellationChoice {
  const SeatCancellationChoice({required this.seats, required this.reason,
      required this.wholeBooking});
  final List<int> seats;
  final String reason;

  /// Every remaining seat was chosen: use the usual full cancellation.
  final bool wholeBooking;
}

String _seatList(Iterable<int> seats) =>
    seats.map((n) => n.toString().padLeft(2, '0')).join(', ');

/// Cancel SOME seats of a booking: choose seats and a reason, then review
/// a summary (seats released and kept, the revised total at the booking's
/// own fare, and the balance or refund after) before confirming.
class SeatCancellationDialog extends StatefulWidget {
  const SeatCancellationDialog({super.key, required this.booking});
  final Booking booking;

  @override
  State<SeatCancellationDialog> createState() => _SeatCancellationDialogState();
}

class _SeatCancellationDialogState extends State<SeatCancellationDialog> {
  final chosen = <int>{};
  final reason = TextEditingController();
  bool reviewing = false;

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.booking;
    final p = SeatCancellationPreview.of(b, chosen);
    final ready = chosen.isNotEmpty && reason.text.trim().isNotEmpty;
    if (!reviewing) {
      return AlertDialog(
        title: const Text('Cancel some seats'),
        scrollable: true,
        content: Column(crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min, children: [
          Text('${b.passengerName} · reference ${b.shortRef}. Choose the '
              'seats to cancel; the other seats stay booked.'),
          const SizedBox(height: 8),
          for (final n in b.seats)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: chosen.contains(n),
              onChanged: (v) => setState(() =>
                  v == true ? chosen.add(n) : chosen.remove(n)),
              title: Text('Seat ${n.toString().padLeft(2, '0')}'),
              subtitle: b.genderOf(n) == 'unspecified' ? null
                  : Text(seatGenderLabel(b.genderOf(n))),
            ),
          TextField(
            controller: reason, maxLength: 200,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
                labelText: 'Cancellation reason (required)'),
          ),
          if (p.cancelsAll)
            Text('Every seat is chosen: this cancels the whole booking '
                '(the usual full cancellation).',
                style: TextStyle(fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.error)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context),
              child: const Text('Keep all seats')),
          FilledButton(
            onPressed: !ready ? null : p.cancelsAll
                ? () => Navigator.pop(context, SeatCancellationChoice(
                    seats: p.cancel, reason: reason.text.trim(),
                    wholeBooking: true))
                : () => setState(() => reviewing = true),
            child: Text(p.cancelsAll ? 'Cancel whole booking…'
                : 'Review'),
          ),
        ],
      );
    }
    final rows = <(String, String)>[
      ('Seats cancelled (released now)', _seatList(p.cancel)),
      ('Seats kept', _seatList(p.kept)),
      ('Fare per seat (as booked)', formatMoney(p.fareMinor)),
      ('Booking total', '${formatMoney(p.totalBeforeMinor)} → '
          '${formatMoney(p.totalAfterMinor)}'),
      ('Received so far', formatMoney(p.paidMinor)),
      if (p.refundDueAfterMinor > 0) ...[
        ('Refund due on cancelled seats', formatMoney(p.refundDueAfterMinor)),
        if (p.refundedMinor > 0)
          ('Already returned', formatMoney(p.refundedMinor)),
        ('Still to return', formatMoney(p.refundOutstandingAfterMinor)),
      ] else
        ('Balance after this', formatMoney(p.balanceAfterMinor)),
      ('Reason', reason.text.trim()),
    ];
    return AlertDialog(
      title: Text('Cancel ${p.cancel.length} '
          '${p.cancel.length == 1 ? 'seat' : 'seats'}?'),
      scrollable: true,
      content: Column(crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min, children: [
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: MergeSemantics(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontSize: 13,
                  fontWeight: FontWeight.w600)),
              Text(value, style: const TextStyle(fontSize: 15.5,
                  fontWeight: FontWeight.w700)),
            ])),
          ),
        const SizedBox(height: 6),
        Text('Refund rule (confirmed by ANR): money received counts '
            'against the seats kept; only the excess is refundable, less '
            'refunds already returned. Payment receipts are never changed.',
            style: TextStyle(fontSize: 13,
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ]),
      actions: [
        TextButton(onPressed: () => setState(() => reviewing = false),
            child: const Text('Back')),
        FilledButton(
          onPressed: () => Navigator.pop(context, SeatCancellationChoice(
              seats: p.cancel, reason: reason.text.trim(),
              wholeBooking: false)),
          child: Text('Cancel ${p.cancel.length} '
              '${p.cancel.length == 1 ? 'seat' : 'seats'}'),
        ),
      ],
    );
  }
}
