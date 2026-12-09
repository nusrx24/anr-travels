import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../common/anr_theme.dart';
import '../models/booking.dart';
import '../staff/staff_access.dart';
import 'ticket.dart';
import 'ticket_view.dart';

/// A short, non-sensitive description of a PDF failure for support: the
/// kind of problem only, never booking or passenger data.
String pdfProblem(Object e) {
  final text = e.toString();
  if (text.contains('MissingPluginException')) {
    return 'printing plugin not loaded; restart the app after updating';
  }
  if (text.contains('toImage') || text.contains('RenderRepaintBoundary')) {
    return 'could not capture the ticket image';
  }
  if (text.contains('PlatformException')) return 'browser or device refused';
  return 'unexpected error';
}

/// Booking confirmation preview with Print and Download PDF.
class TicketScreen extends StatefulWidget {
  const TicketScreen({super.key, required this.tripId,
    required this.bookingId});
  final String tripId;
  final String bookingId;

  @override
  State<TicketScreen> createState() => _TicketScreenState();
}

class _TicketScreenState extends State<TicketScreen> {
  final ticketKey = GlobalKey();
  TicketData? data;
  bool loading = true;
  bool busy = false;
  String? error;
  String? message;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() { loading = true; error = null; });
    try {
      final db = FirebaseFirestore.instance;
      const source = GetOptions(source: Source.server);
      final trip = db.collection('trips').doc(widget.tripId);
      final results = await Future.wait([
        trip.collection('bookings').doc(widget.bookingId).get(source),
        trip.get(source),
        db.collection('settings').doc('company').get(source),
      ]);
      final booking = Booking.fromSnapshot(results[0]);
      if (!mounted) return;
      setState(() => data = buildTicket(booking: booking,
          trip: results[1].data() ?? const {},
          company: CompanyDetails.fromMap(results[2].data())));
    } catch (e) {
      if (mounted) {
        setState(() => error = 'Could not load the booking confirmation. '
            'Refresh to try again.');
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// The on-screen ticket as a high-resolution image inside an A5 PDF.
  Future<Uint8List> buildPdf() async {
    final boundary = ticketKey.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 3);
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!
        .buffer.asUint8List();
    final d = data!;
    final doc = pw.Document(
        title: 'Booking confirmation ${d.reference}',
        author: d.company.businessName);
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a5,
      margin: const pw.EdgeInsets.all(20),
      build: (_) => pw.Center(child: pw.Image(pw.MemoryImage(png),
          fit: pw.BoxFit.contain)),
    ));
    return doc.save();
  }

  String get fileName => 'ANR-booking-${data!.reference}.pdf';

  Future<void> run(Future<void> Function(Uint8List pdf) action,
      String done) async {
    if (busy || data == null) return;
    setState(() { busy = true; error = null; message = null; });
    try {
      final pdf = await buildPdf();
      await action(pdf);
      if (mounted) setState(() => message = done);
    } catch (e) {
      debugPrint('Booking confirmation PDF failed: $e');
      if (mounted) {
        setState(() => error = 'Could not create the PDF. Try again. '
            '(Details for support: ${pdfProblem(e)})');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    final missing = d?.company.missing ?? const [];
    return Scaffold(
      appBar: AppBar(
        title: const BarTitle('Booking confirmation'),
        actions: [IconButton(onPressed: loading ? null : load,
            tooltip: 'Refresh', icon: const Icon(Icons.refresh))],
      ),
      body: loading && d == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              if (error != null)
                Text(error!, style: TextStyle(
                    color: Theme.of(context).colorScheme.error)),
              if (d != null) ...[
                if (missing.isNotEmpty)
                  Card(child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text('Not on the ticket yet: company '
                        '${missing.join(' and ')}. '
                        '${StaffAccess.of(context).isOwner
                            ? 'Add them in More → Settings.'
                            : 'Ask the owner to add them.'} '
                        '(This note is not printed.)'),
                  )),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(
                    onPressed: busy ? null : () => run(
                        (pdf) => Printing.layoutPdf(
                            onLayout: (_) async => pdf, name: fileName),
                        'Sent to the print dialog.'),
                    icon: const Icon(Icons.print),
                    label: const Text('Print'),
                  ),
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => run(
                        (pdf) async => Printing.sharePdf(bytes: pdf,
                            filename: fileName),
                        'PDF ready: $fileName'),
                    icon: const Icon(Icons.download),
                    label: const Text('Download PDF'),
                  ),
                ]),
                if (message != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Semantics(liveRegion: true, child: Text(message!)),
                  ),
                const SizedBox(height: 16),
                // Scales down on narrow screens; the PDF uses full size.
                Center(child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Material(
                    elevation: 2,
                    child: RepaintBoundary(
                      key: ticketKey,
                      child: TicketView(data: d),
                    ),
                  ),
                )),
              ],
            ]),
    );
  }
}
